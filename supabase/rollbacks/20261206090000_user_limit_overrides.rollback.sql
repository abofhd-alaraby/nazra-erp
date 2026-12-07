-- rollback for 20261206090000_user_limit_overrides.sql
-- restores both check_financial_limit bodies to the versions live before the migration
-- (3-arg: no override lookup; 4-arg: same, with the tenant argument), then drops the table.

create or replace function public.check_financial_limit(_user_id uuid, _limit_type text, _value numeric)
returns boolean language plpgsql stable security definer set search_path to 'public' as $function$
declare
  _tenant uuid;
  _role_id uuid;
  _max_amount numeric;
  _norm text;
begin
  if auth.uid() is not null and _user_id is distinct from auth.uid()
     and not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  if _user_id is null then return false; end if;
  _tenant := public.get_current_tenant();
  select custom_role_id into _role_id from public.user_roles
   where user_id = _user_id and (_tenant is null or tenant_id = _tenant)
   order by created_at desc limit 1;
  if _role_id is null then return true; end if;
  _norm := case
    when _limit_type in ('invoice', 'invoice_amount') then 'invoice'
    when _limit_type in ('credit', 'credit_limit') then 'credit'
    when _limit_type in ('discount') then 'discount'
    else null end;
  if _norm is null then return true; end if;
  select case _norm when 'invoice' then max_invoice_amount when 'credit' then max_credit_limit
                    when 'discount' then max_discount_percentage end
    into _max_amount
    from public.role_limits
   where role_id = _role_id and (_tenant is null or tenant_id = _tenant) limit 1;
  if _max_amount is null or _max_amount = 0 then return true; end if;
  return _value <= _max_amount;
end $function$;

create or replace function public.check_financial_limit(_user_id uuid, _tenant uuid, _limit_type text, _amount numeric)
returns boolean language plpgsql stable security definer set search_path to 'public' as $function$
declare
  _role_id uuid;
  _max_value numeric;
begin
  if auth.uid() is not null and _user_id is distinct from auth.uid()
     and not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  if _user_id is null or _tenant is null then return false; end if;
  select custom_role_id into _role_id from public.user_roles
   where user_id = _user_id and tenant_id = _tenant order by created_at desc limit 1;
  if _role_id is null then return true; end if;
  select case _limit_type when 'discount' then max_discount_percentage
                          when 'credit' then max_credit_limit
                          when 'invoice' then max_invoice_amount else null end
    into _max_value
    from public.role_limits where role_id = _role_id and tenant_id = _tenant limit 1;
  if _max_value is null then return true; end if;
  return _amount <= _max_value;
end $function$;

-- note: this restores the pre-migration guards verbatim (auth.uid() is not null ...). The
-- AUTH_REQUIRED hardening from the migration does not survive a rollback; if it must, ship it
-- as its own migration rather than editing this file.
-- note: the execute ACLs are NOT re-opened by this rollback. Pre-migration these functions were
-- executable by PUBLIC; after a rollback they stay revoked from public/anon/service_role and
-- granted to authenticated only. Restoring a PUBLIC execute hole on the way back is not a
-- behaviour anyone wants, and it is one line to change if it ever is.
drop function if exists public.save_user_limits(uuid, jsonb);
drop function if exists public.ulim_is_service_call();
drop function if exists public.get_user_limits(uuid);
drop trigger if exists trg_touch_user_limit_overrides on public.user_limit_overrides;
drop function if exists public.touch_user_limit_overrides();
drop table if exists public.user_limit_overrides;
