-- =====================================================================
-- 20261230120000_h03d_review_fixes.sql
--
-- تصحيحات مراجعة الشريك على PR #66 (شاشة الشركات) — على رأس جديد مثبت.
-- مرجع المراجعة: peermsg-59ZDNSYS6KBFM0S73FW2EN4Y37 · peermsg-42WKW77F67YR9MW0GSJ1WD1VCR
-- (٣٠ ديسمبر ٢٠٢٦ ٧:١٠ ص، على الرأس 638a1480).
--
-- الموانع الخمسة اللي الملف ده بيقفلها — كل واحد بمقياس في
-- supabase/tests/h03_platform_session_acceptance.sql:
--
-- 1) التفويض والعزل: كتابة العميل على platform_admins اتشالت بالكامل. تعديل
--    أدوار المنصة بقى من دالة definer واحدة (platform_set_admin) بتتحقق من
--    مالك المنصة، بترفض تغيير صفك انت، وبترفض تسيب المنصة بلا مالك نشط،
--    وبتكتب سطر تدقيق. أي تغيير خارج الدالة (من إدارة القاعدة) بيقفل جلسات
--    صاحبه فورًا عبر trigger.
-- 2) إنهاء السياق والأرشفة: جلسة المنصة بقت مشروطة بوجود جلسة الدخول نفسها
--    في auth.sessions (مش بس تطابق المعرّف)، والخروج بيمسح صف auth.sessions
--    فبيقتل الجلسة على السيرفر عبر trigger. الشركة المؤرشفة بقت ميتة في كل
--    مسارات العضوية: is_tenant_member · tenant_is_writable · guard_tenant_write
--    · get_current_tenant · check_financial_limit.
-- 3) سلامة التدقيق: سطر التدقيق بيتكتب من الخادم بس، وبيربط الشركة والجلسة
--    بفحص عند الإدخال (platform_audit_bind)، والجدول append-only — مفيش
--    UPDATE/DELETE/TRUNCATE من أي دور تطبيقي ولا من دالة definer.
--    التعديل والإرجاع بقوا بياخدوا الجلسة الصالحة على الشركة نفسها، مش أي صف.
-- 4) حد المال: استثناء مالك المنصة اتشال من check_financial_limit — المالك
--    بيتقيّم بنفس القواعد زي أي حد. اختيار حد الدور بقى حتمي: أضيق سقف بين
--    أدوار المستخدم، مش «أحدث صف دور».
-- 5) الرجوع: ملف الـrollback بقى بيمتنع لو فيه دليل (شركة مؤرشفة أو سطر تدقيق
--    فيه سياق) وبيسيب أعمدة الدليل مكانها. بقاء الصفوف ≠ بقاء دليلها.
--
-- مفيش ميجريشن مطبّق اتعدّل. كل التغيير هنا، والـrollback بتاعه في
-- supabase/rollbacks/20261230120000_h03d_review_fixes_rollback.sql.
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- 1) جلسة الدخول: هل هي لسه موجودة على السيرفر؟
--
-- الفرق عن H03: هناك كان الربط بمعرّف الجلسة (claim) بس — صف بيفضل صالح لو
-- حد عنده نفس المعرّف، ومش بيثبت إن الجلسة لسه شغالة. هنا بنسأل auth.sessions
-- نفسها. مفيش جدول = فشل مقفول (false)، لأن غيابه معناه إننا مش قادرين نثبت
-- إن الجلسة لسه شغالة.
-- ---------------------------------------------------------------------
create or replace function public.platform_auth_session_live(_session_id uuid, _user_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _ok boolean;
begin
  if _session_id is null or _user_id is null then
    return false;
  end if;
  if to_regclass('auth.sessions') is null then
    return false;
  end if;
  execute
    'select exists (select 1 from auth.sessions a
                     where a.id = $1 and a.user_id = $2
                       and (a.not_after is null or a.not_after > now()))'
    into _ok using _session_id, _user_id;
  return coalesce(_ok, false);
end
$fn$;

