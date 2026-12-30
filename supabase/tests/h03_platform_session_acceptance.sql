-- =====================================================================
-- H03 — اختبار قبول: جلسة مالك المنصة داخل شركة + الأرشفة
-- التشغيل:  psql "$DATABASE_URL" -f supabase/tests/h03_platform_session_acceptance.sql
-- كل حاجة بتحصل جوه معاملة واحدة في الآخر بتتراجع (rollback).
-- المخرجات: جدول نتيجة — الفحص · المتوقع · اللي حصل · نجح/فشل.
--
-- قاعدة التصميم: أي فحص بيقيس أثر حركة منصة، بيقيسه من **نفس المسار اللي
-- الشاشة بتقرا منه** — `platform_tenants_overview` — مش من جدول محمي بـRLS.
-- =====================================================================
begin;

create temp table _res (
  n serial,
  check_name text,
  expected   text,
  actual     text,
  ok         boolean
) on commit drop;

-- الجلسة بتتحول لـauthenticated جوه الاختبار، فالجداول المؤقتة وتسلسلاتها
-- لازم تكون ممنوحة قبل التحويل.
grant all on _res to authenticated;
do $$
declare r record;
begin
  for r in select c.oid::regclass as seq
             from pg_class c
            where c.relkind = 'S' and c.relnamespace = pg_my_temp_schema()
  loop
    execute format('grant usage, select on sequence %s to authenticated', r.seq);
  end loop;
end $$;

-- مالك منصة نشط + شركة عليها أكبر عدد مستخدمين + اسمها
create temp table _fx on commit drop as
select
  (select pa.user_id from public.platform_admins pa
    where pa.is_active order by pa.created_at limit 1) as admin_id,
  (select t.id from public.tenants t
    where t.archived_at is null
    order by (select count(*) from public.user_tenants ut where ut.tenant_id = t.id) desc
    limit 1) as tenant_id,
  (select t.name from public.tenants t
    where t.archived_at is null
    order by (select count(*) from public.user_tenants ut where ut.tenant_id = t.id) desc
    limit 1) as company_name;

grant select on _fx to authenticated;

do $t$
declare
  _admin  uuid := (select admin_id from _fx);
  _tenant uuid := (select tenant_id from _fx);
  _company text := (select company_name from _fx);
  _member uuid;
  _v      uuid;
  _b      boolean;
  _j      jsonb;
  _msg    text;
  _n      bigint;
  _struct_before bigint;
  _biz_before    bigint;
  _overview record;
