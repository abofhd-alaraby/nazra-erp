-- MVSS rollback — يرجّع تعريف ملخص المبيعات للأصل (بلا فلتر حالة، وتجميع على created_at).
--
-- **الرجوع بيرجّع الرقم الغلط:** 10,346,189.75 → 12,045,502.59.
-- الرجوع للطوارئ بس، ولو رجع لازم يتسجّل إن التقرير بقى بيحسب المسودات.

begin;

drop function if exists public.get_sales_summary_mv();
drop index if exists extensions.idx_mv_sales_summary;
drop materialized view if exists extensions.mv_sales_summary;

create materialized view extensions.mv_sales_summary as
 SELECT tenant_id,
    date_trunc('month'::text, created_at) AS month,
    count(*) AS invoice_count,
    sum(total_amount) AS total_sales,
    sum(COALESCE(paid_amount, (0)::numeric)) AS total_paid,
    sum((total_amount - COALESCE(paid_amount, (0)::numeric))) AS total_outstanding,
    count(DISTINCT customer_id) AS unique_customers
   FROM public.invoices i
  WHERE (tenant_id IS NOT NULL)
  GROUP BY tenant_id, (date_trunc('month'::text, created_at));

create unique index idx_mv_sales_summary
  on extensions.mv_sales_summary (tenant_id, month);

refresh materialized view extensions.mv_sales_summary;

CREATE OR REPLACE FUNCTION public.get_sales_summary_mv()
 RETURNS SETOF extensions.mv_sales_summary
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
  SELECT * FROM extensions.mv_sales_summary WHERE tenant_id = get_current_tenant() ORDER BY month DESC;
$function$;
-- إعادة المنح: الـdrop فوق بيرجّع ACL للافتراضي (PUBLIC execute)، فالدالة كانت
-- بترجع أوسع من الأصل.
--
-- **اللقطة — من قراءة على البناء المرجعي، مش من اليد.** الأمر على استرجاع ٢٨ ديسمبر
-- (قاعدة `postgres`، قبل تطبيق الحزمة):
--   select p.proname, pg_get_userbyid(p.proowner), p.proacl
--   from pg_proc p join pg_namespace n on n.oid = p.pronamespace
--   where n.nspname = 'public' and p.proname = 'get_sales_summary_mv';
--
--   المخرج:
--     get_sales_summary_mv       | postgres | {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
revoke all on function public.get_sales_summary_mv() from public;
revoke all on function public.get_sales_summary_mv() from anon;
grant execute on function public.get_sales_summary_mv() to authenticated;
grant execute on function public.get_sales_summary_mv() to service_role;


commit;