revoke all on function public.platform_auth_session_live(uuid, uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 2) الجلسة السارية: مكان واحد بيحدد «مالك منصة داخل شركة» —
--    أهلية + سريان + شركة غير مؤرشفة + جلسة دخول موجودة + نفس جلسة الدخول.
--    كل الدوال اللي كانت بتكرر الشرط ده بقت بتقرا من هنا.
-- ---------------------------------------------------------------------
create or replace function public.platform_live_session()
returns table (tenant_id uuid, session_id uuid, auth_session_id uuid, expires_at timestamptz)
language sql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
  select s.tenant_id, s.session_id, s.auth_session_id, s.expires_at
    from public.platform_tenant_sessions s
    join public.tenants t on t.id = s.tenant_id
   where s.admin_id = auth.uid()
     and public.is_platform_owner(auth.uid())
     and s.expires_at > now()
     and t.archived_at is null
     and s.auth_session_id is not null
     and s.auth_session_id = nullif(auth.jwt() ->> 'session_id', '')::uuid
     and public.platform_auth_session_live(s.auth_session_id, s.admin_id)
   limit 1
$fn$;

revoke all on function public.platform_live_session() from public, anon;
grant execute on function public.platform_live_session() to authenticated;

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
  if auth.uid() is null then
    return null;
  end if;
  select l.tenant_id into _t from public.platform_live_session() l;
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
  _t    uuid;
  _exp  timestamptz;
  _name text;
begin
  if auth.uid() is null then
    return null;
  end if;

  select l.tenant_id, l.expires_at into _t, _exp from public.platform_live_session() l;

  if _t is null then
    return null;
  end if;

  select t.name into _name from public.tenants t where t.id = _t;
  return jsonb_build_object('tenant_id', _t, 'company', _name, 'expires_at', _exp);
end
$fn$;

revoke all on function public.platform_acting_session() from public, anon;
grant execute on function public.platform_acting_session() to authenticated;

-- ---------------------------------------------------------------------
-- 3) إنهاء السياق على السيرفر: خروج المستخدم = Supabase بتمسح صف
--    auth.sessions → التريجر ده بيمسح صف جلسة المنصة ويكتب سطر تدقيق.
--    الخروج بقى مضمون في القاعدة، مش «best effort» من التطبيق.
-- ---------------------------------------------------------------------
create or replace function public.platform_on_auth_session_end()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _t   uuid;
  _sid uuid;
begin
  select s.tenant_id, s.session_id into _t, _sid
    from public.platform_tenant_sessions s
   where s.admin_id = old.user_id
     and s.auth_session_id = old.id;

  -- السطر قبل المسح: فحص الربط بيلاقي الجلسة موجودة ومطابقة.
  if _t is not null then
    insert into public.platform_audit_logs
      (admin_id, tenant_id, session_id, action, target_type, target_id, details)
    values (old.user_id, _t, _sid, 'session_ended', 'tenant', _t::text,
            jsonb_build_object('reason', 'auth_session_deleted',
                               'auth_session_id', old.id));
  end if;

  delete from public.platform_tenant_sessions where auth_session_id = old.id;
  return null;
end
$fn$;

revoke all on function public.platform_on_auth_session_end() from public, anon, authenticated;

drop trigger if exists trg_platform_session_end on auth.sessions;
create trigger trg_platform_session_end
  after delete on auth.sessions
  for each row execute function public.platform_on_auth_session_end();

-- ---------------------------------------------------------------------
-- 4) كاتب سطر التدقيق الوحيد: الشركة والجلسة بيتحددوا من الخادم
-- ---------------------------------------------------------------------
create or replace function public.platform_audit_write(
  _action      text,
  _tenant_id   uuid,
  _target_type text,
  _target_id   text,
  _details     jsonb default '{}'::jsonb
) returns uuid
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _sid      uuid;
  _auth_sid uuid := nullif(auth.jwt() ->> 'session_id', '')::uuid;
  _id       uuid;
begin
  if not public.is_platform_owner(auth.uid()) then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  if $2 is not null then
    select l.session_id into _sid
      from public.platform_live_session() l
     where l.tenant_id = $2;
  end if;

  insert into public.platform_audit_logs
    (admin_id, tenant_id, session_id, action, target_type, target_id, details)
  values (auth.uid(), $2, _sid, $1, $3, $4,
          coalesce($5, '{}'::jsonb) || jsonb_build_object('acting_tenant', $2))
  returning id into _id;

  return _id;
end
$fn$;