begin
  if _admin is null or _tenant is null then
    insert into _res(check_name, expected, actual, ok)
    values ('تهيئة', 'مالك منصة + شركة',
            'ناقص: admin=' || coalesce(_admin::text,'-') || ' tenant=' || coalesce(_tenant::text,'-'), false);
    return;
  end if;

  -- ---------------------------------------------------------------- خارج جلسة
  perform set_config('request.jwt.claims', json_build_object('sub', _admin, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);

  select public.get_current_tenant() into _v;
  insert into _res(check_name, expected, actual, ok)
  values ('خارج جلسة: get_current_tenant()', 'null', coalesce(_v::text,'null'), _v is null);

  select public.has_role(_admin, 'admin'::public.app_role) into _b;
  insert into _res(check_name, expected, actual, ok)
  values ('خارج جلسة: has_role(admin)', 'false', _b::text, _b is false);

  -- ---------------------------------------------------------------- داخل جلسة
  perform public.platform_enter_tenant(_tenant);

  select public.get_current_tenant() into _v;
  insert into _res(check_name, expected, actual, ok)
  values ('داخل جلسة: get_current_tenant() = الشركة', _tenant::text, coalesce(_v::text,'null'), _v = _tenant);

  select public.has_role(_admin, 'admin'::public.app_role) into _b;
  insert into _res(check_name, expected, actual, ok)
  values ('داخل جلسة: has_role(admin)', 'true', _b::text, _b is true);

  select public.effective_section_permission(_admin, 'invoices', 'create') into _b;
  insert into _res(check_name, expected, actual, ok)
  values ('داخل جلسة: صلاحية إنشاء فاتورة', 'true', _b::text, _b is true);

  select public.check_financial_limit(_admin, _tenant, 'invoice', 1000000) into _b;
  insert into _res(check_name, expected, actual, ok)
  values ('داخل جلسة: حد الاعتماد المالي', 'true', _b::text, _b is true);

  if to_regclass('public.customers') is not null then
    begin
      select count(*) into _n from public.customers where tenant_id = _tenant;
      insert into _res(check_name, expected, actual, ok)
      values ('داخل جلسة: قراءة customers عبر RLS', 'مسموح (بلا استثناء)', 'مسموح، ' || _n || ' صف', true);
    exception when others then
      get stacked diagnostics _msg = message_text;
      insert into _res(check_name, expected, actual, ok)
      values ('داخل جلسة: قراءة customers عبر RLS', 'مسموح (بلا استثناء)', _msg, false);
    end;
  end if;

  -- ---------------------------------------------------------------- جلسة منتهية
  -- الجدول بصفر سياسات، فالإنهاء بيتم بدور أعلى ثم نرجع لـauthenticated.
  execute 'reset role';
  update public.platform_tenant_sessions
     set expires_at = now() - interval '1 minute'
   where admin_id = _admin;
  get diagnostics _n = row_count;
  perform set_config('role', 'authenticated', true);

  insert into _res(check_name, expected, actual, ok)
  values ('جلسة منتهية: صف الجلسة اتعدّل', '1', _n::text, _n = 1);

  select public.get_current_tenant() into _v;
  insert into _res(check_name, expected, actual, ok)
  values ('جلسة منتهية: get_current_tenant()', 'null', coalesce(_v::text,'null'), _v is null);

  select public.has_role(_admin, 'admin'::public.app_role) into _b;
  insert into _res(check_name, expected, actual, ok)
  values ('جلسة منتهية: has_role(admin)', 'false', _b::text, _b is false);

  -- ---------------------------------------------------------------- الخروج
  perform public.platform_enter_tenant(_tenant);
  perform public.platform_leave_tenant();
  select public.get_current_tenant() into _v;
  insert into _res(check_name, expected, actual, ok)
  values ('بعد الخروج: get_current_tenant()', 'null', coalesce(_v::text,'null'), _v is null);

  -- ---------------------------------------------------------------- عضو عادي لا يتأثر
  select ut.user_id into _member from public.user_tenants ut where ut.tenant_id = _tenant limit 1;
  if _member is not null then
    perform set_config('request.jwt.claims', json_build_object('sub', _member, 'role', 'authenticated')::text, true);
    select public.get_current_tenant() into _v;
    insert into _res(check_name, expected, actual, ok)
    values ('عضو عادي: شركته زي ما هي', _tenant::text, coalesce(_v::text,'null'), _v = _tenant);
  end if;

  -- ---------------------------------------------------------------- حراس المنصة
  perform set_config('request.jwt.claims', json_build_object('sub', _admin, 'role', 'authenticated')::text, true);

  begin
    perform public.platform_update_tenant(_tenant, 'x');
    insert into _res(check_name, expected, actual, ok)
    values ('تعديل: اسم أقل من حرفين مرفوض', 'INVALID_COMPANY_NAME', 'مرّ', false);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into _res(check_name, expected, actual, ok)
    values ('تعديل: اسم أقل من حرفين مرفوض', 'INVALID_COMPANY_NAME', _msg, _msg like '%INVALID_COMPANY_NAME%');
  end;

  begin
    perform public.platform_archive_tenant(_tenant, 'اسم غلط');
    insert into _res(check_name, expected, actual, ok)
    values ('أرشفة: اسم غلط مرفوض', 'NAME_MISMATCH', 'مرّ', false);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into _res(check_name, expected, actual, ok)
    values ('أرشفة: اسم غلط مرفوض', 'NAME_MISMATCH', _msg, _msg like '%NAME_MISMATCH%');
  end;

  -- ---------------------------------------------------------------- الأرشفة
  _struct_before := (public.platform_tenant_row_counts(_tenant)->>'structure_rows')::bigint;
  _biz_before := (public.platform_tenant_row_counts(_tenant)->>'business_rows')::bigint;

  select public.platform_archive_tenant(_tenant, _company) into _j;
  insert into _res(check_name, expected, actual, ok)
  values ('أرشفة: mode = archived', 'archived', coalesce(_j->>'mode','-'), (_j->>'mode') = 'archived');

  -- من نفس المسار اللي الشاشة بتقرا منه
  select * into _overview from public.platform_tenants_overview() o where o.id = _tenant;
  insert into _res(check_name, expected, actual, ok)
  values ('أرشفة: الشركة ظاهرة في overview', 'صف موجود', coalesce(_overview.name,'-'), _overview.id is not null);

  insert into _res(check_name, expected, actual, ok)
  values ('أرشفة: archived_at مسجّل', 'مش null',
          coalesce(_overview.archived_at::text,'null'), _overview.archived_at is not null);

  insert into _res(check_name, expected, actual, ok)
  values ('أرشفة: صفوف الشغل زي ما هي', _biz_before::text,
          public.platform_tenant_row_counts(_tenant)->>'business_rows',
          (public.platform_tenant_row_counts(_tenant)->>'business_rows')::bigint = _biz_before);

  insert into _res(check_name, expected, actual, ok)
  values ('أرشفة: صفوف البنية زي ما هي', _struct_before::text,
          public.platform_tenant_row_counts(_tenant)->>'structure_rows',
          (public.platform_tenant_row_counts(_tenant)->>'structure_rows')::bigint = _struct_before);

  -- ---------------------------------------------------------------- الإرجاع
  select public.platform_restore_tenant(_tenant) into _j;
  insert into _res(check_name, expected, actual, ok)
  values ('إرجاع: archived = false', 'false', coalesce(_j->>'archived','-'), (_j->>'archived') = 'false');

  select * into _overview from public.platform_tenants_overview() o where o.id = _tenant;
  insert into _res(check_name, expected, actual, ok)
  values ('إرجاع: archived_at = null في overview', 'null',
          coalesce(_overview.archived_at::text,'null'), _overview.archived_at is null);
end
$t$;

select n as "#", check_name as "الفحص", expected as "المتوقع", actual as "اللي حصل",
       case when ok then 'نجح' else 'فشل' end as "النتيجة"
  from _res order by n;

rollback;
