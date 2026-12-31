-- 20261231000300_posting_map_health_final_state.sql
-- بوابة القيم المسموحة في posting_map_health مربوطة بالحالة النهائية: 15 مفتاح مش 14.
-- الـ15 مقاسة من القيد بعد 000200 بأمر واحد: عدّ المفاتيح في pg_get_constraintdef
-- لـ posting_account_map_key_chk (14 قبل 000200 + PURCHASE_DISCOUNT).
-- قبل 000200 كان 14، والفرق PURCHASE_DISCOUNT. وprivate.provision_tenant_core بيزرع 5 (مش 15).
-- الدالة بـ14 كانت بتسيب PURCHASE_DISCOUNT برّه أي فحص (MISSING_KEY / INELIGIBLE_ACCOUNT).
-- نص المنشورة بالحرف + ('PURCHASE_DISCOUNT','revenue') بس. الانحراف ده معلن، مش صامت.
-- مصدر نوع الحساب: 20260506052159_dc3c82bf-f73d-456c-9fbd-24c3ff121460.sql:22.

CREATE OR REPLACE FUNCTION public.posting_map_health(_tenant_id uuid)
 RETURNS TABLE(problem text, posting_key text, detail text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with expected(k, want) as (values
      ('AP','liability'),('AR','asset'),('BANK','asset'),('CASH','asset'),
      ('COGS','expense'),('EXPENSE_DEFAULT','expense'),('GR_IR','asset'),
      ('GR_IR_CLEARING','asset'),('INVENTORY','asset'),('PURCHASE_DISCOUNT','revenue'),
      ('REVENUE','revenue'),('SALES_DISCOUNT','revenue'),('SALES_RETURNS','revenue'),
      ('VAT_PAYABLE','liability'),('VAT_RECEIVABLE','asset')),
  have as (
    select m.posting_key, m.account_id, a.id as acct, a.is_active, a.account_type::text as atype, a.tenant_id as acct_tenant
      from public.posting_account_map m
      left join public.chart_of_accounts a on a.id = m.account_id
     where m.tenant_id = _tenant_id),
  dups as (
    select account_id, string_agg(posting_key,'+' order by posting_key) keys
      from have where acct is not null group by account_id
     having count(*) > 1 and string_agg(posting_key,'+' order by posting_key) <> 'GR_IR+GR_IR_CLEARING')
  select 'MISSING_KEY', e.k, null::text from expected e
   where not exists (select 1 from have h where h.posting_key = e.k)
  union all select 'BROKEN_REF', h.posting_key, h.account_id::text from have h where h.acct is null
  union all select 'INACTIVE_ACCOUNT', h.posting_key, h.acct::text from have h where h.acct is not null and h.is_active is false
  union all select 'WRONG_TENANT_ACCOUNT', h.posting_key, h.acct_tenant::text from have h
   where h.acct is not null and h.acct_tenant <> _tenant_id
  union all select 'INELIGIBLE_ACCOUNT', h.posting_key, h.atype from have h join expected e on e.k = h.posting_key
   where h.acct is not null and h.atype <> e.want
     and h.posting_key not in ('GR_IR','GR_IR_CLEARING','SALES_DISCOUNT','SALES_RETURNS')
  union all select 'DUPLICATE_ACCOUNT', d.keys, d.account_id::text from dups d;
$function$;
