\set ON_ERROR_STOP off
create temp table r(seq serial, test text, expected text, actual text, ok boolean);
insert into auth.users (id, instance_id, email, encrypted_password, email_confirmed_at, created_at, updated_at, aud, role, raw_app_meta_data, raw_user_meta_data)
values
 ('ffffffff-0000-0000-0000-000000000006','00000000-0000-0000-0000-000000000000','h06-admin@t.local', crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Platform Admin"}'),
 ('bbbbbbbb-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000000','h06-owner@t.local', crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Owner One"}'),
 ('cccccccc-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000000','h06-owner2@t.local', crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Owner Two"}');
insert into public.platform_admins(user_id, role, is_active) values ('ffffffff-0000-0000-0000-000000000006','super_admin',true);

do $$
declare _j jsonb;
begin
  perform set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006', true);
  perform set_config('request.jwt.claims', json_build_object('sub','ffffffff-0000-0000-0000-000000000006','role','authenticated')::text, true);
  _j := public.platform_provision_tenant_for_owner('bbbbbbbb-0000-0000-0000-000000000002','H06 Real Co','Owner One','h06-real',14);
  insert into r(test,expected,actual,ok) values ('تجهيز حقيقي','slug=h06-real',coalesce(_j->>'slug','-'),(_j->>'slug')='h06-real');
end $$;

do $$
declare _j jsonb;
begin
  perform set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006', true);
  perform set_config('request.jwt.claims', json_build_object('sub','ffffffff-0000-0000-0000-000000000006','role','authenticated')::text, true);
  _j := public.platform_tenant_delete_preview((select tenant_id from public.user_tenants where user_id='bbbbbbbb-0000-0000-0000-000000000002'));
  insert into r(test,expected,actual,ok) values ('preview: شركة جديدة (بنية بس)','deleted · business_rows=0',
    coalesce(_j->>'mode','-')||' · business_rows='||coalesce(_j->>'business_rows','-')||' · structure_rows='||coalesce(_j->>'structure_rows','-'),
    (_j->>'mode')='deleted' and coalesce((_j->>'business_rows')::bigint,-1)=0);
end $$;

do $$
declare _j jsonb; _t uuid; _note text := '';
begin
  select tenant_id into _t from public.user_tenants where user_id='bbbbbbbb-0000-0000-0000-000000000002';
  begin
    insert into public.customers (tenant_id, name) values (_t,'H06 customer') returning id into _t;
    _note := 'عميل';
  exception when others then _note := 'فشل: '||SQLSTATE; end;
  perform set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006', true);
  perform set_config('request.jwt.claims', json_build_object('sub','ffffffff-0000-0000-0000-000000000006','role','authenticated')::text, true);
  select tenant_id into _t from public.user_tenants where user_id='bbbbbbbb-0000-0000-0000-000000000002';
  _j := public.platform_tenant_delete_preview(_t);
  insert into r(test,expected,actual,ok) values ('preview: شركة + صف أعمال','archived · business_rows>0',
    coalesce(_j->>'mode','-')||' · business_rows='||coalesce(_j->>'business_rows','-')||' · ('||_note||')',
    (_j->>'mode')='archived' and coalesce((_j->>'business_rows')::bigint,0)>0);
end $$;

-- المسح الفعلي لشركة فاضية، جوه معاملة، والنتيجة بتطلع كـNOTICE قبل الرجوع
begin;
do $$
declare
  _admin uuid := 'ffffffff-0000-0000-0000-000000000006';
  _j jsonb; _j2 jsonb; _t uuid; _name text;
  _logs int; _audit int; _pald int; _left int; _err text := '';
begin
  perform set_config('request.jwt.claim.sub', _admin::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub',_admin,'role','authenticated')::text, true);
  _j2 := public.platform_provision_tenant_for_owner('cccccccc-0000-0000-0000-000000000003','H06 Empty Co','Owner Two','h06-empty',7);
  _t := (_j2->>'tenant_id')::uuid;
  select count(*) into _logs from public.activity_logs where tenant_id=_t;
  select count(*) into _audit from public.audit_trail where tenant_id=_t;
  raise notice 'DELETE_TEST before: tenant=% activity_logs=% audit_trail=%', _t, _logs, _audit;
  begin
    _j := public.platform_delete_tenant(_t, 'H06 Empty Co');
    raise notice 'DELETE_TEST result: %', _j::text;
  exception when others then
    _err := SQLSTATE||' '||SQLERRM;
    raise notice 'DELETE_TEST ERROR: %', _err;
  end;
  select count(*) into _left from public.tenants where id=_t;
  select count(*) into _logs from public.activity_logs where tenant_id=_t;
  select count(*) into _audit from public.audit_trail where tenant_id=_t;
  select count(*) into _pald from public.platform_audit_logs where target_id=_t::text;
  raise notice 'DELETE_TEST after: tenant_left=% activity_logs=% audit_trail=% platform_audit_logs=%', _left, _logs, _audit, _pald;
end $$;
rollback;

select seq as "#", test as "الفحص", expected as "المتوقع", actual as "اللي حصل",
       case when ok then 'نجح' else 'فشل' end as "النتيجة" from r order by seq;