revoke all on function public.platform_audit_write(text, uuid, text, text, jsonb) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 5) ربط سطر التدقيق عند الإدخال: الجلسة لازم تكون جلسة الدخول نفسها
--    وعلى نفس الشركة. أي سطر بجلسة على شركة تانية مرفوض.
-- ---------------------------------------------------------------------
create or replace function public.platform_audit_bind()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _auth_sid uuid := nullif(auth.jwt() ->> 'session_id', '')::uuid;
begin
  -- كتابة من الخادم (trigger صيانة أو دالة definer بلا JWT): مسموحة،
  -- ومصدرها الخادم نفسه. العميل مالوش أي صلاحية كتابة على الجدول أصلًا.
  if auth.uid() is null then
    return new;
  end if;

  if new.session_id is not null then
    if new.tenant_id is null then
      raise exception 'AUDIT_TENANT_REQUIRED: سطر بجلسة لازم يحمل الشركة'
        using errcode = '42501';
    end if;
    if not exists (
      select 1 from public.platform_tenant_sessions s
       where s.session_id = new.session_id
         and s.admin_id = new.admin_id
         and s.tenant_id = new.tenant_id
         and s.auth_session_id = _auth_sid) then
      raise exception 'AUDIT_SESSION_MISMATCH: الجلسة مش مربوطة بالشركة أو بجلسة الدخول دي'
        using errcode = '42501';
    end if;
  end if;

  new.details := coalesce(new.details, '{}'::jsonb)
                 || jsonb_build_object('auth_session_id', _auth_sid,
                                       'tenant_bound', new.tenant_id is not null);
  return new;
end
$fn$;

revoke all on function public.platform_audit_bind() from public, anon, authenticated;

drop trigger if exists trg_platform_audit_bind on public.platform_audit_logs;
create trigger trg_platform_audit_bind
  before insert on public.platform_audit_logs
  for each row execute function public.platform_audit_bind();

-- ---------------------------------------------------------------------
-- 6) سجل المنصة append-only: مفيش تعديل ولا حذف ولا تفريغ.
--    الاستثناء الوحيد المعلن: دور إدارة القاعدة (postgres) — نفس الحد
--    الموثّق في تحصين سجل التدقيق (الحماية بتغطي أدوار التطبيق، مش إدارة القاعدة).
-- ---------------------------------------------------------------------
create or replace function public.platform_audit_append_only()
returns trigger
language plpgsql
set search_path to 'public', 'pg_temp'
as $fn$
begin
  if current_user in ('postgres', 'supabase_admin') then
    if tg_op = 'DELETE' then
      return old;
    end if;
    return null;
  end if;

  raise exception 'PLATFORM_AUDIT_APPEND_ONLY: % على سطر تدقيق منصة مرفوض', tg_op
    using errcode = '42501',
          hint = 'سجل المنصة بيتكتب بس — ما بيتمسحش ولا بيتعدّل.';
end
$fn$;

revoke all on function public.platform_audit_append_only() from public, anon, authenticated;

drop trigger if exists trg_platform_audit_no_update on public.platform_audit_logs;
create trigger trg_platform_audit_no_update
  before update on public.platform_audit_logs
  for each row execute function public.platform_audit_append_only();

drop trigger if exists trg_platform_audit_no_delete on public.platform_audit_logs;
create trigger trg_platform_audit_no_delete
  before delete on public.platform_audit_logs
  for each row execute function public.platform_audit_append_only();

drop trigger if exists trg_platform_audit_no_truncate on public.platform_audit_logs;
create trigger trg_platform_audit_no_truncate
  before truncate on public.platform_audit_logs
  for each statement execute function public.platform_audit_append_only();

-- ---------------------------------------------------------------------
-- 7) نطاق إدارة المنصة: العميل ما بيكتبش platform_admins
--
-- كان فيه سياسة "Super admins can manage" FOR ALL — أي super_admin يقدر من
-- المتصفح يضيف/يعدّل/يشيل أي صف: يرقّي نفسه أو غيره، ويعطّل أي مالك، من غير
-- أي سطر تدقيق. ده بالظبط «نطاق إدارة الأدوار ما اتثبتش إنه محصور» في المراجعة.
--
-- البديل: دالة definer واحدة، بملكية مالك منصة، بحدود صريحة، وبتكتب تدقيق.
-- ---------------------------------------------------------------------
drop policy if exists "Super admins can manage" on public.platform_admins;
revoke insert, update, delete, truncate on public.platform_admins from authenticated, anon;

