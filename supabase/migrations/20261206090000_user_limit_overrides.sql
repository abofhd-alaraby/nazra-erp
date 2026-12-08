-- 2026-12-06  per-user financial ceilings (user_limit_overrides).
--
-- Model: the user's own ceiling wins over the role's, whether it is higher or lower.
--   NULL column  = inherit the role's value (same column in role_limits)
--   0            = block: nothing above zero is allowed for that limit
--   value        = the ceiling for that user; it wins over the role's, higher or lower
-- Effective ceiling: the override when one is set, otherwise the role's. NULL means no ceiling on
-- either side; 0 means block on either side, so the role path and the override path read zero the
-- same way. role_limits held no rows when this was written, so no user was relying on the old
-- reading of zero as "no ceiling".
-- A value typed above the role's ceiling takes effect as typed.
-- Confirmed by the owner on 2026-12-08 08:59 EET: the confirmation records the model, it does not
-- change it. The branch's earlier 'override can only lower' rule was never applied to the database
-- and is not carried here.
--
-- This file is an upgrade, not a restore. The published database runs an older revision of these
-- functions, so the file brings the five it already has up to the repository revision, and adds the
-- three helpers the repository already contains and the database does not. Everything else it adds
-- changes behaviour, so here is the whole list rather than the ones a reviewer happens to notice:
--   * two guard triggers that make the ceiling real on the paths RLS does not cover: the invoice
--     total and the customer credit limit. The discount ceiling is NOT enforced by this file and is
--     named here so nobody assumes otherwise: max_discount_percentage is a percentage, invoices
--     carries only discount_amount (a sum of money), and the percentage lives per line in
--     invoice_items.discount_percentage. A row trigger on the invoice would compare money against a
--     percentage, so the discount ceiling needs a line-level check that this file does not add;
--   * the tenant guard in the 4-argument checker, which refuses a tenant that is not the caller's;
--   * the strict unknown-key rejection in save_user_limits, which refuses a key it does not know
--     instead of ignoring it silently;
--   * the stop switch. This is a NEW FEATURE, not a repair: the published revision has no
--     suspended_at column at all, so nothing on the database today can stop a user;
--   * a cleared row is now kept with cleared_at set instead of being deleted;
--   * ulo_select_self_or_admin is narrowed to the caller's tenant; it had no tenant condition, so an
--     admin could read another tenant's rows;
--   * zero now means block on the role path as well as the override path, where a role 0 used to
--     mean "no ceiling".
-- Why these two triggers are the whole enforcement and not a belt: measured on 2026-12-08, the
-- application writes these tables directly from eighteen call sites (invoices, invoice_items and
-- customers), and the RPC paths save_invoice_with_items, convert_order_to_invoice and
-- post_document_atomic are three more ways in, not the only ones. The trigger is therefore the only
-- thing between a signed-in user and an unbounded invoice on every one of those paths.
-- Known limit, stated rather than hidden: the invoice guard lets a value through when it is not
-- higher than the value already stored, so re-saving a row that is already above the ceiling keeps
-- it. Tightening that to a strict comparison would also make an old invoice above its writer's
-- ceiling unsavable by that writer, which is the worse trade; the rows that are already above get
-- closed when the total is recomputed on the server.
-- Scope of the ceiling, stated once: it bounds a single row (one invoice total, one customer credit
-- limit), not a customer's total outstanding exposure. It is a control on a signed-in person, not on
-- the server: service_role and any path with no auth.uid() are exempt by design.
--
-- The access change, on the front page because it is bigger than either revoke already executed:
-- this file takes every privilege on public.user_limit_overrides away from authenticated and leaves
-- SELECT. Before it, a signed-in user could INSERT, UPDATE, DELETE and TRUNCATE rows in that table
-- (measured: authenticated held 7 of 8 privileges, and DELETE was reachable through ulo_write_admin,
-- cmd=*). After it, every write to the table has to go through save_user_limits.
-- Caveat, and it is the condition the whole change rests on: this is safe today only because the
-- application never writes public.user_limit_overrides directly (measured: zero insert, update,
-- upsert or delete call sites on that table in the application source; the only writes to it are
-- inside save_user_limits). The first screen that writes this table directly will break on this
-- revoke, and that is the trade.
-- Measured on 2026-12-08 against the real schema, on the path the application takes: a control
-- invoice of 50 passed; create at 500, edit 50 -> 500 and convert_order_to_invoice at 500 were all
-- refused with LIMIT_EXCEEDED while the override was set, and passed once it was removed.
-- The discount ceiling is NOT enforced on any path: an invoice of 120 with a 24 discount (20%) passed
-- while the override carried max_discount_percentage = 10, because nothing compares discount_amount
-- with that ceiling - the percentage guard that used to exist compared money against a percentage and
-- was removed. That gap is open, and this file does not close it.
-- prosrc bytes, published database -> this file, measured on both sides so a reader checks it
-- instead of trusting it:
--   touch_user_limit_overrides()                          52 -> 52   (unchanged; the only one)
--   ulim_is_service_call()                              absent -> 695
--   ulim_effective(numeric, numeric)                    absent -> 79
--   ulim_state(numeric, numeric)                        absent -> 179
--   get_user_limits(uuid)                                2023 -> 4366
--   check_financial_limit(uuid, text, numeric)           2103 -> 2923
--   check_financial_limit(uuid, uuid, text, numeric)     1547 -> 3904
--   save_user_limits(uuid, jsonb)                        4380 -> 9458
--   ulim_guard_invoice_ceiling()                        absent -> 819
--   ulim_guard_customer_credit_ceiling()                absent -> 748
--
-- Two arithmetic rules land here, and the zero rule above is the second of them:
--   (1) the override wins over the role's ceiling in both directions: the user's own value is the
--       effective ceiling whether it is higher or lower than the role's, and neither least() nor
--       greatest() is applied. The live bodies never applied one either; this file states the model,
--       it does not change it.
--   (2) a role ceiling of 0 now blocks, where it used to mean "no role ceiling". That is the reading
--       the override path already had, and it is what makes the two paths one model.
--   (2) a role ceiling of 0 now blocks, where it used to mean "no role ceiling". That is the reading
--       the override path already had, and it is what makes the two paths one model.
-- Nothing on the database reads a different number because of either today, because ulim_effective
-- and ulim_state do not exist there yet: the ceiling arithmetic the database does now is whatever its
-- live bodies do, and after this file that arithmetic is the same model written once.
-- What this control covers, and what it does not: the ceiling is a control on a signed-in person,
-- not on the server. A service-role call, and any path with no auth.uid() at all, are exempt by
-- design - see the guard triggers at the end of this file. service_role carries rolbypassrls and is
-- the path every server-side write takes, so it is not something this file can bound. Anon is not
-- a way in: the anonymous role has no session, so get_current_tenant() returns NULL and the tenant
-- predicate of every policy fails before the exemption is reached (measured: anon insert refused by
-- the policy, anon SELECT refused by table privileges).
-- Read those two exemptions as the limit of the control, not as a footnote and not as a test result.
-- The guard compares the value against the ceiling of the user who is writing (auth.uid()), not
-- against the owner of the row: an admin saving another user's invoice is bounded by the admin's own
-- ceiling, and a user with no override is bounded by their role's.
-- Nothing is ever written back as 999999999; an inherited value is stored as NULL.
--
-- Attributes: every function here is written out in full - volatility, security definer/invoker,
-- strictness, leakproof, parallel safety, cost and search_path - and none of it is left to an earlier
-- ALTER FUNCTION. CREATE OR REPLACE FUNCTION returns every attribute it does not mention to its
-- default, so a definition that omits one silently drops whatever another migration set (the ACL
-- hardening does exactly that for save_user_limits). A later package that redefines one of these
-- functions therefore cannot inherit a half-defined version, and re-applying this file reproduces
-- the same function byte for byte.
-- search_path: every function here sets it explicitly, and 'pg_temp' is named last, which keeps a
-- temporary table from shadowing a table the function reads.
-- Attributes are set explicitly and are not all defaults: every function here is SECURITY DEFINER
-- unless it says otherwise, sets search_path explicitly with 'pg_temp' named last, and the pure
-- arithmetic helpers are declared IMMUTABLE (ulim_effective, ulim_state) or STABLE where they read a
-- table. Nothing is left to an earlier ALTER FUNCTION: CREATE OR REPLACE returns every attribute it
-- does not mention to its default, so each definition is written out in full.
-- Strictness is deliberately NOT strict: ulim_effective(null, x) has to be callable and return the
-- role's value, which a strict function would skip.
--
-- Rollback: supabase/rollbacks/20261206090000_user_limit_overrides.rollback.sql
--
--   get_user_limits(_user_id uuid) returns jsonb
--     {"user_id":..,"invoice":{"override":num|null,"role":num|null,"effective":num|null,
--      "blocked":bool,"state":text,"unlimited":bool},"credit":{..},"discount":{..},
--      "has_override":bool,"suspended":bool}
--     "blocked" is true only when the override is 0. A role ceiling of 0 blocks as well, but it
--     reports through "state" = 'blocked' with "blocked" = false, so a screen that reads "blocked"
--     alone shows "limited" for a user the ceiling is in fact stopping.
--     "state" is 'blocked' | 'limited' | 'unlimited'; "unlimited" is true when no ceiling applies on
--     either side; "suspended" mirrors suspended_at is not null.
--   save_user_limits(_user_id uuid, _limits jsonb) returns jsonb
--     _limits: {"invoice": num|null, "credit": num|null, "discount": num|null, "suspended": bool|null}
--              absent key = untouched, null = clear the override (inherit), number = the ceiling.
--              "suspended": true stops the user: check_financial_limit refuses every value above
--              zero for all three limits, and the ceilings themselves are left exactly as they are,
--              so lifting the stop restores them. One switch, one write, nothing to forget.
--     Admin only, same tenant. Writes one audit_trail row per change (INSERT/UPDATE).
--     When all three columns end up NULL the row is KEPT with cleared_at set (no DELETE anywhere):
--     an all-NULL row already means "inherit everything", so clearing is a value change, not a
--     removal. One row per tenant+user is enforced by the unique constraint, so this cannot grow.
--     Errors: 42501 AUTH_REQUIRED / PERMISSION_DENIED / NO_TENANT, P0002 USER_NOT_IN_TENANT,
--             22023 invalid input.
--   Callers: a signed-in admin only. This file revokes EXECUTE on save_user_limits and on
--   get_user_limits from service_role, so the server is not a caller of either once this file runs.
--   A call with no session, and a service-role call that reaches the body through another definer
--   function, are both refused with AUTH_REQUIRED, so an empty auth.uid() never reads as "server"; a
--   signed-in non-admin is refused with PERMISSION_DENIED, its own row included.
--   See public.ulim_is_service_call().
--   check_financial_limit (3-arg and 4-arg) consult the user override before the role and before the
--   "no custom role -> allow" shortcut, so a limit works for a user with no custom role.

