CREATE OR REPLACE FUNCTION public.refresh_enterprise_mvs()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  REFRESH MATERIALIZED VIEW CONCURRENTLY extensions.mv_sales_summary;
  REFRESH MATERIALIZED VIEW CONCURRENTLY extensions.mv_ar_aging;
  REFRESH MATERIALIZED VIEW CONCURRENTLY extensions.mv_inventory_valuation;
END;
$function$

