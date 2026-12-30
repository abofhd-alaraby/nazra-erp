\set ON_ERROR_STOP off
create temp table r(seq serial, test text, expected text, actual text, ok boolean);

insert into auth.users (id, instance_id, email, encrypted_password, email_confirmed_at, created_at, updated_at, aud, role, raw_app_meta_data, raw_user_meta_data)
values
 ('ffffffff-0000-0000-0000-000000000006','00000000-0000-0000-0000-000000000000','h05-admin@t.local', crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Platform Admin"}'),
 ('bbbbbbbb-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000000','h05-owner@t.local', crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Owner One"}'),
 ('cccccccc-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000000','h05-owner2@t.local', crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Owner Two"}');
insert into public.platform_admins(user_id, role, is_active) values ('ffffffff-0000-0000-0000-000000000006','super_admin',true);

-- 1) تجهيز حقيقي
do $$
declare _j jsonb;
begin
  perform set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006', true);
  perform set_config('request.jwt.claims', json_build_object('sub','ffffffff-0000-0000-0000-000000000006','role','authenticated')::text, true);
  _j := public.platform_provision_tenant_for_owner('bbbbbbbb-0000-0000-0000-000000000002','H05 Real Co','Owner One','h05-real',14);
  insert into r(test,expected,actual,ok) values ('تجهيز حقيقي','slug=h05-real',coalesce(_j->>'slug','-'),(_j->>'slug')='h05-real');
end $$;

-- 2) نفس السلَج تاني → SLUG_TAKEN ومفيش شركة بلاحقة
do $$
declare _j jsonb; _before int; _after int; _suffixed int;
begin
  select count(*) into _before from public.tenants;
  perform set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006', true);
  perform set_config('request.jwt.claims', json_build_object('sub','ffffffff-0000-0000-0000-000000000006','role','authenticated')::text, true);
  begin
    _j := public.platform_provision_tenant_for_owner('cccccccc-0000-0000-0000-000000000003','H05 Co Two','Owner Two','h05-real',14);
    insert into r(test,expected,actual,ok) values ('سلَج مكرر','SLUG_TAKEN','اتعملت شركة: '||coalesce(_j->>'slug','-'),false);
  exception when others then
    select count(*) into _after from public.tenants;
    select count(*) into _suffixed from public.tenants where slug like 'h05-real-%';
    insert into r(test,expected,actual,ok) values ('سلَج مكرر','SLUG_TAKEN',
      SQLSTATE||' '||left(SQLERRM,80)||' | شركات '||_before||'->'||_after||' | بلاحقة='||_suffixed,
      SQLERRM like '%SLUG_TAKEN%' and _after=_before and _suffixed=0);
  end;
end $$;

-- 3) preview لشركة جديدة (بنية بس) → deleted + business_rows=0
do $$
declare _j jsonb; _t uuid;
begin
  select ut.tenant_id into _t from public.user_tenants ut where ut.user_id='bbbbbbbb-0000-0000-0000-000000000002' limit 1;
  perform set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006', true);
  perform set_config('request.jwt.claims', json_build_object('sub','ffffffff-0000-0000-0000-000000000006','role','authenticated')::text, true);
  _j := public.platform_tenant_delete_preview(_t);
  insert into r(test,expected,actual,ok) values ('preview: شركة جديدة (بنية بس)','deleted · business_rows=0',
    coalesce(_j->>'mode','-')||' · business_rows='||coalesce(_j->>'business_rows','-')||' · rows_total='||coalesce(_j->>'rows_total','-'),
    (_j->>'mode')='deleted' and coalesce((_j->>'business_rows')::bigint,-1)=0);
end $$;

-- 4) شركة + فاتورة واحدة → archived + business_rows>0
do $$
declare _j jsonb; _t uuid; _inv uuid; _note text := '';
begin
  select ut.tenant_id into _t from public.user_tenants ut where ut.user_id='bbbbbbbb-0000-0000-0000-000000000002' limit 1;
  begin
    insert into public.invoices (tenant_id) values (_t) returning id into _inv;
    _note := 'فاتورة واحدة';
  exception when others then
    _note := 'فشل إدخال فاتورة ('||SQLSTATE||' '||left(SQLERRM,60)||') — استخدمت عميل';
    insert into public.customers (tenant_id, name) values (_t, 'H05 business row');
  end;
  perform set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006', true);
  perform set_config('request.jwt.claims', json_build_object('sub','ffffffff-0000-0000-0000-000000000006','role','authenticated')::text, true);
  _j := public.platform_tenant_delete_preview(_t);
  insert into r(test,expected,actual,ok) values ('preview: شركة فيها بيانات أعمال','archived · business_rows>0',
    coalesce(_j->>'mode','-')||' · business_rows='||coalesce(_j->>'business_rows','-')||' · '||_note,
    (_j->>'mode')='archived' and coalesce((_j->>'business_rows')::bigint,0)>0);
end $$;


-- تفصيل: إيه الجداول اللي اتحسبت بيانات أعمال في شركة لسه متولدة
do $$
declare _j jsonb; _t uuid;
begin
  select ut.tenant_id into _t from public.user_tenants ut where ut.user_id='bbbbbbbb-0000-0000-0000-000000000002' limit 1;
  perform set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006', true);
  perform set_config('request.jwt.claims', json_build_object('sub','ffffffff-0000-0000-0000-000000000006','role','authenticated')::text, true);
  _j := public.platform_tenant_row_counts(_t);
  raise notice 'ROW_COUNTS_JSON %', _j::text;
end $$;

select seq as "#", test as "الفحص", expected as "المتوقع", actual as "اللي حصل",
       case when ok then 'نجح' else 'فشل' end as "النتيجة" from r order by seq;