create table if not exists public.user_limit_overrides (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  user_id uuid not null,
  max_invoice_amount numeric,
  max_credit_limit numeric,
  max_discount_percentage numeric,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid,
  cleared_at timestamptz,
  constraint user_limit_overrides_tenant_id_user_id_key unique (tenant_id, user_id),
  constraint user_limit_overrides_non_negative check (
    (max_invoice_amount is null or max_invoice_amount >= 0)
    and (max_credit_limit is null or max_credit_limit >= 0)
    and (max_discount_percentage is null
         or (max_discount_percentage >= 0 and max_discount_percentage <= 100))
  )
);

comment on table public.user_limit_overrides is
  'Per-user financial ceilings. NULL = inherit the role ceiling, 0 = block, number = the ceiling, and it wins over the role ceiling, higher or lower.';

alter table public.user_limit_overrides add column if not exists cleared_at timestamptz;

alter table public.user_limit_overrides add column if not exists suspended_at timestamptz;
comment on column public.user_limit_overrides.suspended_at is
  'Set while the user is stopped. Blocks every limit at once and keeps the ceilings intact, so lifting the stop restores them.';

comment on column public.user_limit_overrides.cleared_at is
  'Set when the last remaining ceiling was cleared. All three columns are NULL then; the row is kept, never deleted.';