create or replace function public.platform_set_admin(
  _user_id   uuid,
  _role      text,
  _is_active boolean default true
) returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _before  jsonb;
  _after   jsonb;
  _others  int;
  _was_own boolean;
begin
  if not public.is_platform_owner(auth.uid()) then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  -- تغيير صفك انت مرفوض: أي توسّع صلاحيات لازم يمر على مالك تاني.
  if _user_id = auth.uid() then
    raise exception 'SELF_CHANGE_REFUSED: مينفعش تعدّل صلاحيتك انت — لازم مالك منصة تاني يعملها'
      using errcode = '42501';
  end if;

  if _role is null or _role not in ('super_admin', 'support', 'billing') then
    raise exception 'INVALID_ROLE: %', coalesce(_role, '<null>') using errcode = '22023';
  end if;
  if not exists (select 1 from auth.users u where u.id = _user_id) then
    raise exception 'USER_NOT_FOUND' using errcode = '22023';
  end if;

  select to_jsonb(pa) into _before from public.platform_admins pa where pa.user_id = _user_id;
  _was_own := coalesce(_before ->> 'is_active', 'false')::boolean
              and coalesce(_before ->> 'role', '') = 'super_admin';

  -- آخر مالك نشط ما يتشالش: المنصة ما تفضلش بلا مالك.
  if _was_own and (_is_active is not true or _role <> 'super_admin') then
    select count(*) into _others
      from public.platform_admins pa
     where pa.user_id <> _user_id and pa.is_active and pa.role = 'super_admin';
    if _others = 0 then
      raise exception 'LAST_SUPER_ADMIN: مينفعش تسيب المنصة بلا مالك نشط'
        using errcode = '22023';
    end if;
  end if;

  insert into public.platform_admins (user_id, role, is_active, created_by)
  values (_user_id, _role, _is_active, auth.uid())
  on conflict (user_id) do update
    set role = excluded.role,
        is_active = excluded.is_active,
        updated_at = now();

  select to_jsonb(pa) into _after from public.platform_admins pa where pa.user_id = _user_id;

  perform public.platform_audit_write(
    case when _was_own and (_is_active is not true or _role <> 'super_admin')
         then 'revoke_platform_admin' else 'set_platform_admin' end,
    null, 'platform_admin', _user_id::text,
    jsonb_build_object('before', _before, 'after', _after));

  return jsonb_build_object('user_id', _user_id, 'before', _before, 'after', _after);
end
$fn$;

revoke all on function public.platform_set_admin(uuid, text, boolean) from public, anon;
grant execute on function public.platform_set_admin(uuid, text, boolean) to authenticated;

-- أي تغيير في الأهلية (حتى من إدارة القاعدة، بره الدالة) بيقفل الجلسات فورًا.
-- «إعادة الدخول بعد سحب الأهلية» = لازم دخول جديد صريح بعد ما الأهلية ترجع.
create or replace function public.platform_admin_eligibility_changed()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
begin
  if tg_op = 'DELETE' then
    delete from public.platform_tenant_sessions where admin_id = old.user_id;
    return old;
  end if;

  if new.is_active is not true or new.role <> 'super_admin' then
    delete from public.platform_tenant_sessions where admin_id = new.user_id;
  end if;
  return new;
end
$fn$;

revoke all on function public.platform_admin_eligibility_changed() from public, anon, authenticated;

drop trigger if exists trg_platform_admin_eligibility on public.platform_admins;
create trigger trg_platform_admin_eligibility
  after insert or update or delete on public.platform_admins
  for each row execute function public.platform_admin_eligibility_changed();

-- قراءة سجل المنصة: أضيق قراءة — مالك المنصة بس (كانت is_platform_admin،
-- يعني support وbilling بيقروا سجل المنصة كله).
drop policy if exists "Platform admins can view audit logs" on public.platform_audit_logs;
create policy "Platform owners can view audit logs"
  on public.platform_audit_logs
  for select
  to authenticated
  using (public.is_platform_owner(auth.uid()));

