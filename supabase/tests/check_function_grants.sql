-- supabase/tests/check_function_grants.sql
-- Guard against EXECUTE drift on public functions.
--
-- The allowlist is NOT a guess: it is every function the frontend calls directly through
-- supabase.rpc('...'), extracted with:
--     grep -rhoE "\.rpc\(\s*['\"][a-zA-Z0-9_]+['\"]" --include=*.ts --include=*.tsx src
-- (58 names). Anything else in public that is executable by 'authenticated' is drift:
-- it was opened either by an explicit GRANT or by the default privileges set in
-- 20261204270000_default_privileges_functions.sql, and nobody reviewed it.
--
-- Run: psql -f supabase/tests/check_function_grants.sql
--   zero rows  = no unreviewed EXECUTE for authenticated
--   any row    = that function is callable from a signed-in session without review
--
-- Scope note: this file only reports. It does not revoke anything.
-- Wrapped in one transaction: it runs whole or leaves nothing behind.

begin;

with allowed(name) as (values
  ('admin_requeue_event'),
  ('admin_set_user_active'),
  ('admin_users_overview'),
  ('batch_validate_delete'),
  ('cancel_delivery_note'),
  ('cancel_goods_receipt'),
  ('check_financial_limit'),
  ('check_rate_limit'),
  ('check_section_permission'),
  ('convert_invoice_to_delivery'),
  ('convert_order_to_invoice'),
  ('convert_quote_to_order'),
  ('count_users_with_sensitive_access'),
  ('create_tenant_notification'),
  ('find_duplicate_customers'),
  ('get_all_tenants_admin'),
  ('get_current_tenant'),
  ('get_customer_aging'),
  ('get_customer_balance_discrepancies'),
  ('get_customer_chart_data'),
  ('get_customer_financial_summary'),
  ('get_customer_health_score'),
  ('get_customer_statement'),
  ('get_customer_stats'),
  ('get_dashboard_overview'),
  ('get_low_stock_products'),
  ('get_monthly_sales_decline'),
  ('get_permission_matrix'),
  ('get_platform_role'),
  ('get_platform_stats'),
  ('get_sidebar_counts'),
  ('get_supplier_aging'),
  ('get_supplier_chart_data'),
  ('get_supplier_financial_summary'),
  ('get_supplier_health_score'),
  ('get_supplier_statement'),
  ('get_unpaid_invoices_summary'),
  ('is_tenant_member'),
  ('log_bulk_operation'),
  ('merge_customers_atomic'),
  ('my_section_access'),
  ('needs_approval'),
  ('post_delivery_note'),
  ('post_document_atomic'),
  ('post_goods_receipt'),
  ('post_purchase_invoice'),
  ('record_supplier_payment'),
  ('request_period_reopen'),
  ('resolve_period_reopen'),
  ('save_invoice_with_items'),
  ('save_quotation_with_items'),
  ('save_role_section_permissions'),
  ('save_user_permissions'),
  ('set_user_active'),
  ('switch_user_tenant'),
  ('toggle_tenant_status'),
  ('update_tenant_subscription'),
  ('user_permission_matrix')
)
select p.oid::regprocedure::text as function_open_to_authenticated,
       pg_get_userbyid(p.proowner)   as owner,
       p.prosecdef                   as security_definer
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public'
   and array_to_string(p.proacl, ',') like '%authenticated=X%'
   and p.proname not in (select name from allowed)
 order by 1;

commit;
