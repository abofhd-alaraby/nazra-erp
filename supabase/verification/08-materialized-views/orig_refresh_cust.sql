CREATE OR REPLACE FUNCTION public.refresh_customer_stats_mv()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  REFRESH MATERIALIZED VIEW CONCURRENTLY extensions.customer_stats_mv;
END;
$function$

