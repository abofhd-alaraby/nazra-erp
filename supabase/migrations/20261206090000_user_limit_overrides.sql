-- 2026-12-06  per-user financial ceilings (user_limit_overrides).
--
-- Model: a user's ceiling beats the role's ceiling, always, higher or lower.
--   NULL column  = inherit the role's value (same column in role_limits)
--   0            = block: nothing above zero is allowed for that limit
--   value        = the ceiling for that user
-- Precedence: user_limit_overrides -> role_limits -> no limit.
-- Nothing is ever written back as 999999999; an inherited value is stored as NULL.
--
-- Rollback: supabase/rollbacks/20261206090000_user_limit_overrides.rollback.sql
--
-- Contract
--   get_user_limits(_user_id uuid) returns jsonb
--     {"user_id":..,"invoice":{"override":num|null,"role":num|null,"effective":num|null,"blocked":bool},
--      "credit":{..},"discount":{..},"has_override":bool}
--     "role" is the role's raw value (null or 0 = no role limit). "effective" is the ceiling that
--     check_financial_limit applies; null means no ceiling.
--   save_user_limits(_user_id uuid, _limits jsonb) returns jsonb
--     _limits: {"invoice": num|null, "credit": num|null, "discount": num|null}
--              absent key = untouched, null = clear the override (inherit), number = the ceiling.
--     Admin only, same tenant. Writes one audit_trail row per change (INSERT/UPDATE/DELETE).
--     When all three columns end up NULL the row is deleted (audited as DELETE).
--     Errors: 42501 PERMISSION_DENIED / NO_TENANT, P0002 USER_NOT_IN_TENANT, 22023 invalid input.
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
  constraint user_limit_overrides_tenant_id_user_id_key unique (tenant_id, user_id),
  constraint user_limit_overrides_non_negative check (
    (max_invoice_amount is null or max_invoice_amount >= 0)
    and (max_credit_limit is null or max_credit_limit >= 0)
    and (max_discount_percentage is null
         or (max_discount_percentage >= 0 and max_discount_percentage <= 100))
  )
);

comment on table public.user_limit_overrides is
  'Per-user financial ceilings. NULL = inherit the role ceiling, 0 = block, number = the ceiling.';

alter table public.user_limit_overrides enable row level security;

drop policy if exists ulo_select_self_or_admin on public.user_limit_overrides;
create policy ulo_select_self_or_admin on public.user_limit_overrides
  for select using ((user_id = auth.uid()) or public.has_role(auth.uid(), 'admin'::public.app_role));

drop policy if exists ulo_write_admin on public.user_limit_overrides;
create policy ulo_write_admin on public.user_limit_overrides
  for all
  using (public.has_role(auth.uid(), 'admin'::public.app_role) and tenant_id = public.get_current_tenant())
  with check (public.has_role(auth.uid(), 'admin'::public.app_role) and tenant_id = public.get_current_tenant());

grant select, insert, update, delete on public.user_limit_overrides to authenticated;

create or replace function public.touch_user_limit_overrides() returns trigger
language plpgsql as $f$
begin
  new.updated_at := now();
  return new;
end $f$;

drop trigger if exists trg_touch_user_limit_overrides on public.user_limit_overrides;
create trigger trg_touch_user_limit_overrides before update on public.user_limit_overrides
  for each row execute function public.touch_user_limit_overrides();

-- one place that answers "what ceiling applies to this user, and what does the role say"
create or replace function public.get_user_limits(_user_id uuid)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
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
  v_eff_inv numeric;
  v_eff_cred numeric;
  v_eff_disc numeric;
begin
  if v_actor is not null and _user_id is distinct from v_actor
     and not public.has_role(v_actor, 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  v_tenant := public.get_current_tenant();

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

  select max_invoice_amount, max_credit_limit, max_discount_percentage
    into v_o_inv, v_o_cred, v_o_disc
  from public.user_limit_overrides
  where user_id = _user_id and (v_tenant is null or tenant_id = v_tenant)
  limit 1;
  v_has := found;

  v_eff_inv  := coalesce(v_o_inv,  v_role_inv);
  v_eff_cred := coalesce(v_o_cred, v_role_cred);
  v_eff_disc := coalesce(v_o_disc, v_role_disc);

  return jsonb_build_object(
    'user_id', _user_id,
    'has_override', v_has,
    'invoice', jsonb_build_object('override', v_o_inv,  'role', v_role_inv,
                                  'effective', v_eff_inv,  'blocked', coalesce(v_eff_inv,  -1) = 0),
    'credit',  jsonb_build_object('override', v_o_cred, 'role', v_role_cred,
                                  'effective', v_eff_cred, 'blocked', coalesce(v_eff_cred, -1) = 0),
    'discount',jsonb_build_object('override', v_o_disc, 'role', v_role_disc,
                                  'effective', v_eff_disc, 'blocked', coalesce(v_eff_disc, -1) = 0)
  );
end;
$function$;

revoke all on function public.get_user_limits(uuid) from public;
grant execute on function public.get_user_limits(uuid) to authenticated;

-- 3-arg: the user override is consulted before the role and before the no-custom-role shortcut
create or replace function public.check_financial_limit(_user_id uuid, _limit_type text, _value numeric)
returns boolean
language plpgsql
stable security definer
set search_path to 'public'
as $function$
declare
  _tenant uuid;
  _role_id uuid;
  _max_amount numeric;
  _norm text;
  _o_inv numeric;
  _o_cred numeric;
  _o_disc numeric;
  _has_override boolean := false;
begin
  if auth.uid() is not null and _user_id is distinct from auth.uid()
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
  if _norm is null then
    return true;
  end if;

  -- 1) the user's own ceiling wins, whether it is higher or lower than the role's
  select max_invoice_amount, max_credit_limit, max_discount_percentage
    into _o_inv, _o_cred, _o_disc
  from public.user_limit_overrides
  where user_id = _user_id and (_tenant is null or tenant_id = _tenant)
  limit 1;
  _has_override := found;

  if _has_override then
    _max_amount := case _norm
      when 'invoice'  then _o_inv
      when 'credit'   then _o_cred
      else _o_disc
    end;
    if _max_amount is not null then
      return _value <= _max_amount;   -- 0 means nothing above zero passes
    end if;
  end if;

  -- 2) otherwise the role's ceiling, exactly as before
  select custom_role_id into _role_id
  from public.user_roles
  where user_id = _user_id and (_tenant is null or tenant_id = _tenant)
  order by created_at desc
  limit 1;

  if _role_id is null then
    return true;
  end if;

  select
    case _norm
      when 'invoice'  then max_invoice_amount
      when 'credit'   then max_credit_limit
      when 'discount' then max_discount_percentage
    end
  into _max_amount
  from public.role_limits
  where role_id = _role_id and (_tenant is null or tenant_id = _tenant)
  limit 1;

  if _max_amount is null or _max_amount = 0 then
    return true;
  end if;

  return _value <= _max_amount;