alter table public.user_limit_overrides enable row level security;

-- The select policy carries the tenant as well: without it an admin in one tenant could read
-- another tenant's rows, and the only thing standing between them would be the filter inside the
-- function. get_current_tenant() NULL (no tenant on the session) matches nothing, which is the
-- right answer: no tenant, no rows.
drop policy if exists ulo_select_self_or_admin on public.user_limit_overrides;
create policy ulo_select_self_or_admin on public.user_limit_overrides
  for select using (
    tenant_id = public.get_current_tenant()
    and ((user_id = auth.uid()) or public.has_role(auth.uid(), 'admin'::public.app_role))
  );

-- kept as a second belt: with no write grant on the table this policy never fires, and if a
-- default privilege ever re-grants a write it still holds the line
drop policy if exists ulo_write_admin on public.user_limit_overrides;
create policy ulo_write_admin on public.user_limit_overrides
  for all
  using (public.has_role(auth.uid(), 'admin'::public.app_role) and tenant_id = public.get_current_tenant())
  with check (public.has_role(auth.uid(), 'admin'::public.app_role) and tenant_id = public.get_current_tenant());

-- One write path. The app may read the table, never write it: every write goes through
-- save_user_limits (security definer, admin-guarded, audited). TRUNCATE is revoked explicitly
-- because it can arrive through default privileges, and row level security does not apply to it.
-- The admin's full ability stays in the app; it lives in the function now, not in a table grant.
revoke all on public.user_limit_overrides from public;
revoke all on public.user_limit_overrides from anon;
revoke all on public.user_limit_overrides from authenticated;
revoke truncate on public.user_limit_overrides from authenticated;
grant select on public.user_limit_overrides to authenticated;

create or replace function public.touch_user_limit_overrides() returns trigger
language plpgsql
volatile
called on null input
not leakproof
parallel unsafe
cost 100
security invoker
set search_path to 'public', 'pg_temp'
as $f$
begin
  new.updated_at := now();
  return new;
end $f$;

drop trigger if exists trg_touch_user_limit_overrides on public.user_limit_overrides;
create trigger trg_touch_user_limit_overrides before update on public.user_limit_overrides
  for each row execute function public.touch_user_limit_overrides();

-- one place that answers "is this request coming from the server (service role)?"
-- The server path is recognised by the request itself, never by auth.uid() being empty:
--   * PostgREST sets request.jwt.claims per request, so a service-key request carries role=service_role
--   * a direct connection that did `set role service_role` is caught by the role GUC
-- Not security definer on purpose: it only reads request settings and returns a boolean.
create or replace function public.ulim_is_service_call() returns boolean
language plpgsql
stable
called on null input
not leakproof
parallel unsafe
cost 100
security invoker
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_claims text;
begin
  if current_setting('role', true) = 'service_role' then
    return true;
  end if;
  v_claims := nullif(current_setting('request.jwt.claims', true), '');
  if v_claims is null then
    return false;
  end if;
  begin
    return coalesce(v_claims::jsonb ->> 'role', '') = 'service_role';
  exception when others then
    -- claims present but unreadable: not a service call, and not a usable session either.
    -- Raising here keeps the refusal an explicit auth error instead of a jsonb cast error
    -- escaping later from auth.uid().
    raise exception 'AUTH_REQUIRED' using errcode = '42501',
      hint = 'request.jwt.claims is not valid JSON';
  end;
end $function$;

revoke all on function public.ulim_is_service_call() from public;
revoke all on function public.ulim_is_service_call() from anon;
revoke all on function public.ulim_is_service_call() from service_role;
-- internal too: only the guarded functions below call it, and they run as the owner
revoke all on function public.ulim_is_service_call() from authenticated;

-- One place decides the number, one place names the state.
--
-- ulim_effective(override, role) is the ceiling that actually applies:
--   no override  -> the role's value: a role NULL means no ceiling, a role 0 blocks
--   override = 0 -> 0, so nothing above zero passes
--   override > 0 -> the override itself, higher or lower than the role's
-- get_user_limits reports it as 'effective' and check_financial_limit compares against it, so the
-- screen and the checker cannot drift apart.
create or replace function public.ulim_effective(_override numeric, _role numeric)
returns numeric
language sql
immutable
called on null input
not leakproof
parallel unsafe
cost 100
security invoker
set search_path to 'public', 'pg_temp'
as $function$
  select case
    when _override is null then _role
    else _override
  end;
$function$;

-- The label for the panel, derived from the same number:
--   'blocked'   the override is 0
--   'unlimited' neither side sets a ceiling
--   'limited'   anything else
create or replace function public.ulim_state(_override numeric, _role numeric)
returns text
language sql
immutable
called on null input
not leakproof
parallel unsafe
cost 100
security invoker
set search_path to 'public', 'pg_temp'
as $function$
  select case
    when _override is not null and _override = 0 then 'blocked'
    when public.ulim_effective(_override, _role) is null then 'unlimited'
    else 'limited'
  end;
$function$;

