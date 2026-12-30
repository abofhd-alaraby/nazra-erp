-- =====================================================================
-- H03 — مالك المنصة: يدخل أي شركة ويشتغل جواها كأدمن كامل، ويحذف/يعدّل
-- package id : H03-v1
-- built on   : main = 2a19942 + H02 (feat/platform-provision-tenant)
-- المرجع    : قرار محمد ٣٠ ديسمبر — «ومالك المنصة يمكنه الوصول إلى كل الشركات
--             من داخل صفحة الشركات وعرض والتحكم في كل الشركات وعمل أي شيء
--             يمكن عمله بصفته مالك المنصة» + قراره بالشكل (أ) وحذف ناعم.
--
-- الشكل المعتمد (أ): جلسة تنقّل مؤقتة، مفيش صف عضوية، والحارس
-- PLATFORM_ADMIN_IS_NOT_A_TENANT ما اتلمسش.
--
-- نقاط الفحص اللي اتلمست (٥):
--   get_current_tenant() · has_role() · has_any_role() · check_financial_limit()
--   + platform_tenants_overview() (بس عشان تعرض archived_at)
-- اللي ما اتلمسش لأنها مظبوطة أو مش بوابة: guard_tenant_write (بيسمح لمالك
-- المنصة أصلًا) · is_active_member (profiles.is_active) · is_tenant_member
-- (بتقيس العضوية الحقيقية، ومالك المنصة مش عضو) · is_admin_equivalent_custom_role
-- (بتقيس دور مخصص مش مستخدم).
--
-- الأرشفة هي المسار الوحيد — مفيش حذف فعلي. السبب مقاس: `activity_logs`
-- بترفض DELETE من حارس append-only (ZA001) حتى من جوه دالة definer، والحارس
-- ده مقصود (سجل نشاط ما بيتمسحش)، وكسره أغلى بكتير من تنضيف صف شركة.
-- فالحذف الفعلي اتشال بالكامل: مفيش مسح بنية، مفيش لمس لـactivity_logs
-- أو audit_trail، ومفيش FK_BLOCKED.
--
-- ممنوع: أي ON DELETE CASCADE جديد أو تعديل موجود، **باستثناء واحد مقصود**:
--   platform_tenant_sessions.admin_id و tenant_id — جدول جلسات مؤقت مالوش أي
--   بيانات أعمال، والكاسكيد فيه بيمنع صفوف يتيمة لو اتمسح مستخدم أو شركة.
--
-- platform_tenant_row_counts باقية: المعاينة بتقول للمستخدم حجم اللي هيخفيه
-- (business_rows و structure_rows) — رقم مفيد، مش قرار حذف.
-- =====================================================================

-- ---------------------------------------------------------------------
-- عقد التجهيز والدخول (مقروء من الريبو، مش من الذاكرة)
--
-- السلَج: حروف لاتينية صغيرة وأرقام وشرطات، من 3 لـ 40 حرفًا، فريد على مستوى
--   المنصة. النواة بتولّد سلَجًا عشوائيًا لو الاسم عربي والسلَج فاضي. الغلاف
--   بيرفض المكرر بـSLUG_TAKEN قبل النواة.
-- مدة التجربة: 0–90 يومًا. 0 مسموح (شركة بلا تجربة)، وأكثر من 90 مرفوض لأن
--   التجربة أداة بيع مش اشتراك مفتوح — النواة نفسها بترفضه.
-- platform_owner_candidates: بترجّع الحسابات اللي تنفع مالك: بريد مؤكد، مش
--   مالك منصة، ومش تابع لشركة (قيد مستخدم واحد = شركة واحدة). مستبعد: مالك
--   المنصة (ممنوع بنيويًا يكون عضوًا)، وأي حساب له عضوية، وأي بريد غير مؤكد.
--
-- الأهلية — شرط واحد في كل الدوال، مفيش نسخة أوسع:
--   `public.is_platform_owner(auth.uid())` صريح ومباشر.
--   ليه مش is_platform_admin: دي بتقبل أي صف نشط في platform_admins، والجدول
--   فيه role IN ('super_admin','support','billing') — يعني الدعم والفوترة
--   بيدخلوا معاها. is_platform_owner = super_admin نشط بس.
--   مفيش is_active_member ولا دور إداري ولا auth.uid() فاضي بيدخل الجلسة.
--   وكل دالة بتتحقق منه **في كل نداء**، مش مرة واحدة عند الدخول.
--
-- قاعدة عامة: أي دالة بتتعدّل هنا، أحدث تعريف ليها في الريبو هو المرجع —
--   مش أول ملف بيتلاقى. (check_financial_limit اتاخد من
--   20261228174500_h03b_limits_wired.sql، أحدث تعريف، مش 20261209131500.)
-- ---------------------------------------------------------------------

