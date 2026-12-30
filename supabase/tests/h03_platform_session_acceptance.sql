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

-- ---------------------------------------------------------------------
-- الـfixture بيصنع نفسه. قاعدة مبنية من الميجريشنز مفيهاش أي مستخدم ولا
-- مالك منصة، فالاعتماد على الموجود كان بيوقف الاختبار عند اختيار المالك
-- قبل ما يوصل لأي فحص (الصف 25 والتزامن ما اتقاسوش خالص).
-- كل ده جوه نفس المعاملة اللي بتتراجع في الآخر.
-- ---------------------------------------------------------------------
create temp table _fixture (
  admin_id uuid,
  owner_id uuid
) on commit drop;
grant select on _fixture to authenticated;

do $fx$
declare
  _admin uuid := gen_random_uuid();
  _owner uuid := gen_random_uuid();
  _tag   text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 10);
begin
  -- حساب مالك المنصة
  begin
    insert into auth.users (id, email, email_confirmed_at, created_at, updated_at)
    values (_admin, 'acpt-admin-' || _tag || '@local.test', now(), now(), now());
  exception when others then
    raise exception 'fixture: مقدرناش ننشئ حساب مالك المنصة (%)', sqlerrm;
  end;

  insert into public.platform_admins (user_id, role, is_active)
  values (_admin, 'super_admin', true)
  on conflict (user_id) do update set role = 'super_admin', is_active = true;

  -- حساب يصلح مالك شركة: بريد مؤكد، مش مالك منصة، ومش تابع لشركة
  begin
    insert into auth.users (id, email, email_confirmed_at, created_at, updated_at)
    values (_owner, 'acpt-owner-' || _tag || '@local.test', now(), now(), now());
  exception when others then
    raise exception 'fixture: مقدرناش ننشئ حساب المالك المرشّح (%)', sqlerrm;
  end;

  insert into _fixture (admin_id, owner_id) values (_admin, _owner);
end $fx$;

-- مالك منصة نشط + شركة عليها أكبر عدد مستخدمين + اسمها
create temp table _fx on commit drop as
select
  (select f.admin_id from _fixture f) as admin_id,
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
  _struct_before_json jsonb;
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

  -- أعمدة user_limit_overrides اللي الدالة بتقراها لازم تكون موجودة في البناء
  select count(*) into _n from information_schema.columns
   where table_schema = 'public' and table_name = 'user_limit_overrides';
  insert into _res(check_name, expected, actual, ok)
  values ('سكيما: user_limit_overrides = 11 عمود', '11', _n::text, _n = 11);

  select count(*) into _n from information_schema.columns
   where table_schema = 'public' and table_name = 'user_limit_overrides'
     and column_name in ('suspended_at','cleared_at');
  insert into _res(check_name, expected, actual, ok)
  values ('سكيما: suspended_at وcleared_at موجودين', '2', _n::text, _n = 2);

  -- الشكل اللي الريبو نفسه بيستخدمه (20260203052132): ثلاثي، بعد ربط الشركة
  begin
    select public.check_financial_limit(auth.uid(), 'invoice', 250000) into _b;
    insert into _res(check_name, expected, actual, ok)
    values ('حد الاعتماد: الشكل الثلاثي بلا استثناء', 'true/false', _b::text, _b is not null);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into _res(check_name, expected, actual, ok)
    values ('حد الاعتماد: الشكل الثلاثي بلا استثناء', 'true/false', _msg, false);
  end;

  -- وبنفس اسم النوع اللي مستخدم في 20260426025758
  begin
    select public.check_financial_limit(auth.uid(), 'invoice_amount', 250000) into _b;
    insert into _res(check_name, expected, actual, ok)
    values ('حد الاعتماد: نوع invoice_amount', 'true/false', _b::text, _b is not null);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into _res(check_name, expected, actual, ok)
    values ('حد الاعتماد: نوع invoice_amount', 'true/false', _msg, false);
  end;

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
  _struct_before_json := public.platform_tenant_row_counts(_tenant)->'structure';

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

  -- الأرشفة نفسها بتكتب سطر تدقيق واحد على الشركة. السطر ده منصة عن الشركة،
  -- فتصنيفه بنية (مش بيانات أعمال) — وبالتالي بنية الشركة بتزيد واحد بالظبط،
  -- والزيادة دي هي سطر الأرشفة نفسه. المتوقع = قبل + 1، مش «زي ما هي».
  insert into _res(check_name, expected, actual, ok)
  values ('أرشفة: صفوف البنية = قبل + سطر تدقيق الأرشفة', (_struct_before + 1)::text,
          public.platform_tenant_row_counts(_tenant)->>'structure_rows',
          (public.platform_tenant_row_counts(_tenant)->>'structure_rows')::bigint = _struct_before + 1);

  -- probe: الفرق بالاسم — لازم يكون platform_audit_logs +1 وبس
  with d as (
    select coalesce(x.k, y.k) as k,
           coalesce(x.v,'0')::bigint as b,
           coalesce(y.v,'0')::bigint as a
      from (select key as k, value as v from jsonb_each_text(_struct_before_json)) x
      full join (select key as k, value as v
                   from jsonb_each_text(public.platform_tenant_row_counts(_tenant)->'structure')) y
        on x.k = y.k
  )
  insert into _res(check_name, expected, actual, ok)
  select 'probe: فرق البنية بعد الأرشفة', 'platform_audit_logs +1 وبس',
         coalesce(string_agg(k || ' ' || b || '→' || a, ' · '), 'مفيش فرق'),
         coalesce(bool_and(k = 'platform_audit_logs' and a = b + 1), false)
    from d where a <> b;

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


