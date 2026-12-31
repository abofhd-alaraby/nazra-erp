-- MVSS — تصحيح تعريف ملخص المبيعات.
--
-- المقاس قبل: الـMV بتجمع total_amount على كل الفواتير بلا فلتر حالة، وبتجمّع على created_at.
--   الناتج 12,045,502.59 مقابل 10,346,189.75 من الجداول (المعتمد بس).
--   الفرق 1,699,312.84 = معلق 1,039,252.84 + مسودة 660,060.00 — مسودات اتحسبت مبيعات.
--
-- بعد: approval_status='approved' و status<>'cancelled'، والتجميع على invoice_date مش created_at.
--   تجميع على created_at هش: أي فاتورة بتتسجّل في شهر غير شهرها بتتحسب في الغلط.
--
-- الدالة get_sales_summary_mv بترجع SETOF نوع الـMV، فلازم تتشال وتترجع معاها.
--
-- **الرقم هينزل من 12,045,502.59 لـ10,346,189.75** — ده تصحيح مش فقد بيانات.

begin;

drop function if exists public.get_sales_summary_mv();
drop index if exists extensions.idx_mv_sales_summary;
drop materialized view if exists extensions.mv_sales_summary;

create materialized view extensions.mv_sales_summary as
 SELECT i.tenant_id,
    date_trunc('month'::text, i.invoice_date)::date AS month,
    count(*) AS invoice_count,
    sum(i.total_amount) AS total_sales,
    sum(COALESCE(i.paid_amount, (0)::numeric)) AS total_paid,
    sum((i.total_amount - COALESCE(i.paid_amount, (0)::numeric))) AS total_outstanding,
    count(DISTINCT i.customer_id) AS unique_customers
   FROM public.invoices i
  WHERE i.tenant_id IS NOT NULL
    AND i.approval_status = 'approved'
    AND i.status <> 'cancelled'
  GROUP BY i.tenant_id, date_trunc('month'::text, i.invoice_date);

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
-- إعادة المنح بعد الإنشاء: الإنشاء بلا drop مش بيلمس ACL، لكن أي drop
-- بيرجّعه للافتراضي (PUBLIC execute). اللقطة من البناء المرجعي (استرجاع
-- ٢٨ ديسمبر، قبل الحزمة):
--   get_sales_summary_mv | {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
revoke all on function public.get_sales_summary_mv() from public;
revoke all on function public.get_sales_summary_mv() from anon;
grant execute on function public.get_sales_summary_mv() to authenticated;
grant execute on function public.get_sales_summary_mv() to service_role;


commit;