-- ---------------------------------------------------------------------
-- 0) مين بالظبط «مالك المنصة»
--
-- is_platform_admin بتقبل أي صف نشط في platform_admins، والجدول فيه
-- role IN ('super_admin','support','billing') — يعني الدعم والفوترة بيدخلوا
-- معاها. الفئة المقصودة هنا أضيق: super_admin النشط بس.
-- is_platform_admin نفسها ما اتلمستش — دوال تانية بتستخدمها.
-- ---------------------------------------------------------------------
create or replace function public.is_platform_owner(_user_id uuid default auth.uid())
returns boolean
language sql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
  select exists (
    select 1
      from public.platform_admins pa
     where pa.user_id = _user_id
       and pa.is_active = true
       and pa.role = 'super_admin'
  )
$fn$;

revoke all on function public.is_platform_owner(uuid) from public, anon;
grant execute on function public.is_platform_owner(uuid) to authenticated;

comment on function public.is_platform_owner(uuid) is
  'H03: مالك المنصة الحقيقي = صف نشط في platform_admins بدور super_admin. أضيق من is_platform_admin (اللي بتقبل support وbilling كمان).';

-- ---------------------------------------------------------------------
-- 1) جلسة التنقّل — صف واحد لكل مالك منصة، عمرها ٦٠ دقيقة، بلا تجديد صامت
-- ---------------------------------------------------------------------
create table if not exists public.platform_tenant_sessions (
  admin_id   uuid primary key references auth.users(id) on delete cascade,
  tenant_id  uuid not null references public.tenants(id) on delete cascade,
  session_id uuid not null default gen_random_uuid(),
  -- معرّف جلسة الدخول من الـJWT (claim: session_id). الصف ده بيفضل صالح
  -- بس طول ما نفس جلسة الدخول شغّالة — خروج ودخول تاني = معرّف جديد.
  auth_session_id uuid,
  entered_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '60 minutes'
);

-- سطر التدقيق لازم يحمل الشركة والجلسة، مش الفاعل بس.
alter table public.platform_audit_logs add column if not exists tenant_id  uuid;
alter table public.platform_audit_logs add column if not exists session_id uuid;

comment on column public.platform_audit_logs.tenant_id is
  'H03: الشركة اللي الحركة اتعملت عليها. مش FK — السطر بيفضل بعد أرشفة الشركة.';
comment on column public.platform_audit_logs.session_id is
  'H03: معرّف جلسة مالك المنصة (platform_tenant_sessions.session_id) وقت الحركة.';

comment on table public.platform_tenant_sessions is
  'H03: مالك منصة داخل شركة. جلسة مؤقتة، مفيش عضوية. تنتهي بعد ٦٠ دقيقة بلا تجديد صامت.';

-- RLS مفعّلة وبلا أي سياسة: مفيش قراءة أو كتابة من العميل. الدوال definer بس.
alter table public.platform_tenant_sessions enable row level security;

create or replace function public.platform_acting_tenant()
returns uuid
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _t uuid;
begin
  if auth.uid() is null or not public.is_platform_owner(auth.uid()) then
    return null;
  end if;
  select s.tenant_id into _t
    from public.platform_tenant_sessions s
    join public.tenants t on t.id = s.tenant_id
   where s.admin_id = auth.uid()
     and s.expires_at > now()
     and t.archived_at is null            -- شركة مؤرشفة = الجلسة مقفولة فورًا
     and s.auth_session_id is not null
     and s.auth_session_id = nullif(auth.jwt() ->> 'session_id', '')::uuid
   limit 1;
  return _t;
end
$fn$;

revoke all on function public.platform_acting_tenant() from public, anon;
grant execute on function public.platform_acting_tenant() to authenticated;

create or replace function public.platform_acting_session()
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _t uuid;
  _exp timestamptz;
  _name text;
begin
  if auth.uid() is null or not public.is_platform_owner(auth.uid()) then
    return null;
  end if;

  select s.tenant_id, s.expires_at into _t, _exp
    from public.platform_tenant_sessions s
    join public.tenants t on t.id = s.tenant_id
   where s.admin_id = auth.uid()
     and s.expires_at > now()
     and t.archived_at is null
     and s.auth_session_id is not null
     and s.auth_session_id = nullif(auth.jwt() ->> 'session_id', '')::uuid
   limit 1;

  if _t is null then
    return null;
  end if;

  select t.name into _name from public.tenants t where t.id = _t;
  return jsonb_build_object('tenant_id', _t, 'company', _name, 'expires_at', _exp);