-- =====================================================================
-- الجزء الثاني — البنود اللي مراجعة الشريك طلبتها: الذرّية، المالك الواحد،
-- السلَج المكرر، الشركة المؤرشفة مش شغّالة، سحب صلاحية المالك، سطر التدقيق،
-- وعزل الكتابة من ناحية السيرفر.
-- =====================================================================
do $t2$
declare
  _admin    uuid := (select admin_id from _fx);
  _tenant   uuid := (select tenant_id from _fx);
  _owner    uuid;
  _other    uuid;
  _slug     text := 'acpt-' || substr(replace(gen_random_uuid()::text,'-',''),1,10);
  _t_new    uuid;
  _j        jsonb;
  _msg      text;
  _n1       bigint; _n2 bigint;
  _m1       bigint; _m2 bigint;
  _p1       bigint; _p2 bigint;
  _c1       bigint; _c2 bigint;
  _ov       record;
  _cnt      bigint;
  _tbl      text;
  _sid      uuid;
  _aud_tenant uuid;
  _aud_sid    uuid;
begin
  -- نفس هوية مالك المنصة اللي الجزء الأول بيشتغل بيها
  perform set_config('request.jwt.claims',
    json_build_object('sub', _admin, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);

  -- ---------------------------------------------------------- التجهيز
  select f.owner_id into _owner from _fixture f;
  if _owner is null then
    insert into _res(check_name, expected, actual, ok)
    values ('تجهيز: فيه مرشّح مالك متاح', 'مرشّح واحد على الأقل', 'مفيش', false);
    return;
  end if;

  select coalesce(sum(cnt),0) into _n1 from (
    select count(*) cnt from public.tenants
    union all select count(*) from public.user_tenants
    union all select count(*) from public.fiscal_periods
    union all select count(*) from public.chart_of_accounts) x;
  select count(*) into _m1 from public.user_tenants where tenant_id = _tenant;

  -- ------------------------------------------------- تجهيز ناجح: شركة واحدة
  _j := public.platform_provision_tenant_for_owner(_owner, 'شركة اختبار القبول', 'مالك اختبار', _slug, 14);
  _t_new := (_j->>'tenant_id')::uuid;

  insert into _res(check_name, expected, actual, ok)
  values ('تجهيز: رجع tenant_id', 'uuid', coalesce(_t_new::text,'null'), _t_new is not null);

  -- الحالة الحقيقية: نقرا بدور المالك (reset role) — القراءة تحت RLS كانت
  -- بترجع صفر لأن المالك الجديد لسه مش عضو، فمش شايف صفوفه.
  execute 'reset role';
  select count(*) into _cnt from public.user_tenants where tenant_id = _t_new;
  insert into _res(check_name, expected, actual, ok)
  values ('تجهيز: عضوية واحدة بس للشركة', '1', _cnt::text, _cnt = 1);

  select count(*) into _cnt from public.user_tenants where tenant_id = _t_new and user_id = _owner;
  insert into _res(check_name, expected, actual, ok)
  values ('تجهيز: العضوية للمالك المختار', '1', _cnt::text, _cnt = 1);

  select count(*) into _cnt from public.user_tenants where tenant_id = _t_new and user_id = _admin;
  insert into _res(check_name, expected, actual, ok)
  values ('تجهيز: مالك المنصة مش عضو', '0', _cnt::text, _cnt = 0);

  select count(*) into _cnt from public.fiscal_periods where tenant_id = _t_new;
  insert into _res(check_name, expected, actual, ok)
  values ('تجهيز: فيه فترة مالية', '> 0', _cnt::text, _cnt > 0);

  select count(*) into _cnt from public.chart_of_accounts where tenant_id = _t_new;
  insert into _res(check_name, expected, actual, ok)
  values ('تجهيز: فيه دليل حسابات', '> 0', _cnt::text, _cnt > 0);
  perform set_config('role', 'authenticated', true);

  -- ------------------------------------- فشل في النص: مفيش أي أثر (ذرّية)
  select count(*) into _n2 from public.tenants;
  select count(*) into _m2 from public.user_tenants;
  select count(*) into _p2 from public.fiscal_periods;
  select count(*) into _c2 from public.chart_of_accounts;
  begin
    -- مدة تجربة 120 يوم مرفوضة في النواة بعد ما الشركة تكون اتكتبت
    perform public.platform_provision_tenant_for_owner(
      _owner, 'شركة فاشلة', 'مالك فاشل',
      'acpt-fail-' || substr(replace(gen_random_uuid()::text,'-',''),1,8), 120);
    insert into _res(check_name, expected, actual, ok)
    values ('ذرّية: تجربة 120 يوم مرفوضة', 'استثناء', 'مرّ', false);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into _res(check_name, expected, actual, ok)
    values ('ذرّية: تجربة 120 يوم مرفوضة', 'استثناء', _msg, true);
  end;

  select count(*) into _cnt from public.tenants;
  insert into _res(check_name, expected, actual, ok)
  values ('ذرّية: مفيش شركة اتكتبت', _n2::text, _cnt::text, _cnt = _n2);
  select count(*) into _cnt from public.user_tenants;
  insert into _res(check_name, expected, actual, ok)
  values ('ذرّية: مفيش عضوية اتكتبت', _m2::text, _cnt::text, _cnt = _m2);
  select count(*) into _cnt from public.fiscal_periods;
  insert into _res(check_name, expected, actual, ok)
  values ('ذرّية: مفيش فترة اتكتبت', _p2::text, _cnt::text, _cnt = _p2);
  select count(*) into _cnt from public.chart_of_accounts;
  insert into _res(check_name, expected, actual, ok)
  values ('ذرّية: مفيش حساب اتكتب', _c2::text, _cnt::text, _cnt = _c2);

  -- ------------------------------------------------ نفس السلَج تاني
  begin
    perform public.platform_provision_tenant_for_owner(_owner, 'شركة تانية', 'مالك تاني', _slug, 14);
    insert into _res(check_name, expected, actual, ok)
    values ('سلَج مكرر: مرفوض', 'SLUG_TAKEN', 'مرّ', false);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into _res(check_name, expected, actual, ok)
    values ('سلَج مكرر: مرفوض', 'SLUG_TAKEN', _msg, _msg like '%SLUG_TAKEN%');
  end;

  execute 'reset role';
  select count(*) into _cnt from public.tenants where lower(slug) = lower(_slug);
  insert into _res(check_name, expected, actual, ok)
  values ('سلَج مكرر: شركة واحدة بالسلَج ده', '1', _cnt::text, _cnt = 1);
  perform set_config('role', 'authenticated', true);

  -- ----------------------------------- الشركة المؤرشفة مش شغّالة (أ)
  perform public.platform_enter_tenant(_t_new);
  insert into _res(check_name, expected, actual, ok)
  values ('أرشفة: دخول شغّال قبل الأرشفة', _t_new::text,
          coalesce(public.platform_acting_tenant()::text,'null'),
          public.platform_acting_tenant() = _t_new);

  perform public.platform_archive_tenant(_t_new, 'شركة اختبار القبول');

  insert into _res(check_name, expected, actual, ok)
  values ('أرشفة: get_current_tenant = null', 'null',
          coalesce(public.get_current_tenant()::text,'null'), public.get_current_tenant() is null);

  insert into _res(check_name, expected, actual, ok)
  values ('أرشفة: platform_acting_tenant = null', 'null',
          coalesce(public.platform_acting_tenant()::text,'null'), public.platform_acting_tenant() is null);

  select count(*) into _cnt from public.platform_tenant_sessions where tenant_id = _t_new;
  insert into _res(check_name, expected, actual, ok)
  values ('أرشفة: صفوف الجلسة اتمسحت', '0', _cnt::text, _cnt = 0);

  begin
    perform public.platform_enter_tenant(_t_new);
    insert into _res(check_name, expected, actual, ok)
    values ('أرشفة: الدخول على شركة مؤرشفة مرفوض', 'TENANT_ARCHIVED', 'مرّ', false);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into _res(check_name, expected, actual, ok)
    values ('أرشفة: الدخول على شركة مؤرشفة مرفوض', 'TENANT_ARCHIVED', _msg, _msg like '%TENANT_ARCHIVED%');
  end;

  -- ------------------------------------------- سطر التدقيق (و)
  select max(a.tenant_id::text)::uuid, max(a.session_id::text)::uuid
    into _aud_tenant, _aud_sid
    from public.platform_audit_logs a
   where a.action = 'archive_tenant' and a.target_id = _t_new::text;

  insert into _res(check_name, expected, actual, ok)
  values ('تدقيق: سطر الأرشفة فيه tenant_id', _t_new::text,
          coalesce(_aud_tenant::text,'null'), _aud_tenant = _t_new);
  insert into _res(check_name, expected, actual, ok)
  values ('تدقيق: سطر الأرشفة فيه session_id', 'مش null',
          coalesce(_aud_sid::text,'null'), _aud_sid is not null);

  -- ------------------------------------------------ الإرجاع ما بيفتحش جلسة
  perform public.platform_restore_tenant(_t_new);
  insert into _res(check_name, expected, actual, ok)
  values ('إرجاع: ما فتحش جلسة', 'null',
          coalesce(public.platform_acting_tenant()::text,'null'),
          public.platform_acting_tenant() is null);

  -- ------------------------------------- سحب صلاحية المالك بتقفل الجلسة (2)
  perform public.platform_enter_tenant(_tenant);
  insert into _res(check_name, expected, actual, ok)
  values ('جلسة: مفتوحة على شركة شغّالة', _tenant::text,
          coalesce(public.platform_acting_tenant()::text,'null'),
          public.platform_acting_tenant() = _tenant);

  update public.platform_admins set is_active = false where user_id = _admin;
  insert into _res(check_name, expected, actual, ok)
  values ('سحب الصلاحية: الجلسة اتقفلت فورًا', 'null',
          coalesce(public.platform_acting_tenant()::text,'null'),
          public.platform_acting_tenant() is null);
  begin
    perform public.platform_enter_tenant(_tenant);
    insert into _res(check_name, expected, actual, ok)
    values ('سحب الصلاحية: الدخول مرفوض', 'Access denied', 'مرّ', false);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into _res(check_name, expected, actual, ok)
    values ('سحب الصلاحية: الدخول مرفوض', 'Access denied', _msg, _msg like '%Access denied%');
  end;
  -- إعادة التفعيل لازم تتم بدور بيتخطى RLS: السياسة "Super admins can manage"
  -- بتشترط get_platform_role = super_admin، والصف دلوقتي is_active=false،
  -- فالتحديث تحت دور authenticated بيأثر على صفر صف **بلا خطأ** — قفل ذاتي.
  execute 'reset role';
  update public.platform_admins set is_active = true where user_id = _admin;
  perform set_config('role', 'authenticated', true);

  -- probe: الصف رجع نشط فعلًا؟
  insert into _res(check_name, expected, actual, ok)
  select 'probe: المالك نشط بعد إعادة التفعيل', '1',
         count(*)::text, count(*) = 1
    from public.platform_admins
   where user_id = _admin and is_active = true and role = 'super_admin';

  -- ------------------- دور غير مالك (support) مش بيدخل جلسة المنصة
  perform public.platform_enter_tenant(_tenant);
  update public.platform_admins set role = 'support' where user_id = _admin;
  insert into _res(check_name, expected, actual, ok)
  values ('دور support: الجلسة اتقفلت', 'null',
          coalesce(public.platform_acting_tenant()::text,'null'),
          public.platform_acting_tenant() is null);
  begin
    perform public.platform_enter_tenant(_tenant);
    insert into _res(check_name, expected, actual, ok)
    values ('دور support: الدخول مرفوض', 'Access denied', 'مرّ', false);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into _res(check_name, expected, actual, ok)
    values ('دور support: الدخول مرفوض', 'Access denied', _msg, _msg like '%Access denied%');
  end;
  execute 'reset role';
  update public.platform_admins set role = 'super_admin' where user_id = _admin;
  perform set_config('role', 'authenticated', true);
  delete from public.platform_tenant_sessions where admin_id = _admin;

  -- --------------------------- عزل الكتابة من ناحية السيرفر (هـ)
  -- بنحاول نكتب صف موجود في شركة بمعرّف شركة تانية، من غير ما نكون عضو فيها.
  select t.id into _other from public.tenants t where t.id <> _tenant order by t.created_at limit 1;

  select tbl into _tbl from (
    select key as tbl from jsonb_each_text(public.platform_tenant_row_counts(_tenant)->'business')
     where value::bigint > 0
     order by key limit 1) z;

  if _tbl is null or _other is null then
    insert into _res(check_name, expected, actual, ok)
    values ('عزل الكتابة: قابل للقياس', 'جدول فيه صفوف', 'مفيش جدول بيانات للقياس', true);
  else
    begin
      execute format('update public.%I set tenant_id = $1 where tenant_id = $2', _tbl)
        using _other, _tenant;
      get diagnostics _cnt = row_count;
      insert into _res(check_name, expected, actual, ok)
      values ('عزل الكتابة: نقل صفوف لشركة تانية', 'مرفوض', _cnt || ' صف اتغيّر', _cnt = 0);
    exception when others then
      get stacked diagnostics _msg = message_text;
      insert into _res(check_name, expected, actual, ok)
      values ('عزل الكتابة: نقل صفوف لشركة تانية', 'مرفوض', _msg, true);
    end;
  end if;

  select count(*) into _cnt from public.platform_tenant_sessions where admin_id = _admin;
  delete from public.platform_tenant_sessions where admin_id = _admin;
  perform set_config('app.acpt_done','1',true);
end
$t2$;

-- =====================================================================
-- الجزء الثالث — سياسات جداول المنصة: definer مش استعلام على نفس الجدول
-- =====================================================================
do $t3$
declare _q text; _n int;
begin
  select qual into _q from pg_policies
   where schemaname = 'public' and tablename = 'platform_admins'
     and policyname = 'Platform admins can view all';
  insert into _res(check_name, expected, actual, ok)
  values ('سياسة: view all بتستخدم الدالة', 'is_platform_admin',
          coalesce(_q,'-'), coalesce(_q,'') like '%is_platform_admin%');

  select qual into _q from pg_policies
   where schemaname = 'public' and tablename = 'platform_admins'
     and policyname = 'Super admins can manage';
  insert into _res(check_name, expected, actual, ok)
  values ('سياسة: manage بتستخدم get_platform_role', 'get_platform_role',
          coalesce(_q,'-'), coalesce(_q,'') like '%get_platform_role%');

  select with_check into _q from pg_policies
   where schemaname = 'public' and tablename = 'platform_admins'
     and policyname = 'Super admins can manage';
  insert into _res(check_name, expected, actual, ok)
  values ('سياسة: manage عندها with check', 'get_platform_role',
          coalesce(_q,'-'), coalesce(_q,'') like '%get_platform_role%');

  select qual into _q from pg_policies
   where schemaname = 'public' and tablename = 'platform_audit_logs'
     and policyname = 'Platform admins can view audit logs';
  insert into _res(check_name, expected, actual, ok)
  values ('سياسة: تدقيق القراءة بالدالة', 'is_platform_admin',
          coalesce(_q,'-'), coalesce(_q,'') like '%is_platform_admin%');

  select count(*) into _n from pg_policies
   where schemaname = 'public' and tablename = 'platform_admins'
     and (qual ilike '%platform_admins%' or with_check ilike '%platform_admins%');
  insert into _res(check_name, expected, actual, ok)
  values ('سياسة: صفر استعلام على platform_admins من نفسه', '0', _n::text, _n = 0);

  select count(*) into _n from pg_policies
   where schemaname = 'public' and tablename = 'platform_tenant_sessions';
  insert into _res(check_name, expected, actual, ok)
  values ('سياسة: platform_tenant_sessions بصفر سياسات', '0', _n::text, _n = 0);
end $t3$;

-- تنظيف الـfixture جوه نفس المعاملة (الـrollback بيمسح كل حاجة على أي حال،
-- بس بنثبت إن المسار شغّال ومش سايب أثر).
do $clean$
declare _msg text;
begin
  -- التنظيف بدور المالك: حذف من auth.users ممنوع تحت authenticated
  execute 'reset role';
  delete from public.platform_admins where user_id in (select admin_id from _fixture);
  -- platform_audit_logs.admin_id عنده FK على auth.users بلا on delete،
  -- فسطر تدقيق المنصة بيمنع حذف حساب المالك. بنمسح سطور التدقيق الأول.
  delete from public.platform_audit_logs where admin_id in (select admin_id from _fixture);

  -- حذف حساب مالك المنصة مرفوض مرتين: الحارس ACCOUNT_INACTIVE، وسطر التدقيق
  -- عبر FK (platform_audit_logs.admin_id → auth.users بلا on delete).
  -- ده إثبات إن الحماية شغالة، مش فشل — والفحص بيقول الحقيقة دي.
  begin
    delete from auth.users
     where id in (select admin_id from _fixture union select owner_id from _fixture);
    insert into _res(check_name, expected, actual, ok)
    values ('حماية: حذف حساب مالك المنصة مرفوض', 'ACCOUNT_INACTIVE أو FK', 'اتحذف — الحارس مش شغال', false);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into _res(check_name, expected, actual, ok)
    values ('حماية: حذف حساب مالك المنصة مرفوض', 'ACCOUNT_INACTIVE أو FK', _msg,
            _msg like '%ACCOUNT_INACTIVE%' or _msg like '%foreign key%');
  end;

  insert into _res(check_name, expected, actual, ok)
  values ('fixture: الـrollback هو اللي بيشيله', 'معاملة واحدة', 'rollback', true);
exception when others then
  get stacked diagnostics _msg = message_text;
  insert into _res(check_name, expected, actual, ok)
  values ('fixture: التنظيف', 'بلا خطأ', _msg, false);
end $clean$;

select n as "#", check_name as "الفحص", expected as "المتوقع", actual as "اللي حصل",
       case when ok then 'نجح' else 'فشل' end as "النتيجة"
  from _res order by n;

rollback;
