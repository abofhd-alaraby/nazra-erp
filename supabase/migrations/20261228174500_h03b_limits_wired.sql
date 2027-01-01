-- =====================================================================
-- H03 / 4.18 — «الحدود المالية موصولة»
-- package id : H03-B-v1   built on published catalog 2026-12-28 14:10 Cairo
-- المشكلة المقيسة: role_limits صفر صفوف ⇒ check_financial_limit بترجع true دايمًا
-- (مفيش سقف من الدور ولا من التجاوز). و limit_enforcement مفيش دالة بتقراه.
-- الإصلاح: صفوف افتراضية لكل دور (بسقوف NULL) + check_financial_limit تحترم limit_enforcement.
-- مفيش سقف بيتفرض من غير قرار محمد: NULL = مفيش سقف. المفتاح بقى موصول، والقيمة قراره.
-- =====================================================================

-- ١) صف لكل دور مخصص في كل شركة، بسقوف NULL، والتنفيذ على db لكل نوع
--    (limit_enforcement نوعه jsonb: {"invoice":"db|off","credit":…,"discount":…})
insert into public.role_limits (role_id, tenant_id, limit_enforcement)
select cr.id, cr.tenant_id, '{"invoice":"db","credit":"db","discount":"db"}'::jsonb
  from public.custom_roles cr
 where cr.tenant_id is not null
   and not exists (
     select 1 from public.role_limits rl where rl.role_id = cr.id and rl.tenant_id = cr.tenant_id
   );

-- ٢) check_financial_limit تحترم limit_enforcement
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
begin
  if public.ulim_is_service_call() then
    null;
  elsif auth.uid() is null then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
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
    raise exception 'UNKNOWN_LIMIT_TYPE: %', _limit_type using errcode = '22023';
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
      end,
      coalesce(limit_enforcement ->> _norm, 'db')
    into _role_value, _enforcement
    from public.role_limits
    where role_id = _role_id and tenant_id = _tenant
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

-- ٣) النسخة الـ٣ معامل — دي اللي التريجر بيناديها فعليًا. بتفوّض للـ٤.
create or replace function public.check_financial_limit(_user_id uuid, _limit_type text, _value numeric)
returns boolean
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare _tenant uuid;
begin
  _tenant := public.get_current_tenant();
  -- نفس سلوك الأصل: نداء بلا شركة = خطأ صريح، مش "مسموح" ولا "مرفوض" بلا سبب
  if _tenant is null then
    raise exception 'AMBIGUOUS_TENANT: no tenant in session' using errcode = '22023';
  end if;
  return public.check_financial_limit(_user_id, _tenant, _limit_type, _value);
end;
$fn$;

revoke all on function public.check_financial_limit(uuid, text, numeric) from public, anon;
grant execute on function public.check_financial_limit(uuid, text, numeric) to authenticated;