end;
$function$;

-- 4-arg tenant variant: same override-first rule
create or replace function public.check_financial_limit(_user_id uuid, _tenant uuid, _limit_type text, _amount numeric)
returns boolean
language plpgsql
stable security definer
set search_path to 'public'
as $function$
declare
  _role_id uuid;
  _max_value numeric;
  _o_inv numeric;
  _o_cred numeric;
  _o_disc numeric;
  _has_override boolean := false;
begin
  if auth.uid() is not null and _user_id is distinct from auth.uid()
     and not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  if _user_id is null or _tenant is null then return false; end if;

  select max_invoice_amount, max_credit_limit, max_discount_percentage
    into _o_inv, _o_cred, _o_disc
  from public.user_limit_overrides
  where user_id = _user_id and tenant_id = _tenant
  limit 1;
  _has_override := found;

  if _has_override then
    _max_value := case _limit_type
      when 'invoice'  then _o_inv
      when 'credit'   then _o_cred
      when 'discount' then _o_disc
      else null
    end;
    if _max_value is not null then
      return _amount <= _max_value;
    end if;
  end if;

  select custom_role_id into _role_id
  from public.user_roles
  where user_id = _user_id and tenant_id = _tenant
  order by created_at desc limit 1;

  if _role_id is null then return true; end if;

  select
    case _limit_type
      when 'discount' then max_discount_percentage
      when 'credit'   then max_credit_limit
      when 'invoice'  then max_invoice_amount
      else null
    end
  into _max_value
  from public.role_limits
  where role_id = _role_id and tenant_id = _tenant
  limit 1;

  if _max_value is null or _max_value = 0 then return true; end if;
  return _amount <= _max_value;
end;
$function$;

-- one save RPC for the panel; writes and audits in the same transaction
create or replace function public.save_user_limits(_user_id uuid, _limits jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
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
begin
  if v_actor is null or not public.has_role(v_actor, 'admin'::public.app_role) then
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

  select * into v_old from public.user_limit_overrides
  where tenant_id = v_tenant and user_id = _user_id for update;
  v_existed := found;

  v_after_inv  := case when v_existed then v_old.max_invoice_amount end;
  v_after_cred := case when v_existed then v_old.max_credit_limit end;
  v_after_disc := case when v_existed then v_old.max_discount_percentage end;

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

  if v_after_inv is null and v_after_cred is null and v_after_disc is null then
    if v_existed then
      delete from public.user_limit_overrides where id = v_old.id;
      insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_limit_overrides', v_old.id, 'DELETE', to_jsonb(v_old), null, '{}');
    end if;
    return public.get_user_limits(_user_id);
  end if;

  if v_existed then
    update public.user_limit_overrides
       set max_invoice_amount = v_after_inv,
           max_credit_limit = v_after_cred,
           max_discount_percentage = v_after_disc
     where id = v_old.id
     returning * into v_new;
    if to_jsonb(v_new) - 'updated_at' is distinct from to_jsonb(v_old) - 'updated_at' then
      insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'UPDATE', to_jsonb(v_old), to_jsonb(v_new),
              (select array_agg(k) from jsonb_object_keys(to_jsonb(v_new)) k
                where k <> 'updated_at' and to_jsonb(v_new)->k is distinct from to_jsonb(v_old)->k));
    end if;
  else
    insert into public.user_limit_overrides
      (tenant_id, user_id, max_invoice_amount, max_credit_limit, max_discount_percentage, created_by)
    values (v_tenant, _user_id, v_after_inv, v_after_cred, v_after_disc, v_actor)
    returning * into v_new;
    insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
    values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'INSERT', null, to_jsonb(v_new), '{}');
  end if;

  return public.get_user_limits(_user_id);
end;
$function$;

revoke all on function public.save_user_limits(uuid, jsonb) from public;
grant execute on function public.save_user_limits(uuid, jsonb) to authenticated;
