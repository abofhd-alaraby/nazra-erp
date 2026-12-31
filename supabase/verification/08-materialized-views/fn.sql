CREATE OR REPLACE FUNCTION public.get_sales_summary_mv()
 RETURNS SETOF extensions.mv_sales_summary
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
  SELECT * FROM extensions.mv_sales_summary WHERE tenant_id = get_current_tenant() ORDER BY month DESC;
$function$