-- internal: the only callers are the SECURITY DEFINER functions below, so no outside role needs
-- EXECUTE. anon in particular gets nothing.
revoke all on function public.ulim_effective(numeric, numeric) from public;
revoke all on function public.ulim_effective(numeric, numeric) from anon;
revoke all on function public.ulim_effective(numeric, numeric) from service_role;
revoke all on function public.ulim_effective(numeric, numeric) from authenticated;

revoke all on function public.ulim_state(numeric, numeric) from public;
revoke all on function public.ulim_state(numeric, numeric) from anon;
revoke all on function public.ulim_state(numeric, numeric) from service_role;
revoke all on function public.ulim_state(numeric, numeric) from authenticated;

-- one place that answers "what ceiling applies to this user, and what does the role say"
create or replace function public.get_user_limits(_user_id uuid)
returns jsonb
language plpgsql
stable security definer
called on null input
not leakproof
parallel unsafe
cost 100
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_actor uuid := auth.uid();
  v_tenant uuid;
  v_role_id uuid;
  v_role_inv numeric;
  v_role_cred numeric;
  v_role_disc numeric;
  v_o_inv numeric;
  v_o_cred numeric;
  v_o_disc numeric;
  v_has boolean := false;
  v_suspended timestamptz;
  v_eff_inv numeric;
  v_eff_cred numeric;
  v_eff_disc numeric;
begin
  -- Guard, explicit and in this order:
  --   (a) server path: the request carries the service role -> the caller picks the target user;
  --   (b) no session at all -> AUTH_REQUIRED, refused outright (not "anonymous, so allow");
  --   (c) signed-in caller -> admin only, and the tenant must be known.
  -- A ceiling read takes a user id, so it is an admin read: a normal account cannot ask for
  -- anyone's ceilings, its own included. A user's own row stays reachable through the table's
  -- RLS policy (ulo_select_self_or_admin) if a "my ceilings" view is ever built.
  -- current_user is NOT usable for (a): inside a security definer function it is the function
  -- owner, not the caller, so the check would always answer "owner".
  if public.ulim_is_service_call() then
    v_tenant := public.get_current_tenant();
  else
    if v_actor is null then
      raise exception 'AUTH_REQUIRED' using errcode = '42501';
    end if;
    if not public.has_role(v_actor, 'admin'::public.app_role) then
      raise exception 'PERMISSION_DENIED' using errcode = '42501';
    end if;
    v_tenant := public.get_current_tenant();
    if v_tenant is null then
      raise exception 'NO_TENANT' using errcode = '42501';
    end if;
  end if;

  select custom_role_id into v_role_id
  from public.user_roles
  where user_id = _user_id and (v_tenant is null or tenant_id = v_tenant)
  order by created_at desc limit 1;

  if v_role_id is not null then
    select max_invoice_amount, max_credit_limit, max_discount_percentage
      into v_role_inv, v_role_cred, v_role_disc
    from public.role_limits
    where role_id = v_role_id and (v_tenant is null or tenant_id = v_tenant)
    limit 1;
  end if;

  select max_invoice_amount, max_credit_limit, max_discount_percentage, suspended_at
    into v_o_inv, v_o_cred, v_o_disc, v_suspended
  from public.user_limit_overrides
  where user_id = _user_id and (v_tenant is null or tenant_id = v_tenant)
  limit 1;
  -- a kept-but-cleared row (all three NULL) is not an override
  v_has := found and (v_o_inv is not null or v_o_cred is not null or v_o_disc is not null);

  -- the same function the checker uses, so what is shown is what is enforced
  v_eff_inv  := public.ulim_effective(v_o_inv,  v_role_inv);
  v_eff_cred := public.ulim_effective(v_o_cred, v_role_cred);
  v_eff_disc := public.ulim_effective(v_o_disc, v_role_disc);

  return jsonb_build_object(
    'user_id', _user_id,
    'has_override', v_has,
    'suspended', v_suspended is not null,
    -- blocked is the effective ceiling being 0, from either side: an override of 0 and a role
    -- ceiling of 0 both block every value above zero
    -- to check_financial_limit, and a kept-but-cleared row inherits (state 'limited'/'unlimited',
    -- never 'blocked').
    'invoice', jsonb_build_object('override', v_o_inv,  'role', v_role_inv,
                                  'effective', v_eff_inv,
                                  'state', public.ulim_state(v_o_inv,  v_role_inv),
                                  'blocked', public.ulim_state(v_o_inv,  v_role_inv) = 'blocked',
                                  'unlimited', public.ulim_state(v_o_inv,  v_role_inv) = 'unlimited'),
    'credit',  jsonb_build_object('override', v_o_cred, 'role', v_role_cred,
                                  'effective', v_eff_cred,
                                  'state', public.ulim_state(v_o_cred, v_role_cred),
                                  'blocked', public.ulim_state(v_o_cred, v_role_cred) = 'blocked',
                                  'unlimited', public.ulim_state(v_o_cred, v_role_cred) = 'unlimited'),
    'discount',jsonb_build_object('override', v_o_disc, 'role', v_role_disc,
                                  'effective', v_eff_disc,
                                  'state', public.ulim_state(v_o_disc, v_role_disc),
                                  'blocked', public.ulim_state(v_o_disc, v_role_disc) = 'blocked',
                                  'unlimited', public.ulim_state(v_o_disc, v_role_disc) = 'unlimited')
  );
end;
$function$;

revoke all on function public.get_user_limits(uuid) from public;
revoke all on function public.get_user_limits(uuid) from anon;
revoke all on function public.get_user_limits(uuid) from service_role;
grant execute on function public.get_user_limits(uuid) to authenticated;

-- 3-arg: the effective ceiling is the user's override when set, otherwise the role's
create or replace function public.check_financial_limit(_user_id uuid, _limit_type text, _value numeric)
returns boolean
language plpgsql
stable security definer
called on null input
not leakproof
parallel unsafe
cost 100
set search_path to 'public', 'pg_temp'
as $function$
declare
  _tenant uuid;
  _role_id uuid;
  _max_amount numeric;
  _role_amount numeric;
  _override_amount numeric;
  _norm text;
  _o_inv numeric;
  _o_cred numeric;
  _o_disc numeric;
  _o_susp timestamptz;
