\set ON_ERROR_STOP off
create temp table x(seq serial, test text, expected text, actual text, ok boolean);

-- fixtures come from .ci/h02-measure.sql: platform admin ffffffff…0006 and company 'H02 Real Co'
do $$
declare
  _admin  uuid := 'ffffffff-0000-0000-0000-000000000006';
  _tenant uuid;
  _v uuid; _b boolean; _n bigint; _j jsonb;
begin
  select ut.tenant_id into _tenant from public.user_tenants ut where ut.user_id='bbbbbbbb-0000-0000-0000-000000000002' limit 1;
  if _tenant is null then
    insert into x(test,expected,actual,ok) values ('تهيئة H03','شركة من H02','مالقيتش الشركة',false);
    return;
  end if;

  -- ===== المسار الحقيقي: دخول مالك المنصة شركة والعمل جواها =====
  perform set_config('request.jwt.claim.sub', _admin::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub',_admin,'role','authenticated')::text, true);

  select public.get_current_tenant() into _v;
  insert into x(test,expected,actual,ok) values ('قبل الدخول: get_current_tenant()','null',coalesce(_v::text,'null'),_v is null);

  select public.has_role(_admin,'admin'::public.app_role) into _b;
  insert into x(test,expected,actual,ok) values ('قبل الدخول: has_role(admin)','false',_b::text,_b is false);

  perform public.platform_enter_tenant(_tenant);

  select public.get_current_tenant() into _v;
  insert into x(test,expected,actual,ok) values ('بعد الدخول: get_current_tenant()', _tenant::text, coalesce(_v::text,'null'), _v = _tenant);

  select public.has_role(_admin,'admin'::public.app_role) into _b;
  insert into x(test,expected,actual,ok) values ('بعد الدخول: has_role(admin)','true',_b::text,_b is true);

  select public.has_any_role(_admin) into _b;
  insert into x(test,expected,actual,ok) values ('بعد الدخول: has_any_role','true',_b::text,_b is true);

  begin
    select count(*) into _n from public.chart_of_accounts where tenant_id = public.get_current_tenant();
    insert into x(test,expected,actual,ok) values ('قراءة من جدول شركة داخل الجلسة','> 0', _n::text, _n > 0);
  exception when others then
    insert into x(test,expected,actual,ok) values ('قراءة من جدول شركة داخل الجلسة','> 0', SQLSTATE||' '||SQLERRM, false);
  end;

  select public.check_financial_limit(_admin,'invoice',999999999) into _b;
  insert into x(test,expected,actual,ok) values ('check_financial_limit (3 params) داخل الجلسة','true',_b::text,_b is true);

  select public.check_financial_limit(_admin,_tenant,'invoice',999999999) into _b;
  insert into x(test,expected,actual,ok) values ('check_financial_limit (4 params) داخل الجلسة','true',_b::text,_b is true);

  -- ===== الجلسة تنتهي =====
  perform public.platform_leave_tenant();
  select public.get_current_tenant() into _v;
  insert into x(test,expected,actual,ok) values ('بعد الخروج: get_current_tenant()','null',coalesce(_v::text,'null'),_v is null);
  select public.has_role(_admin,'admin'::public.app_role) into _b;
  insert into x(test,expected,actual,ok) values ('بعد الخروج: has_role(admin)','false',_b::text,_b is false);

  -- ===== overview بترجّع archived_at =====
  select to_jsonb(o) into _j from public.platform_tenants_overview() o limit 1;
  insert into x(test,expected,actual,ok) values ('platform_tenants_overview ترجّع archived_at','العمود موجود',
    coalesce(_j->>'archived_at','مش موجود'), _j ? 'archived_at');

  -- ===== preview: شركة فيها صفوف → archived =====
  select public.platform_tenant_delete_preview(_tenant) into _j;
  insert into x(test,expected,actual,ok) values ('preview: شركة فيها بيانات','archived',
    coalesce(_j->>'mode','-')||' rows_total='||coalesce(_j->>'rows_total','-'), (_j->>'mode')='archived');
end $$;

-- ===== preview: شركة صفر → deleted =====
-- مش داخل معاملة مرتجعة: النتيجة كانت هتترجع مع الرولباك. الداتابيز هنا مؤقتة،
-- والشركة بتتشال في آخر البلوك، والتحقق من اختفائها بيتم بعدها.
do $$
declare
  _admin uuid := 'ffffffff-0000-0000-0000-000000000006';
  _t uuid; _j jsonb; _periods int; _left int;
begin
  insert into public.tenants(name, slug) values ('H03 Empty Co','h03-empty-co') returning id into _t;
  select count(*) into _periods from public.fiscal_periods where tenant_id=_t;
  delete from public.fiscal_periods where tenant_id=_t;
  perform set_config('request.jwt.claim.sub', _admin::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub',_admin,'role','authenticated')::text, true);
  select public.platform_tenant_delete_preview(_t) into _j;
  insert into x(test,expected,actual,ok) values ('preview: شركة صفر (بعد شيل فترات التريجر)','deleted',
    coalesce(_j->>'mode','-')||' rows_total='||coalesce(_j->>'rows_total','-')||' (فترات التريجر='||_periods||')',
    (_j->>'mode')='deleted');
  delete from public.fiscal_periods where tenant_id=_t;
  delete from public.custom_roles where tenant_id=_t;
  delete from public.tenants where id=_t;
  select count(*) into _left from public.tenants where id=_t;
  insert into x(test,expected,actual,ok) values ('تنضيف شركة القياس بعد الفحص','0',_left::text,_left=0);
end $$;

-- ===== المنح على الدوال الجديدة =====
insert into x(test,expected,actual,ok)
select 'منح '||p.proname, 'مفيش anon ولا PUBLIC',
       coalesce((select string_agg(distinct grantee, ',' order by grantee) from information_schema.routine_privileges rp
                  where rp.routine_schema='public' and rp.routine_name=p.proname),'none'),
       not exists (select 1 from information_schema.routine_privileges rp
                    where rp.routine_schema='public' and rp.routine_name=p.proname
                      and rp.grantee in ('anon','PUBLIC'))
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public'
  and p.proname in ('platform_enter_tenant','platform_leave_tenant','platform_acting_tenant','platform_acting_session',
                    'platform_update_tenant','platform_delete_tenant','platform_restore_tenant',
                    'platform_tenant_row_counts','platform_tenant_delete_preview','platform_tenants_overview')
order by p.proname;

-- ===== RLS على جدول الجلسات =====
insert into x(test,expected,actual,ok)
select 'platform_tenant_sessions: RLS + صفر سياسات','rls=true policies=0',
       'rls='||c.relrowsecurity||' policies='||(select count(*) from pg_policies where schemaname='public' and tablename='platform_tenant_sessions'),
       c.relrowsecurity and (select count(*) from pg_policies where schemaname='public' and tablename='platform_tenant_sessions')=0
from pg_class c where c.oid='public.platform_tenant_sessions'::regclass;

select seq as "#", test as "الفحص", expected as "المتوقع", actual as "اللي حصل",
       case when ok then 'نجح' when ok is false then 'فشل' else '؟' end as "النتيجة"
from x order by seq;
