-- 20261231010000_phase1_signup_lockdown.sql
--
-- الغرض: المرحلة ١ من خطة التسجيل — التسجيل يعمل حساب (بروفايل) بس، ومن غير أي شركة.
-- ومعاه: إغلاق الكتابة المباشرة على جدول الشركات من المتصفح، ودالة فحص هوية،
-- وحدود محاولات تسجيل لكل بريد ولكل IP، وتنظيف الحسابات غير المؤكدة (كود فقط،
-- مش مجدول).
--
-- المصدر: نص القاعدة المنشورة، مقروء من الكتالوج نفسه — مش نص المستودع، ومش من
-- قاعدة بناء. البصمة المرجعية لدالة التسجيل على المنشورة وقت بناء الحزمة:
--   md5(pg_get_functiondef('public.handle_new_user()')) = 672dc9c51f15e54770de0a4b42e91b7e
--   الطول = 1192
-- وبعد التطبيق بتبقى البصمة الجديدة: 8f3ce1db88da13ad3cec09116968cf03 · الطول 550
-- الحارس تحت بيقبل الاتنين، فالحزمة تتطبق أكتر من مرة بأمان.
--
-- اللي بتعمله على المنشورة: حاجة واحدة بس — استبدال نص handle_new_user بالنسخة
-- اللي مابتلمسش tenants خالص. الباقي كله كائنات جديدة أو منح/سحب صلاحيات.
--
-- مفيش أي كتابة على المنشورة من الملف ده. بيتطبق على قاعدة قياس أو بناء الأول.



-- ---------------------------------------------------------------------------
-- 0) الحارس: بصمة نص الدالة على القاعدة الحالية لازم تكون المنشورة أو النسخة الجديدة
-- ---------------------------------------------------------------------------
do $guard$
declare
  v_def text;
  v_md5 text;
  v_len integer;
begin
  v_def := pg_get_functiondef('public.handle_new_user()'::regprocedure);
  v_md5 := md5(v_def);
  v_len := length(v_def);

  raise notice 'PHASE1: db=% handle_new_user md5=% len=%', current_database(), v_md5, v_len;

  if v_md5 not in ('672dc9c51f15e54770de0a4b42e91b7e', '8f3ce1db88da13ad3cec09116968cf03') then
    -- قاعدة فيها بيانات = قاعدة حقيقية: الحارس بيفشل. قاعدة بناء من الصفر (مفيش
    -- مستخدمين ولا شركات) مفيش فيها «منشورة» تقارن بيها، فبتتخطى بنداء صريح
    -- SKIPPED بدل ما تعدّي في صمت.
    if exists (select 1 from auth.users) or exists (select 1 from public.tenants) then
      raise exception 'PHASE1_GUARD: handle_new_user مختلفة عن المنشورة (md5=%, len=%) — الحزمة اتوقفت', v_md5, v_len
        using hint = 'اقرأ نص الدالة من الكتالوج وقارنه قبل التطبيق.';
    end if;
    raise notice 'PHASE1_FINGERPRINT: SKIPPED fresh-build handle_new_user md5=% len=%', v_md5, v_len;
  end if;

  if not exists (
    select 1
      from pg_trigger t
      join pg_class c on c.oid = t.tgrelid
      join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'auth' and c.relname = 'users'
       and t.tgname = 'on_auth_user_created' and not t.tgisinternal
  ) then
    -- نفس القاعدة: تريجر الوصل مالوش معنى في بناء من الصفر (المستودع نفسه
    -- بيعتبره اختياري في نسخة مبنية من ميجريشنز). على قاعدة فيها بيانات،
    -- غيابه عيب حقيقي والملف بيتوقف.
    if exists (select 1 from auth.users) or exists (select 1 from public.tenants) then
      raise exception 'PHASE1_GUARD: تريجر on_auth_user_created مش موجود على auth.users';
    end if;
    raise notice 'PHASE1_FINGERPRINT: SKIPPED fresh-build on_auth_user_created trigger';
  end if;
end
$guard$;