end
$fn$;

revoke all on function public.platform_acting_session() from public, anon;
grant execute on function public.platform_acting_session() to authenticated;

create or replace function public.platform_enter_tenant(_tenant_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _exp timestamptz := now() + interval '60 minutes';
  _name text;
  _archived timestamptz;
  _sid uuid := gen_random_uuid();
begin
  if not public.is_platform_owner(auth.uid()) then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  select t.name, t.archived_at into _name, _archived from public.tenants t where t.id = _tenant_id;
  if _name is null then
    raise exception 'TENANT_NOT_FOUND' using errcode = '22023';
  end if;
  if _archived is not null then
    raise exception 'TENANT_ARCHIVED: الشركة مؤرشفة. رجّعها الأول من صفحة الشركات.' using errcode = '22023';
  end if;

  insert into public.platform_tenant_sessions
    (admin_id, tenant_id, session_id, auth_session_id, entered_at, expires_at)
  values (auth.uid(), _tenant_id, _sid,
          nullif(auth.jwt() ->> 'session_id', '')::uuid, now(), _exp)
  on conflict (admin_id) do update
    set tenant_id = excluded.tenant_id,
        session_id = excluded.session_id,
        auth_session_id = excluded.auth_session_id,
        entered_at = excluded.entered_at,
        expires_at = excluded.expires_at;

  insert into public.platform_audit_logs (admin_id, tenant_id, session_id, action, target_type, target_id, details)
  values (auth.uid(), _tenant_id, _sid, 'enter_tenant', 'tenant', _tenant_id::text,
          jsonb_build_object('company', _name, 'expires_at', _exp));

  return jsonb_build_object('tenant_id', _tenant_id, 'company', _name,
                            'session_id', _sid, 'expires_at', _exp,
                            'bound_to_login', (auth.jwt() ->> 'session_id') is not null);
end
$fn$;

revoke all on function public.platform_enter_tenant(uuid) from public, anon;
grant execute on function public.platform_enter_tenant(uuid) to authenticated;

create or replace function public.platform_leave_tenant()
returns boolean
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _t uuid;
  _sid uuid;
begin
  if not public.is_platform_owner(auth.uid()) then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  select s.tenant_id, s.session_id into _t, _sid
    from public.platform_tenant_sessions s where s.admin_id = auth.uid();
  delete from public.platform_tenant_sessions where admin_id = auth.uid();

  if _t is not null then
    insert into public.platform_audit_logs (admin_id, tenant_id, session_id, action, target_type, target_id, details)
    values (auth.uid(), _t, _sid, 'leave_tenant', 'tenant', _t::text, '{}'::jsonb);
  end if;

  return _t is not null;
end
$fn$;

revoke all on function public.platform_leave_tenant() from public, anon;
grant execute on function public.platform_leave_tenant() to authenticated;

-- ---------------------------------------------------------------------
-- 2) طبقة المستأجر: مالك منصة داخل جلسة → شركة الجلسة
--    (١٢٨١ سياسة بتستخدم الدالة دي، فالتغيير هنا بيغطي النظام كله)
-- ---------------------------------------------------------------------
create or replace function public.get_current_tenant()
returns uuid
language plpgsql
stable
security definer
set search_path to 'public'
as $function$
declare
  v_tenant uuid;
begin
  if auth.uid() is not null and not public.is_active_member(auth.uid()) then
    raise exception 'ACCOUNT_INACTIVE' using errcode = '42501',
      hint = 'الحساب موقوف. راجع مدير النظام.';
  end if;

  -- H03: مالك المنصة داخل جلسة تنقّل — بلا عضوية.
  v_tenant := public.platform_acting_tenant();
  if v_tenant is not null then
    return v_tenant;
  end if;

  select ut.tenant_id into v_tenant
  from public.user_tenants ut
  where ut.user_id = auth.uid() and ut.is_default = true
  limit 1;

  -- H03: شركة مؤرشفة = مفيش سياق شركة لأي مستخدم، مش لمالك المنصة بس.
  -- كل السياسات اللي بتستخدم get_current_tenant() بتقفل معاها، والقراءة
  -- والكتابة الاتنين. حارس السجل (ACCOUNT_INACTIVE) فوق ما اتلمسش.
  if v_tenant is not null and exists (
       select 1 from public.tenants t
        where t.id = v_tenant and t.archived_at is not null) then
    return null;
  end if;

  return v_tenant;