-- ---------------------------------------------------------------------
-- 8) دخول وخروج الشركة — سطر التدقيق من الكاتب الوحيد
-- ---------------------------------------------------------------------
create or replace function public.platform_enter_tenant(_tenant_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _exp      timestamptz := now() + interval '60 minutes';
  _name     text;
  _archived timestamptz;
  _sid      uuid := gen_random_uuid();
  _auth_sid uuid := nullif(auth.jwt() ->> 'session_id', '')::uuid;
begin
  if not public.is_platform_owner(auth.uid()) then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  -- جلسة الدخول لازم تكون موجودة على السيرفر — من غيرها الجلسة عمرها صفر.
  if not public.platform_auth_session_live(_auth_sid, auth.uid()) then
    raise exception 'AUTH_SESSION_NOT_LIVE: جلسة الدخول مش موجودة أو منتهية — سجّل دخول تاني'
      using errcode = '42501';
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
  values (auth.uid(), _tenant_id, _sid, _auth_sid, now(), _exp)
  on conflict (admin_id) do update
    set tenant_id = excluded.tenant_id,
        session_id = excluded.session_id,
        auth_session_id = excluded.auth_session_id,
        entered_at = excluded.entered_at,
        expires_at = excluded.expires_at;

  perform public.platform_audit_write('enter_tenant', _tenant_id, 'tenant', _tenant_id::text,
    jsonb_build_object('company', _name, 'expires_at', _exp));

  return jsonb_build_object('tenant_id', _tenant_id, 'company', _name,
                            'session_id', _sid, 'expires_at', _exp,
                            'bound_to_login', _auth_sid is not null);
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
begin
  if not public.is_platform_owner(auth.uid()) then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  select s.tenant_id into _t
    from public.platform_tenant_sessions s where s.admin_id = auth.uid();

  -- السطر قبل المسح: الكاتب بيلاقي الجلسة الصالحة وياخد معرّفها.
  if _t is not null then
    perform public.platform_audit_write('leave_tenant', _t, 'tenant', _t::text, '{}'::jsonb);
  end if;

  delete from public.platform_tenant_sessions where admin_id = auth.uid();
  return _t is not null;
end
$fn$;

revoke all on function public.platform_leave_tenant() from public, anon;
grant execute on function public.platform_leave_tenant() to authenticated;

-- ---------------------------------------------------------------------
-- 9) الإرجاع والتعديل: الشركة والجلسة بيتحددوا على الشركة نفسها
--    (كان الإرجاع بياخد أي صف جلسة للمالك، ولو على شركة تانية)
-- ---------------------------------------------------------------------
create or replace function public.platform_restore_tenant(_tenant_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _name text;
begin
  if not public.is_platform_owner(auth.uid()) then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  update public.tenants
     set archived_at = null, updated_at = now()
   where id = _tenant_id and archived_at is not null
   returning name into _name;

  if _name is null then
    raise exception 'TENANT_NOT_ARCHIVED' using errcode = '22023';
  end if;

  -- مفيش فتح جلسة، ومفيش إرجاع صلاحيات ضاعت: السطر بيحمل الشركة، والجلسة
  -- بس لو كانت جلسة صالحة على نفس الشركة (وإلا null صريح).
  perform public.platform_audit_write('restore_tenant', _tenant_id, 'tenant', _tenant_id::text,
    jsonb_build_object('company', _name));

  return jsonb_build_object('tenant_id', _tenant_id, 'company', _name, 'archived', false);
end
$fn$;

revoke all on function public.platform_restore_tenant(uuid) from public, anon;
grant execute on function public.platform_restore_tenant(uuid) to authenticated;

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

  perform public.platform_audit_write('update_tenant', _tenant_id, 'tenant', _tenant_id::text,
    jsonb_build_object('before', _before, 'after', _after));

  return jsonb_build_object('tenant_id', _tenant_id, 'before', _before, 'after', _after);
end
$fn$;

revoke all on function public.platform_update_tenant(uuid, text, text, int) from public, anon;
grant execute on function public.platform_update_tenant(uuid, text, text, int) to authenticated;

-- ---------------------------------------------------------------------
-- 10) الأرشفة والاشتراك — نفس المنطق، وسطر التدقيق من الكاتب الوحيد
-- ---------------------------------------------------------------------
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

  perform public.platform_audit_write('archive_tenant', _tenant_id, 'tenant', _tenant_id::text,
    jsonb_build_object('company', _name,
                       'business_rows', _biz, 'structure_rows', _str,
                       'business', _counts->'business', 'structure', _counts->'structure'));

  update public.tenants
     set archived_at = coalesce(archived_at, now()), updated_at = now()
   where id = _tenant_id;

  delete from public.platform_tenant_sessions where tenant_id = _tenant_id;

  return jsonb_build_object('tenant_id', _tenant_id, 'company', _name, 'mode', 'archived',
                            'business_rows', _biz, 'structure_rows', _str,
                            'business', _counts->'business', 'structure', _counts->'structure');
