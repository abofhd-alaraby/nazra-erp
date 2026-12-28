-- =====================================================================
-- H04 — 4.24 «دعوة الموظف بدور» (بلا شركات جديدة) + 4.17 «تجاوزات المستخدم بأثر»
-- package id : H04-v1
-- built on   : published DB catalog measured 2026-12-28 14:10 Africa/Cairo
--              catalog fingerprint rows=1516 sha256=11a15eb2c512fecffb765fb3b08400fa73cf0995207c2164046dde0fcd868edd
-- baseline   : local copy from snapshot POST-POLICY-20261228-075803 (118 tables / 840 policies)
-- تنبيه أمني (مقيس 2026-12-28 14:23): mailer_autoconfirm=true على المشروع، يعني أي حد
-- يقدر يعمل حساب بأي بريد. شرط email_confirmed_at وشرط مطابقة البريد مش بيحمّوا حاجة،
-- والتوكن هو السر الوحيد. تسليم التوكن لازم يكون على قناة خاصة للموظف نفسه — أي قناة
-- جماعية = أي حد ياخد الدور. وحجز البريد ممكن (حد يسجّل ببريد المدعو فيمنع المدعو).
-- scope      : public.invites (new) · public.create_invite · public.list_invites ·
--              public.revoke_invite · public.handle_new_user (replace) ·
--              public.user_limit_overrides (audit trigger + created_by default)
-- does NOT touch: tenants, user_tenants, user_roles data, auth schema, any money column,
--                 any function grant (no EXECUTE revoked from anyone)
-- =====================================================================
-- ملاحظة: مفيش begin/commit هنا. التنفيذ بـ psql -1 (معاملة واحدة) أو من داخل معاملة الاختبار.

-- ---------------------------------------------------------------------
-- 4.24 / 1 — جدول الدعوات
-- ---------------------------------------------------------------------
create table if not exists public.invites (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants(id) on delete cascade,
  email           text not null,
  role            public.app_role not null,
  custom_role_id  uuid references public.custom_roles(id),
  token_hash      text not null,
  invited_by      uuid not null,
  expires_at      timestamptz not null,
  accepted_at     timestamptz,
  accepted_by     uuid,
  revoked_at      timestamptz,
  created_at      timestamptz not null default now(),
  constraint invites_email_norm check (email = lower(btrim(email)))
);

create unique index if not exists ux_invites_token on public.invites (token_hash);
create unique index if not exists ux_invites_pending on public.invites (tenant_id, email)
  where accepted_at is null and revoked_at is null;
create index if not exists ix_invites_tenant on public.invites (tenant_id);

alter table public.invites enable row level security;
revoke all on public.invites from anon, authenticated;
grant select on public.invites to authenticated;

drop policy if exists invites_admin_read on public.invites;
create policy invites_admin_read on public.invites
  for select to authenticated
  using (
    tenant_id = public.get_current_tenant()
    and public.has_role(auth.uid(), 'admin'::public.app_role)
  );

drop trigger if exists audit_invites on public.invites;
create trigger audit_invites
  after insert or update or delete on public.invites
  for each row execute function public.track_changes();

-- ---------------------------------------------------------------------
-- 4.24 / 2 — إنشاء الدعوة (الأدمن فقط، في شركته فقط)
-- ---------------------------------------------------------------------
create or replace function public.create_invite(
  _email text,
  _role public.app_role,
  _custom_role_id uuid default null,
  _expires_in_hours integer default 168
) returns jsonb
language plpgsql
security definer
set search_path to 'public', 'auth', 'pg_temp'
as $fn$
declare
  _tenant uuid;
  _norm   text;
  _token  text;
  _id     uuid;
  _exp    timestamptz;
