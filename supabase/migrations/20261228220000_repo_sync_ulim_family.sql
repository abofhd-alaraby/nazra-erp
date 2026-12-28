-- repo_sync_ulim_family — مزامنة عيلة ulim_* في الريبو.
-- الخمسة دول على المنشورة من غير أي ميجريشن في الريبو، فأي قاعدة مبنية من الصفر
-- كانت هتفشل وقت نداء check_financial_limit (خطأ تنفيذ، مش خطأ CREATE).
-- التعريفات مسحوبة من pg_get_functiondef على المنشورة، بلا أي تعديل.
-- لا begin ولا commit: الغلاف بيفتح المعاملة.

CREATE OR REPLACE FUNCTION public.ulim_effective(_override numeric, _role numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select case
    when _override is null then _role
    else _override
  end;
$function$
;
CREATE OR REPLACE FUNCTION public.ulim_guard_customer_credit_ceiling()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if new.credit_limit is null then
    return new;
  end if;
  if tg_op = 'UPDATE' then
    if old.credit_limit is not null and new.credit_limit < old.credit_limit then
      return new;                      -- lowering is not a raise; an equal value IS checked
    end if;
    -- old null -> a value is a raise too, so it falls through to the check
  end if;
  if public.ulim_is_service_call() then
    return new;
  end if;
  if auth.uid() is null then
    return new;
  end if;
  if not public.check_financial_limit(auth.uid(), 'credit_limit', new.credit_limit) then
    raise exception 'LIMIT_EXCEEDED: customer credit limit % is above the ceiling for user %',
      new.credit_limit, auth.uid() using errcode = '42501';
  end if;
  return new;
end
$function$
;
CREATE OR REPLACE FUNCTION public.ulim_guard_invoice_ceiling()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if new.total_amount is null then
    return new;
  end if;
  if tg_op = 'UPDATE' then
    if old.total_amount is not null and new.total_amount < old.total_amount then
      return new;                      -- lowering is not a raise; an equal value IS checked, so a
                                       -- row already above the ceiling cannot be re-saved as it is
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
$function$
;
CREATE OR REPLACE FUNCTION public.ulim_is_service_call()
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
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
end $function$
;
CREATE OR REPLACE FUNCTION public.ulim_state(_override numeric, _role numeric)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select case
    when _override is not null and _override = 0 then 'blocked'
    when public.ulim_effective(_override, _role) is null then 'unlimited'
    else 'limited'
  end;
$function$
;

-- ACL: على المنشورة الخمسة كلهم proacl = postgres=X/postgres فقط (لا PUBLIC ولا authenticated).
-- create or replace على المنشورة بيحافظ على الـACL، لكن على بناء من الصفر CREATE بيدي EXECUTE لـPUBLIC.
-- فالسطور دي بتخلي البناء من الصفر يطابق المنشورة بالحرف.
revoke all on function public.ulim_effective(numeric, numeric) from public, anon, authenticated;
revoke all on function public.ulim_state(numeric, numeric) from public, anon, authenticated;
revoke all on function public.ulim_is_service_call() from public, anon, authenticated;
revoke all on function public.ulim_guard_invoice_ceiling() from public, anon, authenticated;
revoke all on function public.ulim_guard_customer_credit_ceiling() from public, anon, authenticated;
