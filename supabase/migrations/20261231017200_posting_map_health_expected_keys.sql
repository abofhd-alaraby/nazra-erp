-- 20261231017200_posting_map_health_expected_keys.sql
--
-- الغرض: posting_map_health() كانت بتعتبر المتوقع ١٤ مفتاح، ومش حاطّة
-- PURCHASE_DISCOUNT في قائمتها. بعد توسيع القيد — اللي بتعمله حزمة المصالحة (#92)
-- في ميجريشنها 20261231030000، وده اعتماد معلن على #92 — القيد بقى ١٥،
-- والدالة الصحية لازم تطابقه — وإلا بتقول «سليم» وهي مش شايفة مفتاح.
--
-- المصدر: نص المنشورة (md5 b09d902d340f7531f7e08eacd00cfab2 · 1986)، والتغيير
-- سطر واحد: إضافة ('PURCHASE_DISCOUNT','revenue') لقائمة expected.
-- بعد التطبيق: md5 577c8e74c590ec06c4926924863c42d0.
--
-- مفيش أي كتابة على المنشورة من الملف ده.

do $guard$
declare
  v_md5 text;
begin
  v_md5 := md5(pg_get_functiondef('public.posting_map_health(uuid)'::regprocedure));
  raise notice 'MAPHEALTH: db=%, md5=%', current_database(), v_md5;
  if v_md5 not in ('b09d902d340f7531f7e08eacd00cfab2', '577c8e74c590ec06c4926924863c42d0') then
    -- قاعدة فيها بيانات = قاعدة حقيقية: الحارس بيفشل. قاعدة بناء من الصفر (مفيش
    -- مستخدمين ولا شركات) مفيش فيها «منشورة» تقارن بيها، فبتتخطى بنداء صريح
    -- SKIPPED بدل ما تعدّي في صمت.
    if exists (select 1 from auth.users) or exists (select 1 from public.tenants) then
      raise exception 'MAPHEALTH_GUARD: posting_map_health مختلفة عن المنشورة (md5=%)', v_md5;
    end if;
    raise notice 'PHASE1_FINGERPRINT: SKIPPED fresh-build posting_map_health md5=%', v_md5;
  end if;
end
$guard$;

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

do $post$
begin
  if md5(pg_get_functiondef('public.posting_map_health(uuid)'::regprocedure)) <> '577c8e74c590ec06c4926924863c42d0' then
    raise exception 'MAPHEALTH_POST: البصمة بعد التطبيق مختلفة';
  end if;
  raise notice 'MAPHEALTH: القائمة المتوقعة بقت ١٥ مفتاح';
end
$post$;