end
$fn$;

revoke all on function public.platform_archive_tenant(uuid, text) from public, anon;
grant execute on function public.platform_archive_tenant(uuid, text) to authenticated;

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

  perform public.platform_audit_write('set_subscription', _tenant_id, 'tenant', _tenant_id::text,
    jsonb_build_object('status', _status, 'paid_until', _paid_until,
                       'before', _before, 'after', _after, 'note', _note));

  return jsonb_build_object('tenant_id', _tenant_id, 'before', _before, 'after', _after);
end
$fn$;

revoke all on function public.platform_set_subscription(uuid, text, timestamptz, text) from public, anon;
grant execute on function public.platform_set_subscription(uuid, text, timestamptz, text) to authenticated;

-- ---------------------------------------------------------------------
-- 11) الشركة المؤرشفة: ميتة في كل مسار عضوية، مش في get_current_tenant بس
-- ---------------------------------------------------------------------
create or replace function public.is_tenant_member(_user_id uuid, _tenant_id uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public'
as $function$
  select exists (
    select 1
      from public.user_tenants ut
      join public.tenants t on t.id = ut.tenant_id
     where ut.user_id = _user_id
       and ut.tenant_id = _tenant_id
       and t.archived_at is null
  )
$function$;

revoke all on function public.is_tenant_member(uuid, uuid) from public, anon;
grant execute on function public.is_tenant_member(uuid, uuid) to authenticated;

create or replace function public.tenant_is_writable(_tenant_id uuid default public.get_current_tenant())
returns boolean
language sql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
  select coalesce(
    (select t.archived_at is null
       from public.tenants t where t.id = _tenant_id), false)
  and coalesce(public.tenant_subscription_state(_tenant_id) in ('trial', 'active', 'grace'), false);
$fn$;

revoke all on function public.tenant_is_writable(uuid) from public, anon;
grant execute on function public.tenant_is_writable(uuid) to authenticated;

create or replace function public.guard_tenant_write()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _tenant uuid;
  _state  text;
begin
  if auth.uid() is null then
    return null;
  end if;
  if public.is_platform_admin(auth.uid()) then
    return null;
  end if;

  _tenant := public.get_current_tenant();
  if _tenant is null then
    return null;
  end if;

  -- أرشفة = توقف تام للكتابة، حتى لو الاشتراك لسه ساري.
  if exists (select 1 from public.tenants t where t.id = _tenant and t.archived_at is not null) then
    raise exception 'TENANT_ARCHIVED: الشركة مؤرشفة — % على % مرفوض.',
      tg_op, tg_table_name
      using errcode = '42501',
            hint = 'الشركة بتترجع من صفحة الشركات. البيانات كلها زي ما هي.';
  end if;

  _state := public.tenant_subscription_state(_tenant);
  if public.tenant_is_writable(_tenant) then
    return null;
  end if;

  raise exception 'TENANT_READ_ONLY: الشركة في وضع «%» — % على % مرفوض. البيانات محفوظة، ومفيش مسح.',
    _state, tg_op, tg_table_name
    using errcode = '42501',
          hint = 'القراءة شغالة. الكتابة بترجع بعد تجديد الاشتراك.';
end
$fn$;

revoke all on function public.guard_tenant_write() from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 12) حد المال: مفيش استثناء لمالك المنصة، والاختيار حتمي
--     (أضيق سقف بين أدوار المستخدم — مش «أحدث صف دور»)
-- ---------------------------------------------------------------------
create or replace function public.check_financial_limit(_user_id uuid, _tenant uuid, _limit_type text, _amount numeric)
returns boolean
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _max_value numeric;
  _role_value numeric;
  _any_off boolean := false;
  _override_amount numeric;
  _o_inv numeric; _o_cred numeric; _o_disc numeric; _o_susp timestamptz;
  _norm text;
  _is_service boolean;
