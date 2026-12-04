-- Rollback for 20261205000300_fix_catalog_enforcement_view_drafts.sql: puts the three rows back to 'rls'.
update public.permission_catalog
   set enforcement = 'rls'
 where key in ('purchase_orders.view_drafts', 'quotations.view_drafts', 'sales_orders.view_drafts')
   and enforcement = 'app';