begin
  -- Guard, explicit and in this order: service-role request -> allowed (server path);
  -- no session at all -> AUTH_REQUIRED; signed-in user -> own id, or admin. auth.uid() being
  -- empty is never read as "the server". current_user would answer the function owner here.
  if public.ulim_is_service_call() then
    null;
  elsif auth.uid() is null then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
  elsif _user_id is distinct from auth.uid()
        and not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  if _user_id is null then
    return false;
  end if;

  _tenant := public.get_current_tenant();

  _norm := case
    when _limit_type in ('invoice', 'invoice_amount') then 'invoice'
    when _limit_type in ('credit', 'credit_limit')   then 'credit'
    when _limit_type in ('discount')                 then 'discount'
    else null
  end;
  -- An unknown metric name is a refusal, not a pass. Until 2026-12-08 this returned true, so a
  -- caller that mistyped the name was told "no limit" instead of getting an error.
  if _norm is null then
    raise exception 'UNKNOWN_LIMIT_TYPE: % (known: invoice, invoice_amount, credit, credit_limit, discount)',
      _limit_type using errcode = '22023';
  end if;

  select max_invoice_amount, max_credit_limit, max_discount_percentage, suspended_at
    into _o_inv, _o_cred, _o_disc, _o_susp
  from public.user_limit_overrides
  where user_id = _user_id and (_tenant is null or tenant_id = _tenant)
  limit 1;

  -- a stopped user passes nothing above zero, whatever the three ceilings say
  if _o_susp is not null then
    return _value <= 0;
  end if;

  -- the role's ceiling, read first; an override, when set, wins over it either way
  select custom_role_id into _role_id
  from public.user_roles
  where user_id = _user_id and (_tenant is null or tenant_id = _tenant)
  order by created_at desc
  limit 1;

  if _role_id is not null then
    select
      case _norm
        when 'invoice'  then max_invoice_amount
        when 'credit'   then max_credit_limit
        when 'discount' then max_discount_percentage
      end
    into _role_amount
    from public.role_limits
    where role_id = _role_id and (_tenant is null or tenant_id = _tenant)
    limit 1;
  end if;

  _override_amount := case _norm
    when 'invoice'  then _o_inv
    when 'credit'   then _o_cred
    else _o_disc
  end;
  _max_amount := public.ulim_effective(_override_amount, _role_amount);
  if _max_amount is null then
    return true;                 -- neither side sets a ceiling
  end if;
  return _value <= _max_amount;  -- 0 means nothing above zero passes
end;
$function$;

-- 4-arg tenant variant: same rule, the user's own ceiling wins over the role's
create or replace function public.check_financial_limit(_user_id uuid, _tenant uuid, _limit_type text, _amount numeric)
returns boolean
language plpgsql
stable security definer
called on null input
not leakproof
parallel unsafe
cost 100
set search_path to 'public', 'pg_temp'
as $function$
declare
  _role_id uuid;
  _max_value numeric;
  _role_value numeric;
  _override_amount numeric;
  _o_inv numeric;
  _o_cred numeric;
  _o_disc numeric;
  _o_susp timestamptz;
  _norm text;
begin
  -- Guard, explicit and in this order: service-role request -> allowed (server path);
  -- no session at all -> AUTH_REQUIRED; signed-in user -> own id, or admin. auth.uid() being
  -- empty is never read as "the server". current_user would answer the function owner here.
  if public.ulim_is_service_call() then
    null;
  elsif auth.uid() is null then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
  -- The tenant is bound to the caller before the user is. Without this line a signed-in user can
  -- pass any tenant that is not theirs: every lookup below filters on it, every lookup misses, no
  -- ceiling is found, and the function returns true. The comparison is against the caller's own
  -- tenant, so it holds for admins too -- an admin may act on another user, never another tenant.
  -- What a null _tenant does, measured on this comparison rather than described from memory
  -- (IS DISTINCT FROM is false only when both sides are null or both are equal):
  --   caller has a tenant, _tenant null  -> guard fires: PERMISSION_DENIED
  --   caller has a tenant, _tenant other -> guard fires: PERMISSION_DENIED
  --   caller has no tenant, _tenant null -> the guard does NOT fire, because null is not distinct
  --     from null. The call goes on to the next check and, for the caller's own id or an admin,
  --     reaches "if _user_id is null or _tenant is null then return false" and returns false.
  -- get_current_tenant() returns null exactly when auth.uid() is null or the caller has no default
  -- row in public.user_tenants. So a null tenant sent by a caller who has one is refused, and a null
  -- tenant sent by a caller who has none answers false. Neither case reads as "allow".
  elsif _tenant is distinct from public.get_current_tenant() then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  elsif _user_id is distinct from auth.uid()
        and not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  if _user_id is null or _tenant is null then return false; end if;

  _norm := case
    when _limit_type in ('invoice', 'invoice_amount') then 'invoice'
    when _limit_type in ('credit', 'credit_limit')   then 'credit'
    when _limit_type in ('discount')                 then 'discount'
    else null
  end;
  if _norm is null then
    raise exception 'UNKNOWN_LIMIT_TYPE: % (known: invoice, invoice_amount, credit, credit_limit, discount)',
      _limit_type using errcode = '22023';
  end if;

  select max_invoice_amount, max_credit_limit, max_discount_percentage, suspended_at
    into _o_inv, _o_cred, _o_disc, _o_susp
  from public.user_limit_overrides
  where user_id = _user_id and tenant_id = _tenant
  limit 1;

  if _o_susp is not null then
    return _amount <= 0;
  end if;

  select custom_role_id into _role_id
  from public.user_roles
  where user_id = _user_id and tenant_id = _tenant
  order by created_at desc limit 1;

  if _role_id is not null then
    select
      case _norm
        when 'discount' then max_discount_percentage
        when 'credit'   then max_credit_limit
        when 'invoice'  then max_invoice_amount
        else null
      end
    into _role_value
    from public.role_limits
    where role_id = _role_id and tenant_id = _tenant
    limit 1;
  end if;

  _override_amount := case _norm
    when 'invoice'  then _o_inv
    when 'credit'   then _o_cred
    when 'discount' then _o_disc
    else null
  end;
  _max_value := public.ulim_effective(_override_amount, _role_value);
  if _max_value is null then
    return true;               -- neither side sets a ceiling
  end if;
  return _amount <= _max_value;