-- ---------------------------------------------------------------------------
-- 1) handle_new_user — بروفايل بس، مفيش شركة ومفيش عضوية ومفيش إسناد دور.
--    الأساس: نص المنشورة. اللي اتشال: إنشاء tenants، صف user_tenants، نداء
--    assign_new_user_role. اللي فضل: نفس حساب الاسم ونفس insert على profiles
--    بنفس ON CONFLICT DO NOTHING.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  tname text;
BEGIN
  tname := COALESCE(NULLIF(NEW.raw_user_meta_data ->> 'full_name', ''), split_part(NEW.email, '@', 1));

  INSERT INTO public.profiles (id, full_name) VALUES (NEW.id, tname) ON CONFLICT (id) DO NOTHING;

  -- المرحلة ١: التسجيل بيعمل حساب بس. الشركة بتيجي بطلب وموافقة (المرحلة ٢)،
  -- والتجهيز الكامل بيتم بعد الموافقة — مش من تريجر التسجيل.
  RETURN NEW;
END;
$function$;

do $post$
declare
  v_md5 text;
begin
  v_md5 := md5(pg_get_functiondef('public.handle_new_user()'::regprocedure));
  if v_md5 <> '8f3ce1db88da13ad3cec09116968cf03' then
    raise exception 'PHASE1_POST: بصمة handle_new_user بعد التطبيق مختلفة (md5=%)', v_md5;
  end if;
  raise notice 'PHASE1: handle_new_user الجديدة md5=% len=%', v_md5,
    length(pg_get_functiondef('public.handle_new_user()'::regprocedure));
end
$post$;


-- ---------------------------------------------------------------------------
-- 2) جدول الشركات: القراءة مسموحة، والكتابة لأدوار محددة بس.
--    قبل الحزمة: authenticated عنده INSERT/UPDATE/DELETE مباشرة على الجدول
--    (relacl = arwdxtm)، وسياسة «Tenant admins can update their tenant» بتسمح
--    لمدير الشركة يعدّل أي عمود — بما فيه subscription_tier وtrial_ends_at
--    وis_active. يعني الترقية لنفسه من المتصفح.
--    بعد الحزمة: المتصفح بيقرأ بس، والإنشاء والتعديل بيمرّوا على دوال definer
--    محمية بدور المنصة.
-- ---------------------------------------------------------------------------
revoke insert, update, delete, truncate, references, trigger on public.tenants from anon;
revoke insert, update, delete, truncate, references, trigger on public.tenants from authenticated;

do $acl$
declare
  v_ins boolean;
  v_upd boolean;
  v_sel boolean;
begin
  select has_table_privilege('authenticated','public.tenants','INSERT'),
         has_table_privilege('authenticated','public.tenants','UPDATE'),
         has_table_privilege('authenticated','public.tenants','SELECT')
    into v_ins, v_upd, v_sel;
  if v_ins or v_upd then
    raise exception 'PHASE1_ACL: لسه فيه كتابة مباشرة لauthenticated (insert=%, update=%)', v_ins, v_upd;
  end if;
  if not v_sel then
    raise exception 'PHASE1_ACL: القراءة اتشالت بالغلط عن authenticated';
  end if;
  raise notice 'PHASE1: tenants acl — authenticated insert=% update=% select=%', v_ins, v_upd, v_sel;
end
$acl$;

