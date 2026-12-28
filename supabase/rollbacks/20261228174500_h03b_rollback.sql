CREATE OR REPLACE FUNCTION public.check_financial_limit(_user_id uuid, _limit_type text, _value numeric)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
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

  -- The tenant is not guessable. Before this, a call that arrived with no tenant fell through the
  -- tenant filter on every read below and took whichever row for this user came back first, which
  -- could be another tenant's row (measured: with only another tenant's override present, a 2500
  -- call against that 2000 row returned false; with no row at all it returned true). A caller with
  -- no tenant now gets an explicit refusal, and the reads below are bound to the tenant.
  if _tenant is null then
    raise exception 'AMBIGUOUS_TENANT: this call carries no tenant, so no limit row can be chosen for user %; the 4-argument variant takes the tenant explicitly',
      _user_id using errcode = '22023';
  end if;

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
  where user_id = _user_id and tenant_id = _tenant
  limit 1;

  -- a stopped user passes nothing above zero, whatever the three ceilings say
  if _o_susp is not null then
    return _value <= 0;
  end if;

  -- the role's ceiling, read first; an override, when set, wins over it either way
  select custom_role_id into _role_id
  from public.user_roles
  where user_id = _user_id and tenant_id = _tenant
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
    where role_id = _role_id and tenant_id = _tenant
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
$function$
;

-- رجوع H03-B: الدالة الأصلية (منقولة حرفيًا من المنشورة 2026-12-28 14:22) + حذف الصفوف اللي اتضافت
create or replace function public.check_financial_limit(_user_id uuid, _tenant uuid, _limit_type text, _amount numeric)
returns boolean language plpgsql stable security definer set search_path to 'public', 'pg_temp'
as $fn$
declare
  _role_id uuid; _max_value numeric; _role_value numeric; _override_amount numeric;
  _o_inv numeric; _o_cred numeric; _o_disc numeric; _o_susp timestamptz; _norm text;
begin
  if public.ulim_is_service_call() then null;
  elsif auth.uid() is null then raise exception 'AUTH_REQUIRED' using errcode = '42501';
  elsif _tenant is distinct from public.get_current_tenant() then raise exception 'PERMISSION_DENIED' using errcode = '42501';
  elsif _user_id is distinct from auth.uid() and not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  if _user_id is null or _tenant is null then return false; end if;
  _norm := case when _limit_type in ('invoice','invoice_amount') then 'invoice'
                when _limit_type in ('credit','credit_limit') then 'credit'
                when _limit_type = 'discount' then 'discount' else null end;
  if _norm is null then raise exception 'UNKNOWN_LIMIT_TYPE: %', _limit_type using errcode = '22023'; end if;
  select max_invoice_amount, max_credit_limit, max_discount_percentage, suspended_at
    into _o_inv, _o_cred, _o_disc, _o_susp
  from public.user_limit_overrides where user_id = _user_id and tenant_id = _tenant limit 1;
  if _o_susp is not null then return _amount <= 0; end if;
  select custom_role_id into _role_id from public.user_roles
   where user_id = _user_id and tenant_id = _tenant order by created_at desc limit 1;
  if _role_id is not null then
    select case _norm when 'discount' then max_discount_percentage when 'credit' then max_credit_limit
                      when 'invoice' then max_invoice_amount else null end
      into _role_value from public.role_limits where role_id = _role_id and tenant_id = _tenant limit 1;
  end if;
  _override_amount := case _norm when 'invoice' then _o_inv when 'credit' then _o_cred when 'discount' then _o_disc else null end;
  _max_value := public.ulim_effective(_override_amount, _role_value);
  if _max_value is null then return true; end if;
  return _amount <= _max_value;
end;
$fn$;
-- الصفوف اللي الحزمة ضافتها (اللي كانت فاضية) بتتشال
delete from public.role_limits rl
 where rl.max_invoice_amount is null and rl.max_credit_limit is null
   and rl.max_discount_percentage is null and rl.max_daily_transactions is null
   and rl.max_refund_amount is null and rl.limit_enforcement = '{"invoice":"db","credit":"db","discount":"db"}'::jsonb;