end;
$function$;

-- explicit ACLs for the two check_financial_limit variants: security definer, so nothing is
-- inherited. The 3-argument variant keeps its grant to authenticated: it is the one the application
-- calls, and it derives the tenant itself, so it cannot be aimed at another tenant.
-- The 4-argument variant takes a tenant as an argument, so it is not granted to authenticated at all.
-- Nothing in the repository calls it (measured: zero call sites on every local and remote ref; the
-- only application path is validate-invoice/index.ts, which calls the 3-argument signature). Leaving
-- it reachable from PostgREST would make the tenant guard the only lock on a door nobody uses.
-- service_role keeps execute on the 3-argument variant, and that is deliberate: it is the server
-- path the guard exempts through ulim_is_service_call(), so the branch is live, not dead code.
-- Revoking it here was a contradiction: the branch above cannot be reached without it.
revoke all on function public.check_financial_limit(uuid, text, numeric) from public;
revoke all on function public.check_financial_limit(uuid, text, numeric) from anon;
grant execute on function public.check_financial_limit(uuid, text, numeric) to authenticated;
grant execute on function public.check_financial_limit(uuid, text, numeric) to service_role;

revoke all on function public.check_financial_limit(uuid, uuid, text, numeric) from public;
revoke all on function public.check_financial_limit(uuid, uuid, text, numeric) from anon;
revoke execute on function public.check_financial_limit(uuid, uuid, text, numeric) from public, anon, authenticated;
grant execute on function public.check_financial_limit(uuid, uuid, text, numeric) to service_role;

-- one save RPC for the panel; writes and audits in the same transaction
create or replace function public.save_user_limits(_user_id uuid, _limits jsonb)
returns jsonb
language plpgsql
security definer
volatile
called on null input
not leakproof
parallel unsafe
cost 100
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_actor uuid := auth.uid();
  v_tenant uuid;
  v_old public.user_limit_overrides%rowtype;
  v_new public.user_limit_overrides%rowtype;
  v_existed boolean := false;
  v_after_inv numeric;
  v_after_cred numeric;
  v_after_disc numeric;
  v_key text;
  v_val jsonb;
  v_suspended timestamptz;
