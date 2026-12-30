\set ON_ERROR_STOP off
create temp table r(seq serial, test text, expected text, actual text, ok boolean);
insert into auth.users (id, instance_id, email, encrypted_password, email_confirmed_at, created_at, updated_at, aud, role, raw_app_meta_data, raw_user_meta_data)
values
 ('ffffffff-0000-0000-0000-000000000006','00000000-0000-0000-0000-000000000000','h07-admin@t.local', crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Platform Admin"}'),
 ('bbbbbbbb-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000000','h07-owner@t.local', crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Owner One"}'),
 ('cccccccc-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000000','h07-owner2@t.local', crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Owner Two"}');
insert into public.platform_admins(user_id, role, is_active) values ('ffffffff-0000-0000-0000-000000000006','super_admin',true);

-- تجهيز شركتين
do $$
declare _j jsonb;
begin
  perform set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006', true);
  perform set_config('request.jwt.claims', json_build_object('sub','ffffffff-0000-0000-0000-000000000006','role','authenticated')::text, true);
  _j := public.platform_provision_tenant_for_owner('bbbbbbbb-0000-0000-0000-000000000002','H07 Real Co','Owner One','h07-real',14);
  insert into r(test,expected,actual,ok) values ('تجهيز حقيقي','slug=h07-real',coalesce(_j->>'slug','-'),(_j->>'slug')='h07-real');
end $$;

-- عمود الخطة من الدالة
do $$
declare _n int; _nulls int; _sample text;
begin
  perform set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006', true);
  perform set_config('request.jwt.claims', json_build_object('sub','ffffffff-0000-0000-0000-000000000006','role','authenticated')::text, true);
  select count(*), count(*) filter (where o.subscription_tier is null), min(o.subscription_tier)
    into _n, _nulls, _sample from public.platform_tenants_overview() o;
  insert into r(test,expected,actual,ok) values ('overview: subscription_tier','كل الصفوف بقيمة',
    format('rows=%s nulls=%s sample=%s', _n, _nulls, coalesce(_sample,'null')), _nulls=0 and _n>0);
end $$;

-- المسح الفعلي لشركة فاضية، جوه معاملة، النتيجة كـNOTICE
begin;
do $$
declare
  _admin uuid := 'ffffffff-0000-0000-0000-000000000006';
  _j2 jsonb; _j jsonb; _t uuid;
  _logs int; _audit int; _left int; _pald int; _err text := ''; _left_tabs text := '';
begin
  perform set_config('request.jwt.claim.sub', _admin::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub',_admin,'role','authenticated')::text, true);
  _j2 := public.platform_provision_tenant_for_owner('cccccccc-0000-0000-0000-000000000003','H07 Empty Co','Owner Two','h07-empty',7);
  _t := (_j2->>'tenant_id')::uuid;
  select count(*) into _logs from public.activity_logs where tenant_id=_t;
  select count(*) into _audit from public.audit_trail where tenant_id=_t;
  raise notice 'DELETE before: activity_logs=% audit_trail=%', _logs, _audit;
  begin
    _j := public.platform_delete_tenant(_t, 'H07 Empty Co');
    raise notice 'DELETE result: %', _j::text;
  exception when others then
    _err := SQLSTATE||' '||SQLERRM;
    raise notice 'DELETE ERROR: %', _err;
  end;
  select count(*) into _left from public.tenants where id=_t;
  select count(*) into _logs from public.activity_logs where tenant_id=_t;
  select count(*) into _audit from public.audit_trail where tenant_id=_t;
  select count(*) into _pald from public.platform_audit_logs where target_id=_t::text;
  select string_agg(c.table_name, ',') into _left_tabs
    from information_schema.columns c
    join information_schema.tables tb on tb.table_schema=c.table_schema and tb.table_name=c.table_name
   where c.table_schema='public' and c.column_name='tenant_id' and tb.table_type='BASE TABLE'
     and exists (select 1 from pg_class pc where pc.relname=c.table_name and pc.relnamespace='public'::regnamespace);
  raise notice 'DELETE after: tenant_left=% activity_logs=% audit_trail=% platform_audit_logs=%',
    _left, _logs, _audit, _pald;
end $$;
rollback;

select seq as "#", test as "الفحص", expected as "المتوقع", actual as "اللي حصل",
       case when ok then 'نجح' else 'فشل' end as "النتيجة" from r order by seq;
