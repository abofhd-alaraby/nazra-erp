CREATE OR REPLACE FUNCTION public.get_customer_stats()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT jsonb_build_object(
    'total', count(*),
    'individuals', count(*) FILTER (WHERE customer_type = 'individual'),
    'companies', count(*) FILTER (WHERE customer_type = 'company'),
    'farms', count(*) FILTER (WHERE customer_type = 'farm'),
    'vip', count(*) FILTER (WHERE vip_level <> 'regular'),
    'active', count(*) FILTER (WHERE is_active),
    'inactive', count(*) FILTER (WHERE NOT is_active),
    'total_balance', COALESCE(sum(current_balance), 0),
    'debtors', count(*) FILTER (WHERE current_balance > 0)
  )
  FROM public.customers
  WHERE tenant_id = get_current_tenant();
$function$;