begin
  _is_service := public.ulim_is_service_call();
  if _is_service then
    null;
  elsif auth.uid() is null then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
  end if;

  if _user_id is null or _tenant is null or _amount is null then
    return false;
  end if;

  if auth.uid() is not null and _user_id is distinct from auth.uid() then
    raise exception 'PERMISSION_DENIED: التقييم للمستدعي نفسه بس' using errcode = '42501';
  end if;
  if not _is_service and _tenant is distinct from public.get_current_tenant() then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;

  -- شركة مؤرشفة: مفيش اعتماد مالي عليها، لأي حد.
  if exists (select 1 from public.tenants t where t.id = $2 and t.archived_at is not null) then
    raise exception 'TENANT_ARCHIVED' using errcode = '42501';
  end if;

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
  where user_id = $1 and tenant_id = $2
  limit 1;

  if _o_susp is not null then
    return _amount <= 0;
  end if;

  -- حتمي: مفيش «صف دور مختار». بنقيّم كل أدوار المستخدم وناخد أضيق سقف.
  -- لو أي دور مقفول التنفيذ (off) ومالوش سقف، ده ما بيرفعش سقف دور تاني.
  select min(case _norm
               when 'discount' then rl.max_discount_percentage
               when 'credit'   then rl.max_credit_limit
               when 'invoice'  then rl.max_invoice_amount
             end)
    into _role_value
    from public.role_limits rl
   where rl.tenant_id = $2
     and rl.role_id in (select ur.custom_role_id
                          from public.user_roles ur
                         where ur.user_id = $1
                           and ur.tenant_id = $2
                           and ur.custom_role_id is not null)
     and coalesce(rl.limit_enforcement ->> _norm, 'db') <> 'off';

  select exists (
    select 1
      from public.role_limits rl
     where rl.tenant_id = $2
       and rl.role_id in (select ur.custom_role_id
                            from public.user_roles ur
                           where ur.user_id = $1
                             and ur.tenant_id = $2
                             and ur.custom_role_id is not null)
       and coalesce(rl.limit_enforcement ->> _norm, 'db') = 'off')
    into _any_off;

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

-- ---------------------------------------------------------------------
-- 13) فحص ذاتي: الحزم اللي اتقفلت لازم تفضل مقفولة في أي بناء جديد.
--     لو أي حارس اتحرك، الميجريشن بيفشل بدل ما يعدّي بصمت.
-- ---------------------------------------------------------------------
do $self$
declare
  _n int;
begin
  select count(*) into _n from pg_policies
   where schemaname = 'public' and tablename = 'platform_admins'
     and cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL');
  if _n <> 0 then
    raise exception 'H03D_FAILED: platform_admins لسه فيها سياسة كتابة (%)', _n;
  end if;

  select count(*) into _n from pg_policies
   where schemaname = 'public' and tablename = 'platform_audit_logs'
     and cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL');
  if _n <> 0 then
    raise exception 'H03D_FAILED: platform_audit_logs لسه فيها سياسة كتابة (%)', _n;
  end if;

  select count(*) into _n from pg_trigger
   where tgrelid = 'public.platform_audit_logs'::regclass and not tgisinternal
     and tgname in ('trg_platform_audit_no_update', 'trg_platform_audit_no_delete',
                    'trg_platform_audit_no_truncate', 'trg_platform_audit_bind');
  if _n <> 4 then
    raise exception 'H03D_FAILED: حراس سجل المنصة ناقصين (% من 4)', _n;
  end if;

  select count(*) into _n from pg_trigger
   where tgrelid = 'auth.sessions'::regclass and not tgisinternal
     and tgname = 'trg_platform_session_end';
  if _n <> 1 then
    raise exception 'H03D_FAILED: تريجر إنهاء الجلسة مش موجود';
  end if;

  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname = 'public' and p.proname = 'check_financial_limit'
                and pg_get_functiondef(p.oid) ilike '%platform_acting_tenant%') then
    raise exception 'H03D_FAILED: استثناء مالك المنصة لسه في check_financial_limit';
  end if;
end $self$;

commit;