end
$function$;

-- ---------------------------------------------------------------------
-- 3) بوابة الأدوار: مالك منصة داخل جلسة = أدمن كامل في الشركة دي
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.has_role(_user_id uuid, _role app_role)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.user_roles
    WHERE user_id = _user_id
      AND role = _role
      AND tenant_id = public.get_current_tenant()
  )
  OR (
    _user_id = auth.uid()
    AND public.platform_acting_tenant() IS NOT NULL
  );
$$;

create or replace function public.has_any_role(_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public'
as $f$
  select exists (
    select 1 from public.user_roles
     where user_id = _user_id
       and (auth.uid() is null or _user_id = auth.uid())
  )
  or (
    _user_id = auth.uid()
    and public.platform_acting_tenant() is not null
  )
$f$;

-- ---------------------------------------------------------------------
-- 4) حدود الاعتماد المالي — **أحدث تعريف في الريبو**
--    المصدر: supabase/migrations/20261228174500_h03b_limits_wired.sql
--    (اتاخد بالحرف + سطر المنصة في أوله. التعريف الأقدم 20261209131500
--     كان هيرجّع limit_enforcement وربط الشركة وإيقاف المستخدم.)
-- ---------------------------------------------------------------------
create or replace function public.check_financial_limit(_user_id uuid, _tenant uuid, _limit_type text, _amount numeric)
returns boolean
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _role_id uuid;
  _max_value numeric;
  _role_value numeric;
  _enforcement text;
  _override_amount numeric;
  _o_inv numeric; _o_cred numeric; _o_disc numeric; _o_susp timestamptz;
  _norm text;
  _is_service boolean;
begin
  -- H03: مالك منصة داخل جلسة على الشركة دي — مش خاضع لحدود الشركة.
  -- الأهلية من platform_acting_tenant (is_platform_owner صريح + جلسة سارية + شركة غير مؤرشفة).
  if auth.uid() is not null and _user_id = auth.uid()
     and public.platform_acting_tenant() = _tenant then
    return true;
  end if;

  -- استثناء الخدمة الموجود في التعريف الأصلي: بيتخطى فحص الهوية عشان
  -- المهام الداخلية (triggers/backfill) تشتغل من غير JWT. مش ترخيص لحد —
  -- مفيش user_id بيتمرر، ومسار الخدمة مش بيفتح أي صلاحية بحد ذاته.
  _is_service := public.ulim_is_service_call();
  if _is_service then
    null;
  elsif auth.uid() is null then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
  end if;

  -- عقد المدخلات: المُدخل الغايب رفض معروف (false) — مش خطأ ومش null.
  -- قبل كده كان بيرجع null، وnull في شرط IF NOT معناها «عدّي».
  if _user_id is null or _tenant is null or _amount is null then
    return false;
  end if;

  -- التقييم للمستدعي نفسه بس. مفيش استثناء أدمن هنا: كل مستدعيات الريبو
  -- بتبعت auth.uid() (20260203052132 و20260426025758)، فأي user_id تاني
  -- غلط برمجي مش حالة مسموحة.
  if auth.uid() is not null and _user_id is distinct from auth.uid() then
    raise exception 'PERMISSION_DENIED: التقييم للمستدعي نفسه بس' using errcode = '42501';
  end if;
  -- مسار الخدمة بيتخطى ربط الشركة كمان: مفيش JWT يعني get_current_tenant()
  -- بترجّع null، وربط شركة حقيقية بـnull كان هيرفض كل نداء خدمة.
  if not _is_service and _tenant is distinct from public.get_current_tenant() then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;

  -- تطبيع اسم النوع: نفس الأسماء اللي المستدعين بيبعتوها، وبمسافات وحالة
  -- حروف مش مؤثرة. النوع اللي مش في القايمة خطأ صريح، مش موافقة صامتة.
  _norm := case lower(btrim(coalesce(_limit_type, '')))
    when 'invoice'        then 'invoice'
    when 'invoice_amount' then 'invoice'
    when 'credit'         then 'credit'
    when 'credit_limit'   then 'credit'
    when 'discount'       then 'discount'
    else null
  end;
  if _norm is null then
    raise exception 'UNKNOWN_LIMIT_TYPE: %', coalesce(_limit_type, '<null>') using errcode = '22023';
  end if;

  select max_invoice_amount, max_credit_limit, max_discount_percentage, suspended_at
    into _o_inv, _o_cred, _o_disc, _o_susp
  from public.user_limit_overrides
  where user_id = _user_id and tenant_id = _tenant
  limit 1;

  if _o_susp is not null then
    return _amount <= 0;
  end if;

  -- قاعدة اختيار حتمية: أحدث صف، والفاصل النهائي هو الدور نفسه (جزء من
  -- المفتاح) — مفيش صفين بنفس الترتيب يخلّوا النتيجة عشوائية.
  select custom_role_id into _role_id
  from public.user_roles
  where user_id = _user_id and tenant_id = _tenant
  order by created_at desc nulls last, role
  limit 1;

  if _role_id is not null then
    select
      case _norm
        when 'discount' then max_discount_percentage
        when 'credit'   then max_credit_limit
        when 'invoice'  then max_invoice_amount
        else null
      end,
      coalesce(limit_enforcement ->> _norm, 'db')
    into _role_value, _enforcement
    from public.role_limits
    where role_id = _role_id and tenant_id = _tenant
    -- حتمي: أحدث صف بـupdated_at (وبعده created_at)، والفاصل النهائي id.
    order by coalesce(to_jsonb(role_limits) ->> 'updated_at',
                      to_jsonb(role_limits) ->> 'created_at') desc nulls last,
             coalesce(to_jsonb(role_limits) ->> 'id', '')
    limit 1;
  end if;

  -- المفتاح: الدور اللي تنفيذه مقفول بيعدّي من غير سقف
  if _enforcement = 'off' then
    return true;
  end if;

  _override_amount := case _norm
    when 'invoice'  then _o_inv
    when 'credit'   then _o_cred
    when 'discount' then _o_disc
    else null
  end;
  _max_value := public.ulim_effective(_override_amount, _role_value);
  if _max_value is null then
    return true;
  end if;
  return _amount <= _max_value;
