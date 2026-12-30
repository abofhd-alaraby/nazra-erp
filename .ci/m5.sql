\set ON_ERROR_STOP off
create temp table r(seq serial, test text, expected text, actual text, ok boolean);
insert into auth.users (id, instance_id, email, encrypted_password, email_confirmed_at, created_at, updated_at, aud, role, raw_app_meta_data, raw_user_meta_data)
values
 ('ffffffff-0000-0000-0000-000000000006','00000000-0000-0000-0000-000000000000','h08-admin@t.local', crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Platform Admin"}'),
 ('bbbbbbbb-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000000','h08-owner@t.local', crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Owner One"}');
insert into public.platform_admins(user_id, role, is_active) values ('ffffffff-0000-0000-0000-000000000006','super_admin',true);

do $$
declare _j jsonb;
begin
  perform set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006', true);
  perform set_config('request.jwt.claims', json_build_object('sub','ffffffff-0000-0000-0000-000000000006','role','authenticated')::text, true);
  _j := public.platform_provision_tenant_for_owner('bbbbbbbb-0000-0000-0000-000000000002','H08 Co','Owner One','h08-co',14);
  insert into r(test,expected,actual,ok) values ('تجهيز حقيقي','slug=h08-co',coalesce(_j->>'slug','-'),(_j->>'slug')='h08-co');
end $$;

-- الأرشفة: قياس قبل/بعد لكل جدول
do $$
declare
  _admin uuid := 'ffffffff-0000-0000-0000-000000000006';
  _t uuid; _j jsonb;
  _l0 int; _a0 int; _c0 int; _u0 int;
  _l1 int; _a1 int; _c1 int; _u1 int;
  _exists int; _arch timestamptz; _arch2 timestamptz;
begin
  select tenant_id into _t from public.user_tenants where user_id='bbbbbbbb-0000-0000-0000-000000000002';
  select count(*) into _l0 from public.activity_logs where tenant_id=_t;
  select count(*) into _a0 from public.audit_trail where tenant_id=_t;
  select count(*) into _c0 from public.chart_of_accounts where tenant_id=_t;
  select count(*) into _u0 from public.user_tenants where tenant_id=_t;

  perform set_config('request.jwt.claim.sub', _admin::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub',_admin,'role','authenticated')::text, true);
  _j := public.platform_archive_tenant(_t, 'H08 Co');
  raise notice 'ARCHIVE result: %', _j::text;

  select count(*) into _l1 from public.activity_logs where tenant_id=_t;
  select count(*) into _a1 from public.audit_trail where tenant_id=_t;
  select count(*) into _c1 from public.chart_of_accounts where tenant_id=_t;
  select count(*) into _u1 from public.user_tenants where tenant_id=_t;
  select count(*) into _exists from public.tenants where id=_t;
  select archived_at into _arch from public.tenants where id=_t;

  insert into r(test,expected,actual,ok) values ('بعد الأرشفة: الشركة موجودة','1',_exists::text,_exists=1);
  insert into r(test,expected,actual,ok) values ('بعد الأرشفة: archived_at مسجّل','not null',coalesce(_arch::text,'null'),_arch is not null);
  insert into r(test,expected,actual,ok) values ('activity_logs قبل/بعد', _l0::text||' → '||_l0::text, format('%s → %s', _l0, _l1), _l1=_l0);
  insert into r(test,expected,actual,ok) values ('audit_trail قبل/بعد', _a0::text||' → '||_a0::text, format('%s → %s', _a0, _a1), _a1=_a0);
  insert into r(test,expected,actual,ok) values ('chart_of_accounts قبل/بعد', _c0::text||' → '||_c0::text, format('%s → %s', _c0, _c1), _c1=_c0);
  insert into r(test,expected,actual,ok) values ('user_tenants قبل/بعد', _u0::text||' → '||_u0::text, format('%s → %s', _u0, _u1), _u1=_u0);

  _j := public.platform_restore_tenant(_t);
  select archived_at into _arch2 from public.tenants where id=_t;
  insert into r(test,expected,actual,ok) values ('بعد الإرجاع: archived_at رجع null','null',coalesce(_arch2::text,'null'),_arch2 is null);
end $$;

-- الحذف الفعلي اتشال من القاعدة
do $$
declare _p regprocedure;
begin
  _p := to_regprocedure('public.platform_delete_tenant(uuid,text)');
  insert into r(test,expected,actual,ok) values ('platform_delete_tenant مش موجودة','null',coalesce(_p::text,'null'),_p is null);
  _p := to_regprocedure('public.platform_tenant_delete_preview(uuid)');
  insert into r(test,expected,actual,ok) values ('platform_tenant_delete_preview مش موجودة','null',coalesce(_p::text,'null'),_p is null);
  _p := to_regprocedure('public.platform_archive_tenant(uuid,text)');
  insert into r(test,expected,actual,ok) values ('platform_archive_tenant موجودة','موجودة',coalesce(_p::text,'null'),_p is not null);
end $$;

select seq as "#", test as "الفحص", expected as "المتوقع", actual as "اللي حصل",
       case when ok then 'نجح' else 'فشل' end as "النتيجة" from r order by seq;