-- مسار الإنشاء المحمي: دور المنصة بس.
create or replace function public.platform_create_tenant(
  p_name text,
  p_slug text default null,
  p_tier text default 'basic',
  p_domain text default null
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_id uuid;
  v_slug text;
begin
  if v_uid is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501';
  end if;
  if not public.is_platform_admin(v_uid) then
    raise exception 'NOT_PLATFORM_ADMIN' using errcode = '42501';
  end if;
  if coalesce(btrim(p_name), '') = '' then
    raise exception 'NAME_REQUIRED' using errcode = '22023';
  end if;

  v_slug := coalesce(
    nullif(btrim(p_slug), ''),
    lower(regexp_replace(btrim(p_name), '[^a-zA-Z0-9]+', '-', 'g')) || '-' || substr(gen_random_uuid()::text, 1, 8)
  );

  insert into public.tenants (name, slug, subscription_tier, domain)
  values (btrim(p_name), v_slug, coalesce(nullif(btrim(p_tier), ''), 'basic'), nullif(btrim(p_domain), ''))
  returning id into v_id;

  return v_id;
end;
$function$;

-- مسار التعديل المحمي: دور المنصة بس. الأعمدة المالية بتمر من هنا حصريًا.
create or replace function public.platform_update_tenant(
  p_id uuid,
  p_name text default null,
  p_slug text default null,
  p_tier text default null,
  p_domain text default null,
  p_is_active boolean default null
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501';
  end if;
  if not public.is_platform_admin(v_uid) then
    raise exception 'NOT_PLATFORM_ADMIN' using errcode = '42501';
  end if;

  update public.tenants t
     set name = coalesce(nullif(btrim(p_name), ''), t.name),
         slug = coalesce(nullif(btrim(p_slug), ''), t.slug),
         subscription_tier = coalesce(nullif(btrim(p_tier), ''), t.subscription_tier),
         domain = case when p_domain is null then t.domain else nullif(btrim(p_domain), '') end,
         is_active = coalesce(p_is_active, t.is_active),
         updated_at = now()
   where t.id = p_id;

  if not found then
    raise exception 'TENANT_NOT_FOUND' using errcode = 'P0002';
  end if;
end;
$function$;

-- مسار مدير الشركة نفسه: بيعدّل بيانات شركته (الاسم/الslug/الدومين) بس،
-- ومابيقربش الباقة ولا التجربة ولا التفعيل.
create or replace function public.update_own_tenant(
  p_name text default null,
  p_slug text default null,
  p_domain text default null
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_tid uuid;
begin
  if v_uid is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501';
  end if;

  v_tid := public.get_current_tenant();

  if not public.has_role(v_uid, 'admin'::public.app_role, v_tid) then
    raise exception 'NOT_TENANT_ADMIN' using errcode = '42501';
  end if;

  update public.tenants t
     set name = coalesce(nullif(btrim(p_name), ''), t.name),
         slug = coalesce(nullif(btrim(p_slug), ''), t.slug),
         domain = case when p_domain is null then t.domain else nullif(btrim(p_domain), '') end,
         updated_at = now()
   where t.id = v_tid;
end;
$function$;

revoke all on function public.update_own_tenant(text, text, text) from public, anon;
grant execute on function public.update_own_tenant(text, text, text) to authenticated, service_role;

revoke all on function public.platform_create_tenant(text, text, text, text) from public, anon;
revoke all on function public.platform_update_tenant(uuid, text, text, text, text, boolean) from public, anon;
grant execute on function public.platform_create_tenant(text, text, text, text) to authenticated, service_role;
grant execute on function public.platform_update_tenant(uuid, text, text, text, text, boolean) to authenticated, service_role;


-- ---------------------------------------------------------------------------
-- 3) public.account_identity() — فحص هوية للنداء نفسه، قراءة بس، من غير أي أثر
--    جانبي. خمس حالات: new · invited · member · platform_admin · suspended.
--    الترتيب: موقوف > مالك منصة > عضو > مدعو > جديد.
--    مفيش بارامتر مستخدم: الدالة بتحكي عن صاحب الطلب بس (auth.uid())، فمفيش
--    طريقة حد يقرأ حالة حساب تاني.
-- ---------------------------------------------------------------------------
create or replace function public.account_identity()
returns table (
  state text,
  tenant_id uuid,
  tenant_slug text,
  membership_role text,
  is_platform_admin boolean,
  pending_invite_tenant_id uuid
)
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  with me as (
    select auth.uid() as uid
  ),
  pa as (
    select exists (
      select 1 from public.platform_admins a
       where a.user_id = (select uid from me) and coalesce(a.is_active, true)
    ) as ok
  ),
  mem as (
    select ut.tenant_id, ut.role, t.slug, t.is_active, t.suspended_at
      from public.user_tenants ut
      join public.tenants t on t.id = ut.tenant_id
     where ut.user_id = (select uid from me)
     order by ut.is_default desc nulls last, ut.joined_at asc nulls last
     limit 1
  ),
  inv as (
    select i.tenant_id
      from public.invites i
      join auth.users u on u.id = (select uid from me)
     where i.email is not null
       and lower(i.email) = lower(u.email)
       and i.accepted_at is null
       and i.revoked_at is null
       and (i.expires_at is null or i.expires_at > now())
     order by i.created_at desc
     limit 1
  ),
  prof as (
    select coalesce(p.is_active, true) as active
      from public.profiles p
     where p.id = (select uid from me)
  )
  select
    case
      when (select uid from me) is null then 'new'
      when not coalesce((select active from prof), true) then 'suspended'
      when (select mem.suspended_at from mem) is not null then 'suspended'
      when (select mem.is_active from mem) is false then 'suspended'
      when (select pa.ok from pa) then 'platform_admin'
      when (select mem.tenant_id from mem) is not null then 'member'
      when (select inv.tenant_id from inv) is not null then 'invited'
      else 'new'
    end,
    (select mem.tenant_id from mem),
    (select mem.slug from mem),
    (select mem.role from mem),
    (select pa.ok from pa),
    (select inv.tenant_id from inv);
$function$;

revoke all on function public.account_identity() from public, anon;
grant execute on function public.account_identity() to authenticated, service_role;


-- ---------------------------------------------------------------------------
-- 4) حدود محاولات التسجيل — لكل بريد ولكل IP.
--    ملاحظة صريحة: نقطة التنفيذ الفعلية هي مسار التسجيل (Edge Function/الخادم)،
--    مش القاعدة، لأن Supabase Auth هو اللي بيستقبل الطلب. الدوال دي هي الفحص
--    والسجل اللي المسار بينده عليهم؛ الجدول مش مكشوف للمتصفح خالص.
--    السقوف: بريد ٣/ساعة و٨/يوم · IP ١٠/ساعة و٤٠/يوم. الاحتفاظ ٣٠ يوم.
-- ---------------------------------------------------------------------------
create table if not exists public.signup_attempts (
  id bigint generated always as identity primary key,
  email text not null,
  ip inet,
  outcome text not null default 'attempt'
    check (outcome in ('attempt', 'blocked', 'failed', 'verified')),
  created_at timestamptz not null default now()
);

create index if not exists signup_attempts_email_time_idx
  on public.signup_attempts (lower(email), created_at desc);
create index if not exists signup_attempts_ip_time_idx
  on public.signup_attempts (ip, created_at desc);

alter table public.signup_attempts enable row level security;
revoke all on public.signup_attempts from anon, authenticated;
grant select, insert, update, delete on public.signup_attempts to service_role;

create or replace function public.check_signup_rate_limit(
  p_email text,
  p_ip inet default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $function$
declare
  c_email_hour constant integer := 3;
  c_email_day  constant integer := 8;
  c_ip_hour    constant integer := 10;
  c_ip_day     constant integer := 40;
  v_email_hour integer := 0;
  v_email_day  integer := 0;
  v_ip_hour    integer := 0;
  v_ip_day     integer := 0;
  v_reason     text;
begin
  select count(*) filter (where a.created_at > now() - interval '1 hour'),
         count(*) filter (where a.created_at > now() - interval '24 hours')
    into v_email_hour, v_email_day
    from public.signup_attempts a
   where lower(a.email) = lower(coalesce(p_email, ''));

  if p_ip is not null then
    select count(*) filter (where a.created_at > now() - interval '1 hour'),
           count(*) filter (where a.created_at > now() - interval '24 hours')
      into v_ip_hour, v_ip_day
      from public.signup_attempts a
     where a.ip = p_ip;
  end if;

  v_reason := case
    when v_email_hour >= c_email_hour then 'email_hour'
    when v_email_day  >= c_email_day  then 'email_day'
    when v_ip_hour    >= c_ip_hour    then 'ip_hour'
    when v_ip_day     >= c_ip_day     then 'ip_day'
  end;

  return jsonb_build_object(
    'allowed', v_reason is null,
    'reason', v_reason,
    'email_1h', v_email_hour,
    'email_24h', v_email_day,
    'ip_1h', v_ip_hour,
    'ip_24h', v_ip_day
  );
end;
$function$;

create or replace function public.record_signup_attempt(
  p_email text,
  p_ip inet default null,
  p_outcome text default 'attempt'
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
begin
  if coalesce(btrim(p_email), '') = '' then
    raise exception 'EMAIL_REQUIRED' using errcode = '22023';
  end if;

  insert into public.signup_attempts (email, ip, outcome)
  values (lower(btrim(p_email)), p_ip, coalesce(p_outcome, 'attempt'));

  -- الاحتفاظ ٣٠ يوم — بيتنضف مع كل كتابة، مش بمهمة مجدولة.
  delete from public.signup_attempts where created_at < now() - interval '30 days';
end;
$function$;

create or replace function public.signup_gate(
  p_email text,
  p_ip inet default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_check jsonb;
begin
  v_check := public.check_signup_rate_limit(p_email, p_ip);

  if (v_check ->> 'allowed')::boolean then
    perform public.record_signup_attempt(p_email, p_ip, 'attempt');
  else
    perform public.record_signup_attempt(p_email, p_ip, 'blocked');
  end if;

  return v_check;
end;
$function$;

-- مسار المتصفح: بياخد الـIP من هيدر البوابة (request.headers) مش من العميل.
create or replace function public.signup_gate_public(p_email text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_ip inet;
  v_hdr jsonb;
begin
  begin
    v_hdr := nullif(current_setting('request.headers', true), '')::jsonb;
  exception when others then
    v_hdr := null;
  end;

  begin
    v_ip := nullif(split_part(coalesce(v_hdr ->> 'x-forwarded-for', ''), ',', 1), '')::inet;
  exception when others then
    v_ip := null;
  end;

  return public.signup_gate(p_email, v_ip);
end;
$function$;

revoke all on function public.signup_gate_public(text) from public;
grant execute on function public.signup_gate_public(text) to anon, authenticated, service_role;

revoke all on function public.check_signup_rate_limit(text, inet) from public, anon, authenticated;
revoke all on function public.record_signup_attempt(text, inet, text) from public, anon, authenticated;
revoke all on function public.signup_gate(text, inet) from public, anon, authenticated;
grant execute on function public.check_signup_rate_limit(text, inet) to service_role;
grant execute on function public.record_signup_attempt(text, inet, text) to service_role;
grant execute on function public.signup_gate(text, inet) to service_role;


-- ---------------------------------------------------------------------------
-- 5) تنظيف الحسابات غير المؤكدة بعد ٧ أيام — الكود فقط، مفيش جدولة.
--    بيحذف من auth.users بس، وبشروط: البريد والموبايل غير مؤكدين، والحساب مش
--    مالك منصة، ومش عضو في أي شركة. الحذف بيتسلسل لprofiles وباقي الجداول.
--    الافتراضي dry_run = true.
-- ---------------------------------------------------------------------------
create or replace function public.purge_unconfirmed_signups(
  p_days integer default 7,
  p_dry_run boolean default true,
  p_limit integer default 500
)
returns table (dry_run boolean, candidates bigint, deleted bigint)
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_ids uuid[];
  v_deleted bigint := 0;
begin
  if coalesce(p_days, 0) < 1 then
    raise exception 'BAD_DAYS' using errcode = '22023';
  end if;

  select coalesce(array_agg(s.id), '{}'::uuid[])
    into v_ids
    from (
      select u.id
        from auth.users u
       where u.email_confirmed_at is null
         and u.phone_confirmed_at is null
         and u.created_at < now() - make_interval(days => p_days)
         and not exists (select 1 from public.platform_admins a where a.user_id = u.id)
         and not exists (select 1 from public.user_tenants ut where ut.user_id = u.id)
       order by u.created_at
       limit greatest(coalesce(p_limit, 500), 1)
    ) s;

  if p_dry_run then
    return query select true, cardinality(v_ids)::bigint, 0::bigint;
    return;
  end if;

  delete from auth.users u where u.id = any (v_ids);
  get diagnostics v_deleted = row_count;

  return query select false, cardinality(v_ids)::bigint, v_deleted;
end;
$function$;

revoke all on function public.purge_unconfirmed_signups(integer, boolean, integer) from public, anon, authenticated;
grant execute on function public.purge_unconfirmed_signups(integer, boolean, integer) to service_role;