end;
$fn$;

revoke all on function public.check_financial_limit(uuid, uuid, text, numeric) from public, anon;
grant execute on function public.check_financial_limit(uuid, uuid, text, numeric) to authenticated;

-- النسخة الـ٣ معامل — دي اللي التريجر بيناديها فعليًا. بتفوّض للـ٤ (أحدث تعريف).
create or replace function public.check_financial_limit(_user_id uuid, _limit_type text, _value numeric)
returns boolean
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare _tenant uuid;
begin
  -- غير المسجّل بيترفض صريح قبل أي قراءة، بنفس رمز الرفض بتاع التوقيع الرباعي.
  if not public.ulim_is_service_call() and auth.uid() is null then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
  end if;
  _tenant := public.get_current_tenant();
  if _tenant is null then
    raise exception 'AMBIGUOUS_TENANT: no tenant in session' using errcode = '22023';
  end if;
  return public.check_financial_limit(_user_id, _tenant, _limit_type, _value);
end;
$fn$;

revoke all on function public.check_financial_limit(uuid, text, numeric) from public, anon;
grant execute on function public.check_financial_limit(uuid, text, numeric) to authenticated;

-- ---------------------------------------------------------------------
-- 5) أرشفة: عمود واحد على tenants + إرجاع بأمر واحد
--    (مفيش شلالات، مفيش حذف بيانات)
-- ---------------------------------------------------------------------
alter table public.tenants add column if not exists archived_at timestamptz;

create index if not exists idx_tenants_archived_at
  on public.tenants (archived_at)
  where archived_at is not null;

comment on column public.tenants.archived_at is
  'H03: أرشفة شركة فيها بيانات مالية. الصفوف بتفضل زي ما هي، والقائمة الافتراضية بتخفيها.';