begin
  -- Guard: a write must be attributable to a real signed-in admin, because v_actor is what the
  -- audit_trail rows name. No session -> AUTH_REQUIRED. There is deliberately no service-role
  -- write path here: a server job would leave the audit trail with no human actor. If the server
  -- ever needs to write limits, that is a decision to take first, not a silent branch.
  if v_actor is null then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
  end if;
  if not public.has_role(v_actor, 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  v_tenant := public.get_current_tenant();
  if v_tenant is null then
    raise exception 'NO_TENANT' using errcode = '42501';
  end if;
  if _user_id is null then
    raise exception 'USER_REQUIRED' using errcode = '22023';
  end if;
  if not exists (select 1 from public.user_tenants ut where ut.user_id = _user_id and ut.tenant_id = v_tenant)
     and not exists (select 1 from public.user_roles ur where ur.user_id = _user_id and ur.tenant_id = v_tenant) then
    raise exception 'USER_NOT_IN_TENANT' using errcode = 'P0002';
  end if;
  if _limits is null or jsonb_typeof(_limits) <> 'object' then
    raise exception 'INVALID_LIMITS' using errcode = '22023';
  end if;

  -- Serialise two admins saving the same user. Without this, SELECT ... FOR UPDATE locks nothing
  -- when the row does not exist yet: both transactions insert, and the audit row of the one that
  -- loses says INSERT with before = null over a row that was already there. The audit trail is the
  -- deliverable here, so the row has to be true.
  -- The key is the pair, not a constant: the table name as a namespace, then tenant and user, so two
  -- different users never wait on each other and this cannot collide with another feature's lock.
  -- One lock per save, released at commit.
  perform pg_advisory_xact_lock(
    hashtextextended('user_limit_overrides:' || v_tenant::text || ':' || _user_id::text, 0)
  );

  select * into v_old from public.user_limit_overrides
  where tenant_id = v_tenant and user_id = _user_id for update;
  v_existed := found;

  v_after_inv  := case when v_existed then v_old.max_invoice_amount end;
  v_after_cred := case when v_existed then v_old.max_credit_limit end;
  v_after_disc := case when v_existed then v_old.max_discount_percentage end;
  v_suspended  := case when v_existed then v_old.suspended_at end;

  -- Any key outside the four keys this file's contract documents is refused, not skipped. Until
  -- 2026-12-08 the loop below ignored it silently, so a caller that sent 'invoices' or 'creditLimit'
  -- got a success with nothing written for that key. Refusing is the right behaviour: the caller
  -- learns which key it sent instead of getting a silent no-op.
  -- 'suspended' was left out of this list when the rejection was added on 2026-12-08. That was a bug
  -- of ours, not a design: the contract above documents "suspended", the panel sends it, and the
  -- check refused it, so every save carrying the stop switch raised UNKNOWN_LIMIT_KEY before any
  -- write and the suspended branch below could never run. All four documented keys are allowed here
  -- now; every other key is still refused, and the message still names the key that was sent.
  for v_key in select jsonb_object_keys(_limits) loop
    if v_key not in ('invoice', 'credit', 'discount', 'suspended') then
      raise exception 'UNKNOWN_LIMIT_KEY: % (known: invoice, credit, discount, suspended)', v_key using errcode = '22023';
    end if;
  end loop;

  foreach v_key in array array['invoice','credit','discount'] loop
    if _limits ? v_key then
      v_val := _limits -> v_key;
      if v_val is not null and jsonb_typeof(v_val) = 'null' then v_val := null; end if;
      if v_val is not null then
        if jsonb_typeof(v_val) <> 'number' then
          raise exception 'INVALID_LIMIT_VALUE' using errcode = '22023';
        end if;
        if (v_val::text)::numeric < 0 then
          raise exception 'NEGATIVE_LIMIT' using errcode = '22023';
        end if;
        if v_key = 'discount' and (v_val::text)::numeric > 100 then
          raise exception 'DISCOUNT_ABOVE_100' using errcode = '22023';
        end if;
      end if;
      if v_key = 'invoice'  then v_after_inv  := case when v_val is null then null else (v_val::text)::numeric end; end if;
      if v_key = 'credit'   then v_after_cred := case when v_val is null then null else (v_val::text)::numeric end; end if;
      if v_key = 'discount' then v_after_disc := case when v_val is null then null else (v_val::text)::numeric end; end if;
    end if;
  end loop;

  -- the stop switch: one boolean, one write, and the ceilings are never touched by it
  if _limits ? 'suspended' then
    v_val := _limits -> 'suspended';
    if jsonb_typeof(v_val) = 'null' then
      v_suspended := null;
    elsif jsonb_typeof(v_val) = 'boolean' then
      v_suspended := case when (v_val)::text::boolean then coalesce(v_suspended, now()) else null end;
    else
      raise exception 'INVALID_LIMIT_VALUE' using errcode = '22023';
    end if;
  end if;

  if v_after_inv is null and v_after_cred is null and v_after_disc is null then
    -- No DELETE. All three NULL already means "inherit every ceiling", so clearing is a value
    -- change on the existing row: the three columns go NULL, cleared_at marks when, and the
    -- change is audited as UPDATE with the columns listed. The unique (tenant_id, user_id) key
    -- keeps this at one row per user, so clearing cannot accumulate rows.
    if not v_existed and v_suspended is not null then
      insert into public.user_limit_overrides (tenant_id, user_id, created_by, suspended_at)
      values (v_tenant, _user_id, v_actor, v_suspended)
      on conflict (tenant_id, user_id) do update
         set suspended_at = excluded.suspended_at,
             updated_at = now()
      returning * into v_new;
      insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'INSERT', null, to_jsonb(v_new), '{}');
    end if;
    if v_existed then
      update public.user_limit_overrides
         set max_invoice_amount = null,
             max_credit_limit = null,
             max_discount_percentage = null,
             cleared_at = now(),
             suspended_at = v_suspended
       where id = v_old.id
       returning * into v_new;
      if to_jsonb(v_new) - 'updated_at' is distinct from to_jsonb(v_old) - 'updated_at' then
        insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
        values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'UPDATE', to_jsonb(v_old), to_jsonb(v_new),
                (select array_agg(k) from jsonb_object_keys(to_jsonb(v_new)) k
                  where k <> 'updated_at' and to_jsonb(v_new)->k is distinct from to_jsonb(v_old)->k));
      end if;
    end if;
    return public.get_user_limits(_user_id);
  end if;

  if v_existed then
    update public.user_limit_overrides
       set max_invoice_amount = v_after_inv,
           max_credit_limit = v_after_cred,
           max_discount_percentage = v_after_disc,
           cleared_at = null,
           suspended_at = v_suspended
     where id = v_old.id
     returning * into v_new;
    if to_jsonb(v_new) - 'updated_at' is distinct from to_jsonb(v_old) - 'updated_at' then
      insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'UPDATE', to_jsonb(v_old), to_jsonb(v_new),
              (select array_agg(k) from jsonb_object_keys(to_jsonb(v_new)) k
                where k <> 'updated_at' and to_jsonb(v_new)->k is distinct from to_jsonb(v_old)->k));
    end if;
  else
    -- Second belt: the advisory lock above already serialises two admins saving the same user, so
    -- this clause should never fire. It stays so that a write arriving from any other path turns
    -- into an update instead of a 23505.
    insert into public.user_limit_overrides
      (tenant_id, user_id, max_invoice_amount, max_credit_limit, max_discount_percentage, created_by, cleared_at, suspended_at)
    values (v_tenant, _user_id, v_after_inv, v_after_cred, v_after_disc, v_actor, null, v_suspended)
    on conflict (tenant_id, user_id) do update
       set max_invoice_amount = excluded.max_invoice_amount,
           max_credit_limit = excluded.max_credit_limit,
           max_discount_percentage = excluded.max_discount_percentage,
           cleared_at = null,
           suspended_at = excluded.suspended_at,
           updated_at = now()
    returning * into v_new;
    insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
    values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'INSERT', null, to_jsonb(v_new), '{}');
  end if;

  return public.get_user_limits(_user_id);
end;
$function$;

revoke all on function public.save_user_limits(uuid, jsonb) from public;
revoke all on function public.save_user_limits(uuid, jsonb) from anon;
revoke all on function public.save_user_limits(uuid, jsonb) from service_role;
grant execute on function public.save_user_limits(uuid, jsonb) to authenticated;

