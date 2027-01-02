-- Low-stock badge: the counter counted a different population than the list.
--   list    : WHERE is_active AND min_stock > 0 ... HAVING SUM(quantity) <= min_stock LIMIT 500
--   counter : WHERE min_stock IS NOT NULL   ... SUM(quantity) < min_stock, no is_active, no cap
-- So a product sitting exactly on its minimum showed in the list and was not
-- counted, an inactive product was counted and never shown, and above 500 the
-- badge exceeded the list. The counter now counts the list function itself.
BEGIN;
CREATE OR REPLACE FUNCTION public.get_sidebar_counts()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant_id UUID;
  _user_id UUID;
  _result jsonb;
  _low_stock_count INTEGER;
BEGIN
  _tenant_id := get_current_tenant();
  _user_id := auth.uid();
  
  -- Low stock = exactly the rows get_low_stock_products() returns: the same
  -- filter (is_active, min_stock not null and > 0, current tenant), the same
  -- boundary (<=, so a product sitting exactly on its minimum counts), and the
  -- same 500 cap, so the badge can never be larger than the list the user opens.
  -- Counting the list instead of re-deriving the predicate is the only form that
  -- cannot drift again when either side changes.
  SELECT COUNT(*) INTO _low_stock_count
  FROM public.get_low_stock_products();

  SELECT jsonb_build_object(
    'pending_invoices', (
      SELECT COUNT(*) FROM invoices 
      WHERE tenant_id = _tenant_id AND payment_status IN ('pending', 'partial')
    ),
    'pending_sales_orders', (
      SELECT COUNT(*) FROM sales_orders 
      WHERE tenant_id = _tenant_id AND status IN ('pending', 'draft')
    ),
    'unread_notifications', (
      SELECT COUNT(*) FROM notifications 
      WHERE user_id = _user_id AND is_read = false AND tenant_id = _tenant_id
    ),
    'low_stock_alerts', _low_stock_count,
    'open_tasks', (
      SELECT COUNT(*) FROM tasks 
      WHERE tenant_id = _tenant_id AND is_completed = false
    ),
    'pending_quotations', (
      -- H15/6.4: من quotes لا من quotations الميت (صفر دايمًا). «قيد العمل» = draft + sent.
      SELECT COUNT(*) FROM quotes
      WHERE tenant_id = _tenant_id AND status::text IN ('draft', 'sent')
    ),
    'pending_purchase_orders', (
      SELECT COUNT(*) FROM purchase_orders 
      WHERE tenant_id = _tenant_id AND status IN ('pending', 'draft')
    )
  ) INTO _result;

  RETURN _result;
END;
$function$;

COMMIT;