create or replace function public.platform_restore_tenant(_tenant_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _name text;
  _sid  uuid;
begin
  if not public.is_platform_owner(auth.uid()) then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  -- الإرجاع بيفك الأرشفة بس: مفيش فتح جلسة، ومفيش إرجاع صلاحيات ضاعت.
  update public.tenants
     set archived_at = null, updated_at = now()
   where id = _tenant_id and archived_at is not null
   returning name into _name;

  if _name is null then
    raise exception 'TENANT_NOT_ARCHIVED' using errcode = '22023';
  end if;

  select s.session_id into _sid
    from public.platform_tenant_sessions s where s.admin_id = auth.uid();

  insert into public.platform_audit_logs (admin_id, tenant_id, session_id, action, target_type, target_id, details)
  values (auth.uid(), _tenant_id, _sid, 'restore_tenant', 'tenant', _tenant_id::text,
          jsonb_build_object('company', _name));

  return jsonb_build_object('tenant_id', _tenant_id, 'company', _name, 'archived', false);
end
$fn$;

revoke all on function public.platform_restore_tenant(uuid) from public, anon;
grant execute on function public.platform_restore_tenant(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 6) تعديل بيانات الشركة
-- ---------------------------------------------------------------------
create or replace function public.platform_update_tenant(
  _tenant_id   uuid,
  _name        text default null,
  _slug        text default null,
  _trial_days  int  default null
) returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _before jsonb;
  _after  jsonb;
begin
  if not public.is_platform_owner(auth.uid()) then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  select to_jsonb(t) into _before from public.tenants t where t.id = _tenant_id;
  if _before is null then
    raise exception 'TENANT_NOT_FOUND' using errcode = '22023';
  end if;

  if _name is not null and length(btrim(_name)) < 2 then
    raise exception 'INVALID_COMPANY_NAME: اسم الشركة لازم حرفين على الأقل' using errcode = '22023';
  end if;
  -- نفس عقد السلَج بالظبط زي platform_provision_tenant_for_owner:
  -- نفس القواعد، نفس رسالة الرفض، ونفس قفل التزامن.
  if _slug is not null and btrim(_slug) <> '' then
    if btrim(_slug) !~ '^[a-z0-9-]{3,40}$' then
      raise exception 'INVALID_SLUG: حروف لاتينية صغيرة وأرقام وشرطات، من 3 لـ 40' using errcode = '22023';
    end if;
    perform pg_advisory_xact_lock(hashtext('provision_slug:' || lower(btrim(_slug))));
    if exists (select 1 from public.tenants t
                where lower(t.slug) = lower(btrim(_slug)) and t.id <> _tenant_id) then
      raise exception 'SLUG_TAKEN: الاسم المختصر % مستخدم بالفعل لشركة تانية', btrim(_slug)
        using errcode = '23505';
    end if;
  end if;
  if _trial_days is not null and (_trial_days < 0 or _trial_days > 90) then
    raise exception 'INVALID_TRIAL_DAYS' using errcode = '22023';
  end if;

  update public.tenants
     set name = coalesce(nullif(btrim(_name), ''), name),
         slug = coalesce(nullif(btrim(_slug), ''), slug),
         trial_ends_at = case when _trial_days is null then trial_ends_at
                              else now() + make_interval(days => _trial_days) end,
         updated_at = now()
   where id = _tenant_id;

  select to_jsonb(t) into _after from public.tenants t where t.id = _tenant_id;

  insert into public.platform_audit_logs (admin_id, tenant_id, session_id, action, target_type, target_id, details)
  values (auth.uid(), _tenant_id,
          (select s.session_id from public.platform_tenant_sessions s where s.admin_id = auth.uid()),
          'update_tenant', 'tenant', _tenant_id::text,
          jsonb_build_object('before', _before, 'after', _after));

  return jsonb_build_object('tenant_id', _tenant_id, 'before', _before, 'after', _after);
end
$fn$;

revoke all on function public.platform_update_tenant(uuid, text, text, int) from public, anon;
grant execute on function public.platform_update_tenant(uuid, text, text, int) to authenticated;

-- ---------------------------------------------------------------------
-- 7) حذف: أرشفة لو فيه أي بيانات، حذف فعلي لو مفيش
--    الحارس: كتابة اسم الشركة بالظبط. والأعداد بتتسجل مش كلمة «تم».
--    العدّ في دالة واحدة، والحوار بيسألها قبل ما يأكد — عشان يقول الحقيقة.
-- ---------------------------------------------------------------------
create or replace function public.platform_tenant_row_counts(_tenant_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  -- البنية اللي `provision_tenant_core` بيزرعها بنفسه لكل شركة جديدة.
  -- دي مش بيانات أعمال، ومش بتمنع الحذف الفعلي.
  _structure text[] := array[
    'user_tenants', 'user_roles', 'custom_roles', 'role_section_permissions',
    'chart_of_accounts', 'posting_account_map', 'fiscal_periods',
    'company_settings', 'tenant_appearance', 'role_field_permissions',
    -- append-only وعليهم FK على tenants: التجهيز نفسه بيكتبهم لكل شركة جديدة،
    -- فمستحيل يتصنّفوا بيانات أعمال وإلا الحذف الفعلي يبقى مستحيل للأبد.
    'activity_logs', 'audit_trail',
    -- H03: الجدولين دول أخدوا tenant_id في الميجريشن ده نفسه. سطر تدقيق
    -- الأرشفة وصّف جلسة منصة مش بيانات أعمال، وكان بيزوّد business_rows
    -- بعد كل أرشفة (3 → 4 في القياس). الاتنين سجلات منصة عن الشركة.
    'platform_audit_logs', 'platform_tenant_sessions'
  ];
  _business  jsonb := '{}'::jsonb;
  _struct    jsonb := '{}'::jsonb;
  _biz_rows  bigint := 0;
  _str_rows  bigint := 0;
  _n         bigint;
  _r         record;
begin
  if not public.is_platform_owner(auth.uid()) then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  -- من الكتالوج: أي جدول فيه tenant_id. اللي مش في قائمة البنية بيتحسب بيانات أعمال.
  for _r in
    select c.table_name
      from information_schema.columns c
      join information_schema.tables t
        on t.table_schema = c.table_schema and t.table_name = c.table_name
     where c.table_schema = 'public'
       and c.column_name = 'tenant_id'
       and t.table_type = 'BASE TABLE'
     order by c.table_name
  loop
    execute format('select count(*) from public.%I where tenant_id = $1', _r.table_name)
      into _n using _tenant_id;
    _n := coalesce(_n, 0);

    if _r.table_name = any(_structure) then
      if _n > 0 then
        _struct := _struct || jsonb_build_object(_r.table_name, _n);
        _str_rows := _str_rows + _n;
      end if;
    else
      if _n > 0 then
        _business := _business || jsonb_build_object(_r.table_name, _n);
        _biz_rows := _biz_rows + _n;
      end if;
    end if;
  end loop;

  -- صف المالك في user_tenants بنية؛ أي مستخدم تاني ضافه صاحب الشركة = بيانات أعمال.
  execute 'select count(*) from public.user_tenants where tenant_id = $1' into _n using _tenant_id;
  if coalesce(_n, 0) > 1 then
    _business := _business || jsonb_build_object('user_tenants', _n - 1);
    _biz_rows := _biz_rows + (_n - 1);
  end if;

  return jsonb_build_object(
    'business_rows',  _biz_rows,
    'structure_rows', _str_rows,
    'business',  _business,
    'structure', _struct
  );
end
$fn$;

revoke all on function public.platform_tenant_row_counts(uuid) from public, anon;
grant execute on function public.platform_tenant_row_counts(uuid) to authenticated;

-- معاينة قبل التأكيد: حجم اللي هيختفي
create or replace function public.platform_tenant_archive_preview(_tenant_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _name   text;
  _counts jsonb;
begin
  if not public.is_platform_owner(auth.uid()) then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  select t.name into _name from public.tenants t where t.id = _tenant_id;
  if _name is null then
    raise exception 'TENANT_NOT_FOUND' using errcode = '22023';
  end if;

  _counts := public.platform_tenant_row_counts(_tenant_id);

  return _counts || jsonb_build_object(
    'tenant_id', _tenant_id,
    'company', _name,
    'already_archived', exists (select 1 from public.tenants t where t.id = _tenant_id and t.archived_at is not null)
  );
end
$fn$;

revoke all on function public.platform_tenant_archive_preview(uuid) from public, anon;
grant execute on function public.platform_tenant_archive_preview(uuid) to authenticated;

-- الأرشفة: الشركة بتختفي من القائمة، وبياناتها تفضل زي ما هي، وبترجع بأمر واحد.
-- مفيش أي صف بيتحذف — لا بيانات شغل ولا بنية ولا سجلات.
create or replace function public.platform_archive_tenant(
  _tenant_id    uuid,
  _confirm_name text
) returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _name   text;
  _counts jsonb;
  _biz    bigint;
  _str    bigint;
  _sid    uuid;
begin
  if not public.is_platform_owner(auth.uid()) then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  select t.name into _name from public.tenants t where t.id = _tenant_id;
  if _name is null then
    raise exception 'TENANT_NOT_FOUND' using errcode = '22023';
  end if;

  if btrim(coalesce(_confirm_name, '')) <> btrim(_name) then
    raise exception 'NAME_MISMATCH: المتوقع "%" — اللي وصل "%"',
      _name, coalesce(_confirm_name, '<فاضي>')
      using errcode = '22023';
  end if;

  _counts := public.platform_tenant_row_counts(_tenant_id);
  _biz := coalesce((_counts->>'business_rows')::bigint, 0);
  _str := coalesce((_counts->>'structure_rows')::bigint, 0);

  select s.session_id into _sid
    from public.platform_tenant_sessions s
   where s.admin_id = auth.uid() and s.tenant_id = _tenant_id;

  -- السجل قبل التنفيذ
  insert into public.platform_audit_logs (admin_id, tenant_id, session_id, action, target_type, target_id, details)
  values (auth.uid(), _tenant_id, _sid, 'archive_tenant', 'tenant', _tenant_id::text,
          jsonb_build_object('company', _name,
                             'business_rows', _biz, 'structure_rows', _str,
                             'business', _counts->'business', 'structure', _counts->'structure'));

  update public.tenants
     set archived_at = coalesce(archived_at, now()), updated_at = now()
   where id = _tenant_id;

  -- الأرشفة بتقفل أي جلسة مفتوحة على الشركة دي — أي مالك منصة، مش اللي أرشف بس.
  delete from public.platform_tenant_sessions where tenant_id = _tenant_id;

  return jsonb_build_object('tenant_id', _tenant_id, 'company', _name, 'mode', 'archived',
                            'business_rows', _biz, 'structure_rows', _str,
                            'business', _counts->'business', 'structure', _counts->'structure');
end
$fn$;

revoke all on function public.platform_archive_tenant(uuid, text) from public, anon;
grant execute on function public.platform_archive_tenant(uuid, text) to authenticated;

-- ---------------------------------------------------------------------
-- 8) القائمة: تفضّل ترجّع archived_at عشان الشاشة تخفي المؤرشفة افتراضيًا
--    (تغيير نوع الإرجاع بيتطلب drop + create + إعادة المنح)
-- ---------------------------------------------------------------------
drop function if exists public.platform_tenants_overview();

create or replace function public.platform_tenants_overview()
returns table (
  id uuid, name text, slug text, is_active boolean,
  subscription_status text, effective_state text,
  trial_ends_at timestamptz, paid_until timestamptz,
  user_count bigint, created_at timestamptz, archived_at timestamptz,
  subscription_tier text
)
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
begin
  if not public.is_platform_owner(auth.uid()) then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  return query
  select t.id, t.name, t.slug, coalesce(t.is_active, true),
         t.subscription_status, public.tenant_subscription_state(t.id),
         t.trial_ends_at, t.paid_until,
         (select count(*) from public.user_tenants ut where ut.tenant_id = t.id),
         t.created_at, t.archived_at, t.subscription_tier
    from public.tenants t
   order by t.created_at desc;
end
$fn$;

revoke all on function public.platform_tenants_overview() from public, anon;
grant execute on function public.platform_tenants_overview() to authenticated;

-- ---------------------------------------------------------------------
-- 8) تعديل الاشتراك — كان لسه على is_platform_admin (أوسع من المالك).
--    الحارس بقى is_platform_owner، والسطر التدقيقي بياخد الشركة والجلسة.
--    المصدر: 20261228210000 سطر 1032 (أحدث تعريف).
-- ---------------------------------------------------------------------
create or replace function public.platform_set_subscription(
  _tenant_id uuid,
  _status    text,
  _paid_until timestamptz default null,
  _note      text default null
) returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _before text;
  _after  text;
