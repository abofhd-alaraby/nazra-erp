CREATE OR REPLACE FUNCTION public.get_inventory_valuation_mv()
 RETURNS SETOF extensions.mv_inventory_valuation
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
  SELECT * FROM extensions.mv_inventory_valuation WHERE tenant_id = get_current_tenant() ORDER BY valuation DESC;
$function$