begin
  _tenant := public.get_current_tenant();
  if _tenant is null then
    raise exception 'NO_TENANT' using errcode = '42501';
  end if;
  if not public.has_role(auth.uid(), 'admin'::public.app_role, _tenant) then
    raise exception 'NOT_ADMIN' using errcode = '42501';
  end if;

  _norm := lower(btrim(coalesce(_email, '')));
  if _norm !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    raise exception 'INVALID_EMAIL' using errcode = '22023';
  end if;
  if _expires_in_hours is null or _expires_in_hours < 1 or _expires_in_hours > 720 then
    raise exception 'INVALID_EXPIRY' using errcode = '22023';
  end if;
  -- الدور المخصص: لو الأدمن ما اختارش، ناخد الدور المخصص النظامي للشركة اللي أساسه نفس الدور.
  -- القاعدة في القاعدة (guard_user_roles_custom_role) بترفض أي دور غير admin بلا دور مخصص،
  -- فالمسار الشائع (أدمن بيدعو موظف sales) لازم يمشي من غير أي خطوة زيادة.
  if _custom_role_id is null and _role <> 'admin' then
    select cr.id into _custom_role_id
      from public.custom_roles cr
     where cr.tenant_id = _tenant and cr.base_role = _role and cr.is_system
     order by cr.created_at
     limit 1;
  end if;

  if _custom_role_id is not null then
    if not exists (
         select 1 from public.custom_roles cr
          where cr.id = _custom_role_id and (cr.tenant_id = _tenant or cr.tenant_id is null)
       ) then
      raise exception 'INVALID_CUSTOM_ROLE' using errcode = '22023';
    end if;
    if exists (
         select 1 from public.custom_roles cr
          where cr.id = _custom_role_id and cr.base_role is not null and cr.base_role <> _role
       ) then
      raise exception 'CUSTOM_ROLE_BASE_ROLE_MISMATCH' using errcode = '22023';
    end if;
  elsif _role <> 'admin' then
    raise exception 'CUSTOM_ROLE_REQUIRED' using errcode = '22023';
  end if;

  -- already a member of this tenant?
  if exists (
       select 1 from auth.users u
         join public.user_tenants ut on ut.user_id = u.id
        where lower(u.email) = _norm and ut.tenant_id = _tenant
     ) then
    raise exception 'ALREADY_MEMBER' using errcode = '23505';
  end if;

  -- replace any stale pending invite for the same address in this tenant
  update public.invites i
     set revoked_at = now()
   where i.tenant_id = _tenant and i.email = _norm
     and i.accepted_at is null and i.revoked_at is null;

  _token := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
  _exp   := now() + make_interval(hours => _expires_in_hours);

  insert into public.invites (tenant_id, email, role, custom_role_id, token_hash, invited_by, expires_at)
  values (_tenant, _norm, _role, _custom_role_id,
          encode(sha256(convert_to(_token, 'UTF8')), 'hex'), auth.uid(), _exp)
  returning id into _id;

  return jsonb_build_object(
    'invite_id', _id,
    'email', _norm,
    'role', _role,
    'expires_at', _exp,
    'token', _token          -- raw token returned exactly once, never stored
  );
end;
$fn$;

revoke all on function public.create_invite(text, public.app_role, uuid, integer) from public, anon;
grant execute on function public.create_invite(text, public.app_role, uuid, integer) to authenticated;

-- ---------------------------------------------------------------------
-- 4.24 / 3 — قائمة الدعوات وسحبها
-- ---------------------------------------------------------------------
create or replace function public.list_invites()
returns table (
  id uuid, email text, role public.app_role, custom_role_id uuid,
  expires_at timestamptz, accepted_at timestamptz, revoked_at timestamptz, created_at timestamptz
)
language sql
stable
security definer
set search_path to 'public', 'auth', 'pg_temp'
as $fn$
  select i.id, i.email, i.role, i.custom_role_id, i.expires_at, i.accepted_at, i.revoked_at, i.created_at
    from public.invites i
   where i.tenant_id = public.get_current_tenant()
     and public.has_role(auth.uid(), 'admin'::public.app_role)
   order by i.created_at desc;
$fn$;

revoke all on function public.list_invites() from public, anon;
grant execute on function public.list_invites() to authenticated;

create or replace function public.revoke_invite(_invite_id uuid)
returns boolean
language plpgsql
security definer
set search_path to 'public', 'auth', 'pg_temp'
as $fn$
declare _tenant uuid;
begin
  _tenant := public.get_current_tenant();
  if _tenant is null or not public.has_role(auth.uid(), 'admin'::public.app_role, _tenant) then
    raise exception 'NOT_ADMIN' using errcode = '42501';
  end if;
  update public.invites i
     set revoked_at = now()
   where i.id = _invite_id and i.tenant_id = _tenant
     and i.accepted_at is null and i.revoked_at is null;
  return found;
end;
$fn$;