begin
  if not public.is_platform_owner(auth.uid()) then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;
  if _status not in ('trial', 'active', 'comp', 'read_only', 'suspended') then
    raise exception 'INVALID_STATUS: %', _status using errcode = '22023';
  end if;
  if not exists (select 1 from public.tenants t where t.id = _tenant_id) then
    raise exception 'TENANT_NOT_FOUND' using errcode = '22023';
  end if;

  _before := public.tenant_subscription_state(_tenant_id);

  update public.tenants
     set subscription_status = _status,
         paid_until = case when _status = 'active' then coalesce(_paid_until, paid_until) else paid_until end,
         is_active  = case when _status = 'suspended' then false else true end,
         suspended_at = case when _status = 'suspended' then now() else null end,
         updated_at = now()
   where id = _tenant_id;

  _after := public.tenant_subscription_state(_tenant_id);

  insert into public.platform_audit_logs (admin_id, tenant_id, session_id, action, target_type, target_id, details)
  values (auth.uid(), _tenant_id,
          (select s.session_id from public.platform_tenant_sessions s where s.admin_id = auth.uid()),
          'set_subscription', 'tenant', _tenant_id::text,
          jsonb_build_object('status', _status, 'paid_until', _paid_until,
                             'before', _before, 'after', _after, 'note', _note));

  return jsonb_build_object('tenant_id', _tenant_id, 'before', _before, 'after', _after);
end
$fn$;

revoke all on function public.platform_set_subscription(uuid, text, timestamptz, text) from public, anon;
grant execute on function public.platform_set_subscription(uuid, text, timestamptz, text) to authenticated;
