-- 20261229181500_views_from_live
--
-- فيوبن موجودين على لايف ومش موجودين في الملفات:
--   money_gate_unguarded        — بتصنّف كل دالة مالية: gated / platform / UNGUARDED
--   v_invoice_totals_exceptions — الفواتير اللي مجموع بنودها أو إجماليها مش متساوي
--
-- التعريفين مأخوذين من pg_get_viewdef على لايف، حرفيًا، بدون أي تعديل.

create or replace view public.money_gate_unguarded as
 WITH fn AS (
         SELECT n.nspname AS schema_name,
            p.proname AS function_name,
            pg_get_function_identity_arguments(p.oid) AS arguments,
            pg_get_function_result(p.oid) AS result_type,
            COALESCE(p.prosrc, ''::text) AS body
           FROM pg_proc p
             JOIN pg_namespace n ON n.oid = p.pronamespace
          WHERE n.nspname = 'public'::name AND p.proname ~~ 'get\_%'::text
        ), money_words AS (
         SELECT fn.schema_name,
            fn.function_name,
            fn.arguments,
            fn.result_type,
            fn.body
           FROM fn
          WHERE fn.function_name ~* '(total|amount|balance|price|cost|revenue|aging|discount|credit|paid|due)'::text OR fn.body ~* '(total_amount|paid_amount|balance|price|cost|revenue|aging|discount|credit_limit)'::text
        )
 SELECT schema_name,
    function_name,
    arguments,
    result_type,
        CASE
            WHEN body ~~ '%NAZRA-MONEY-GATE%'::text OR body ~* 'can_view_money'::text THEN 'gated'::text
            WHEN body ~* '(is_platform_admin\s*\(|has_role[^;]*''(owner|super_admin)''|role\s*=\s*''(owner|super_admin)''|current_user\s*=\s*''(owner|super_admin)'')'::text THEN 'platform'::text
            ELSE 'UNGUARDED'::text
        END AS classification
   FROM money_words;

create or replace view public.v_invoice_totals_exceptions as
 SELECT i.tenant_id,
    i.id,
    i.created_at,
    i.approval_status,
    i.subtotal,
    COALESCE(sum(round(it.total_price, 2)), 0::numeric) AS lines_sum,
    i.total_amount,
    COALESCE(i.subtotal, 0::numeric) - COALESCE(i.discount_amount, 0::numeric) + COALESCE(i.tax_amount, 0::numeric) AS expected_total
   FROM invoices i
     LEFT JOIN invoice_items it ON it.invoice_id = i.id
  GROUP BY i.tenant_id, i.id, i.created_at, i.approval_status, i.subtotal, i.total_amount, i.discount_amount, i.tax_amount
 HAVING COALESCE(i.subtotal, 0::numeric) <> COALESCE(sum(round(it.total_price, 2)), 0::numeric) OR COALESCE(i.total_amount, 0::numeric) <> (COALESCE(i.subtotal, 0::numeric) - COALESCE(i.discount_amount, 0::numeric) + COALESCE(i.tax_amount, 0::numeric));