revoke all on function public.revoke_invite(uuid) from public, anon;
grant execute on function public.revoke_invite(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 4.24 / 4 — جدول محاولات الاسترداد (أول مؤشر على حد بيجرّب)
-- ---------------------------------------------------------------------
create table if not exists public.invite_redemption_attempts (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid,
  tenant_id   uuid,
  email       text,
  token_prefix text,
  outcome     text not null,
  detail      text,
  created_at  timestamptz not null default now()
);
alter table public.invite_redemption_attempts enable row level security;
revoke all on public.invite_redemption_attempts from anon, authenticated;
grant select on public.invite_redemption_attempts to authenticated;
drop policy if exists invite_attempts_admin_read on public.invite_redemption_attempts;
create policy invite_attempts_admin_read on public.invite_redemption_attempts
  for select to authenticated
  using (tenant_id = public.get_current_tenant()
         and public.has_role(auth.uid(), 'admin'::public.app_role));
create index if not exists ix_invite_attempts_created on public.invite_redemption_attempts (created_at desc);

-- ---------------------------------------------------------------------
-- 4.24 / 5 — الاسترداد بالتوكن فقط. مفيش استرداد بالبريد.
-- ---------------------------------------------------------------------
create or replace function public.redeem_invite(_user_id uuid, _token text)
returns boolean
language plpgsql
security definer
set search_path to 'public', 'auth', 'pg_temp'
as $fn$
declare
  _hash  text;
  _email text;
  _inv   public.invites;
begin
  if _user_id is null or _token is null or length(btrim(_token)) < 32 then
    insert into public.invite_redemption_attempts (user_id, tenant_id, email, token_prefix, outcome, detail)
    values (_user_id, null, null, left(coalesce(_token,''), 6), 'rejected', 'bad_input');
    return false;
  end if;

  _hash := encode(sha256(convert_to(btrim(_token), 'UTF8')), 'hex');
  select u.email into _email from auth.users u where u.id = _user_id;

  select * into _inv
    from public.invites i
   where i.token_hash = _hash
     and i.accepted_at is null
     and i.revoked_at is null
     and i.expires_at > now()
   limit 1
   for update;

  if not found then
    insert into public.invite_redemption_attempts (user_id, tenant_id, email, token_prefix, outcome, detail)
    values (_user_id, _inv.tenant_id, _email, left(btrim(_token), 6), 'rejected', 'no_matching_valid_invite');
    return false;
  end if;

  -- التوكن لبريد معيّن: الحساب لازم يكون بنفس البريد
  if _email is null or lower(btrim(_email)) <> _inv.email then
    insert into public.invite_redemption_attempts (user_id, tenant_id, email, token_prefix, outcome, detail)
    values (_user_id, _inv.tenant_id, _email, left(btrim(_token), 6), 'rejected', 'email_mismatch');
    return false;
  end if;

  if exists (select 1 from public.user_tenants ut where ut.user_id = _user_id and ut.tenant_id = _inv.tenant_id) then
    update public.invites i set revoked_at = now() where i.id = _inv.id;
    insert into public.invite_redemption_attempts (user_id, tenant_id, email, token_prefix, outcome, detail)
    values (_user_id, _inv.tenant_id, _email, left(btrim(_token), 6), 'rejected', 'already_member');
    return false;
  end if;

  insert into public.user_tenants (user_id, tenant_id, role, is_default)
  values (_user_id, _inv.tenant_id, case when _inv.role = 'admin' then 'owner' else 'member' end, true)
  on conflict do nothing;

  insert into public.user_roles (user_id, role, tenant_id, custom_role_id)
  values (_user_id, _inv.role, _inv.tenant_id, _inv.custom_role_id)
  on conflict do nothing;

  update public.invites i set accepted_at = now(), accepted_by = _user_id where i.id = _inv.id;

  insert into public.invite_redemption_attempts (user_id, tenant_id, email, token_prefix, outcome, detail)
  values (_user_id, _inv.tenant_id, _email, left(btrim(_token), 6), 'accepted', 'ok');

  return true;
end;
$fn$;

revoke all on function public.redeem_invite(uuid, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 4.24 / 6 — handle_new_user: بروفايل فقط. مفيش استرداد.
-- ---------------------------------------------------------------------
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'auth', 'pg_temp'
as $fn$
begin
  insert into public.profiles (id, full_name)
  values (NEW.id, coalesce(nullif(NEW.raw_user_meta_data ->> 'full_name', ''), split_part(NEW.email, '@', 1)))
  on conflict (id) do nothing;
  return NEW;
end;
$fn$;

-- مفيش تريجر على تأكيد البريد: الاسترداد بالتوكن بس
drop trigger if exists on_auth_user_confirmed on auth.users;
drop function if exists public.claim_invite_on_confirm();

-- ---------------------------------------------------------------------
-- 4.24 / 7 — claim_invite(token): المستخدم بيدخل التوكن بنفسه
-- ---------------------------------------------------------------------
create or replace function public.claim_invite(_token text)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'auth', 'pg_temp'
as $fn$
declare
  _uid uuid := auth.uid();
  _ok  boolean;
begin
  if _uid is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501';
  end if;
  if not exists (select 1 from auth.users u where u.id = _uid and u.email_confirmed_at is not null) then
    raise exception 'EMAIL_NOT_CONFIRMED' using errcode = '42501';
  end if;
  _ok := public.redeem_invite(_uid, _token);
  return jsonb_build_object('claimed', _ok);
end;
$fn$;

revoke all on function public.claim_invite(text) from public, anon;
grant execute on function public.claim_invite(text) to authenticated;

-- ---------------------------------------------------------------------
-- 4.17 — تجاوزات المستخدم بأثر
-- ---------------------------------------------------------------------
alter table public.user_limit_overrides
  alter column created_by set default auth.uid();

drop trigger if exists audit_user_limit_overrides on public.user_limit_overrides;
create trigger audit_user_limit_overrides
  after insert or update or delete on public.user_limit_overrides
  for each row execute function public.track_changes();