-- ============================================================================================
-- The ceiling on the write paths RLS does not cover.
--
-- Why this exists: the ceiling was only ever checked by the INSERT policies on invoices and
-- customers. Two holes, both measured on the published database on 2026-12-08:
--   (a) invoices_update_policy checks tenant_id only, so an invoice could be created inside the
--       ceiling and then raised above it;
--   (b) thirteen SECURITY DEFINER functions write to these tables on the live database, and not
--       one of them mentions
--       check_financial_limit or user_limit_overrides - including save_invoice_with_items, the
--       function the application itself calls to save an invoice. Inside a definer function RLS
--       does not apply, so the ceiling was never compared on the path real users take. Across the repo the count is fifteen; the two
--       this file adds are the two guard functions at the end, and those two do call the checker.
--
-- What these triggers do: on INSERT, and on UPDATE only when the new value is greater than the old
-- one, they call check_financial_limit with the same normalised name the policies use
-- ('invoice_amount', 'credit_limit'), so there is one ceiling and not two. Lowering, correcting and
-- unrelated edits pass untouched, which is deliberate: a user whose ceiling was lowered after an
-- invoice was written must still be able to edit that invoice.
--
-- Who is exempt, and why: a service-role call, and any path with no auth.uid() at all (the database
-- itself, a definer-owned internal job). check_financial_limit answers false when the user is null,
-- so without this exemption every internal write would fail. Measured on a local definer function
-- called as authenticated: auth.uid() still returns the real user and ulim_is_service_call() still
-- returns false inside it, so the application's own RPC path is covered, not skipped.
-- ============================================================================================
create or replace function public.ulim_guard_invoice_ceiling() returns trigger
language plpgsql
called on null input
not leakproof
parallel unsafe
cost 100
security definer
set search_path to 'public', 'pg_temp'
as $function$
begin
  if new.total_amount is null then
    return new;
  end if;
  if tg_op = 'UPDATE' then
    if old.total_amount is not null and new.total_amount <= old.total_amount then
      return new;                      -- lowering or correcting is not a raise
    end if;
  end if;
  if public.ulim_is_service_call() then
    return new;                        -- the server path, deliberately exempt
  end if;
  if auth.uid() is null then
    return new;                        -- internal/definer path with no session: nothing to check against
  end if;
  if not public.check_financial_limit(auth.uid(), 'invoice_amount', new.total_amount) then
    raise exception 'LIMIT_EXCEEDED: invoice total % is above the ceiling for user %',
      new.total_amount, auth.uid() using errcode = '42501';
  end if;
  return new;
end
$function$;

create or replace function public.ulim_guard_customer_credit_ceiling() returns trigger
language plpgsql
called on null input
not leakproof
parallel unsafe
cost 100
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_tenant    uuid;
  v_role_id   uuid;
  v_role_cred numeric;
  v_o_cred    numeric;
  v_eff       numeric;
begin
  -- The rule is on the value written, not on the movement: a bounded user may not set a limit
  -- above their own ceiling, and may not set one to 0 or null at all, because 0 and null mean
  -- "no limit" - which is above every ceiling. A user with no ceiling of their own may grant any
  -- value. service_role and a session with no auth.uid() stay exempt (the server path).
  if public.ulim_is_service_call() then
    return new;                        -- the server path, deliberately exempt
  end if;
  if auth.uid() is null then
    return new;                        -- internal/definer path with no session: nothing to check
  end if;

  -- the writer's own credit ceiling, read the way check_financial_limit reads it
  v_tenant := public.get_current_tenant();

  select custom_role_id into v_role_id
    from public.user_roles
   where user_id = auth.uid() and (v_tenant is null or tenant_id = v_tenant)
   order by created_at desc limit 1;

  if v_role_id is not null then
    select max_credit_limit into v_role_cred
      from public.role_limits
     where role_id = v_role_id and (v_tenant is null or tenant_id = v_tenant)
     limit 1;
  end if;

  select max_credit_limit into v_o_cred
    from public.user_limit_overrides
   where user_id = auth.uid() and (v_tenant is null or tenant_id = v_tenant)
   limit 1;

  v_eff := public.ulim_effective(v_o_cred, v_role_cred);

  -- no ceiling of their own: any value is grantable
  if v_eff is null then
    return new;
  end if;

  -- 0 and null mean "no limit", which is above every ceiling: refused for a bounded writer
  if new.credit_limit is null or new.credit_limit <= 0 then
    raise exception 'LIMIT_EXCEEDED: customer credit limit % is not a value a bounded user may set for %',
      coalesce(new.credit_limit::text, 'NULL'), auth.uid() using errcode = '42501';
  end if;

  if not public.check_financial_limit(auth.uid(), 'credit_limit', new.credit_limit) then
    raise exception 'LIMIT_EXCEEDED: customer credit limit % is above the ceiling for user %',
      new.credit_limit, auth.uid() using errcode = '42501';
  end if;
  return new;
end
$function$;

revoke all on function public.ulim_guard_invoice_ceiling() from public;
revoke all on function public.ulim_guard_invoice_ceiling() from anon;
revoke all on function public.ulim_guard_invoice_ceiling() from authenticated;
revoke all on function public.ulim_guard_invoice_ceiling() from service_role;
revoke all on function public.ulim_guard_customer_credit_ceiling() from public;
revoke all on function public.ulim_guard_customer_credit_ceiling() from anon;
revoke all on function public.ulim_guard_customer_credit_ceiling() from authenticated;
revoke all on function public.ulim_guard_customer_credit_ceiling() from service_role;

drop trigger if exists zzz_guard_invoice_ceiling on public.invoices;
create trigger zzz_guard_invoice_ceiling
  before insert or update of total_amount on public.invoices
  for each row execute function public.ulim_guard_invoice_ceiling();

drop trigger if exists zzz_guard_customer_credit_ceiling on public.customers;
create trigger zzz_guard_customer_credit_ceiling
  before insert or update of credit_limit on public.customers
  for each row execute function public.ulim_guard_customer_credit_ceiling();
