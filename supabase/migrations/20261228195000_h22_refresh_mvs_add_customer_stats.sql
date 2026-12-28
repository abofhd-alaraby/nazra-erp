-- H22-v1d: include customer_stats_mv in the hourly refresh (main decision 2026-12-28 14:34).
-- Before: refresh_enterprise_mvs() refreshed only sales/ar/inventory. customer_stats_mv had its own
--         function but no schedule, so it froze at 0 rows.
-- After : one scheduled function covers all four. The customer_stats refresh is wrapped so a failure
--         there cannot abort the other three.
create or replace function public.refresh_enterprise_mvs()
returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
BEGIN
  REFRESH MATERIALIZED VIEW CONCURRENTLY extensions.mv_sales_summary;
  REFRESH MATERIALIZED VIEW CONCURRENTLY extensions.mv_ar_aging;
  REFRESH MATERIALIZED VIEW CONCURRENTLY extensions.mv_inventory_valuation;
  BEGIN
    REFRESH MATERIALIZED VIEW CONCURRENTLY extensions.customer_stats_mv;
  EXCEPTION WHEN others THEN
    -- CONCURRENTLY needs a unique index; fall back rather than lose the other three
    REFRESH MATERIALIZED VIEW extensions.customer_stats_mv;
  END;
END;
$function$;
