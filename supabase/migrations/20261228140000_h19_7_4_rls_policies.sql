-- H19 · 7.4 أداء RLS — إعادة كتابة سياسات الجداول الساخنة لتُحسب الدوال مرة واحدة لكل استعلام
-- المصدر: قياس على قاعدة النسخة المنشورة (duturldz) بتاريخ 2026-12-28
-- بصمة السياسات قبل: ecd9541f896e768f20a5b6a4e9d53115
-- بصمة السياسات بعد: fbec9c713de4f33e3974d4c0624b1333
-- الطريقة: كل جدول في معاملة واحدة، مع lock_timeout حتى لا تُعلّق الجلسات. 14 معاملة قصيرة.
-- الرجوع: rollback.sql


-- ===== activity_logs (4 سياسة) =====
begin;
set local lock_timeout='3s';
set local statement_timeout='60s';
ALTER POLICY "activity_logs_tenant_restrict_insert" ON public.activity_logs
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "activity_logs_tenant_restrict_select" ON public.activity_logs
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "tenant_activity_insert" ON public.activity_logs
  WITH CHECK (((tenant_id = (select get_current_tenant())) AND (user_id = auth.uid())));
ALTER POLICY "tenant_activity_read" ON public.activity_logs
  USING (((tenant_id = (select get_current_tenant())) AND ((user_id = auth.uid()) OR (select has_role(auth.uid(), 'admin'::app_role)))));
commit;

-- ===== audit_trail (5 سياسة) =====
begin;
set local lock_timeout='3s';
set local statement_timeout='60s';
ALTER POLICY "audit_trail_tenant_restrict_delete" ON public.audit_trail
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "audit_trail_tenant_restrict_insert" ON public.audit_trail
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "audit_trail_tenant_restrict_select" ON public.audit_trail
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "audit_trail_tenant_restrict_update" ON public.audit_trail
  USING ((tenant_id = (select get_current_tenant())))
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "tenant_audit_read" ON public.audit_trail
  USING (((tenant_id = (select get_current_tenant())) AND (select has_role(auth.uid(), 'admin'::app_role))));
commit;

-- ===== chart_of_accounts (8 سياسة) =====
begin;
set local lock_timeout='3s';
set local statement_timeout='60s';
ALTER POLICY "Tenant users can create accounts" ON public.chart_of_accounts
  WITH CHECK (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'accounting'::text, 'create'::text))));
ALTER POLICY "Tenant users can delete accounts" ON public.chart_of_accounts
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'accounting'::text, 'delete'::text))));
ALTER POLICY "Tenant users can update accounts" ON public.chart_of_accounts
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'accounting'::text, 'edit'::text))));
ALTER POLICY "Tenant users can view chart of accounts" ON public.chart_of_accounts
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'accounting'::text, 'view'::text))));
ALTER POLICY "chart_of_accounts_tenant_restrict_delete" ON public.chart_of_accounts
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "chart_of_accounts_tenant_restrict_insert" ON public.chart_of_accounts
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "chart_of_accounts_tenant_restrict_select" ON public.chart_of_accounts
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "chart_of_accounts_tenant_restrict_update" ON public.chart_of_accounts
  USING ((tenant_id = (select get_current_tenant())))
  WITH CHECK ((tenant_id = (select get_current_tenant())));
commit;

-- ===== customers (15 سياسة) =====
begin;
set local lock_timeout='3s';
set local statement_timeout='60s';
ALTER POLICY "Authenticated can view customers" ON public.customers
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "Tenant users can delete customers" ON public.customers
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'customers'::text, 'delete'::text))));
ALTER POLICY "Tenant users can update customers" ON public.customers
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'customers'::text, 'edit'::text))));
ALTER POLICY "Tenant users can view customers" ON public.customers
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'customers'::text, 'view'::text))));
ALTER POLICY "customers_delete_policy" ON public.customers
  USING (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select check_section_permission(auth.uid(), 'customers'::text, 'delete'::text)))));
ALTER POLICY "customers_deny_delete_customers" ON public.customers
  USING ((NOT (select explicit_section_deny(auth.uid(), 'customers'::text, 'delete'::text))));
ALTER POLICY "customers_deny_select_customers" ON public.customers
  USING ((NOT (select explicit_section_deny(auth.uid(), 'customers'::text, 'view'::text))));
ALTER POLICY "customers_insert_policy" ON public.customers
  WITH CHECK (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'customers'::text, 'create'::text)) AND check_financial_limit(auth.uid(), 'credit_limit'::text, COALESCE(credit_limit, (0)::numeric))));
ALTER POLICY "customers_section_select" ON public.customers
  USING ((select check_section_permission(auth.uid(), 'customers'::text, 'view'::text)));
ALTER POLICY "customers_select_policy" ON public.customers
  USING (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select has_role(auth.uid(), 'sales'::app_role)) OR (select has_role(auth.uid(), 'accountant'::app_role)) OR (select check_section_permission(auth.uid(), 'customers'::text, 'view'::text)))));
ALTER POLICY "customers_tenant_restrict_delete" ON public.customers
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "customers_tenant_restrict_insert" ON public.customers
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "customers_tenant_restrict_select" ON public.customers
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "customers_tenant_restrict_update" ON public.customers
  USING ((tenant_id = (select get_current_tenant())))
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "customers_update_policy" ON public.customers
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'customers'::text, 'edit'::text))))
  WITH CHECK (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'customers'::text, 'edit'::text))));
commit;

-- ===== invoice_items (17 سياسة) =====
begin;
set local lock_timeout='3s';
set local statement_timeout='60s';
ALTER POLICY "Tenant users can create invoice items" ON public.invoice_items
  WITH CHECK (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'invoices'::text, 'create'::text))));
ALTER POLICY "Tenant users can delete invoice items" ON public.invoice_items
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'invoices'::text, 'delete'::text))));
ALTER POLICY "Tenant users can update invoice items" ON public.invoice_items
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'invoices'::text, 'edit'::text))));
ALTER POLICY "Tenant users can view invoice items" ON public.invoice_items
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'invoices'::text, 'view'::text))));
ALTER POLICY "invoice_items_delete_needs_permission" ON public.invoice_items
  USING ((select check_permission_item('invoices.delete_line'::text)));
ALTER POLICY "invoice_items_delete_policy" ON public.invoice_items
  USING (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select has_role(auth.uid(), 'sales'::app_role)))));
ALTER POLICY "invoice_items_deny_select_invoices" ON public.invoice_items
  USING ((NOT (select explicit_section_deny(auth.uid(), 'invoices'::text, 'view'::text))));
ALTER POLICY "invoice_items_insert_policy" ON public.invoice_items
  WITH CHECK (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select has_role(auth.uid(), 'sales'::app_role)))));
ALTER POLICY "invoice_items_section_delete" ON public.invoice_items
  USING (((select check_section_permission(auth.uid(), 'invoices'::text, 'edit'::text)) OR (select check_section_permission(auth.uid(), 'invoices'::text, 'delete'::text))));
ALTER POLICY "invoice_items_section_insert" ON public.invoice_items
  WITH CHECK (((select check_section_permission(auth.uid(), 'invoices'::text, 'create'::text)) OR (select check_section_permission(auth.uid(), 'invoices'::text, 'edit'::text))));
ALTER POLICY "invoice_items_section_update" ON public.invoice_items
  USING ((select check_section_permission(auth.uid(), 'invoices'::text, 'edit'::text)))
  WITH CHECK ((select check_section_permission(auth.uid(), 'invoices'::text, 'edit'::text)));
ALTER POLICY "invoice_items_select_policy" ON public.invoice_items
  USING (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select has_role(auth.uid(), 'sales'::app_role)) OR (select has_role(auth.uid(), 'accountant'::app_role)) OR (select check_section_permission(auth.uid(), 'invoices'::text, 'view'::text)))));
ALTER POLICY "invoice_items_tenant_restrict_delete" ON public.invoice_items
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "invoice_items_tenant_restrict_insert" ON public.invoice_items
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "invoice_items_tenant_restrict_select" ON public.invoice_items
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "invoice_items_tenant_restrict_update" ON public.invoice_items
  USING ((tenant_id = (select get_current_tenant())))
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "invoice_items_update_policy" ON public.invoice_items
  USING (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select has_role(auth.uid(), 'sales'::app_role)))))
  WITH CHECK ((tenant_id = (select get_current_tenant())));
commit;

-- ===== invoices (17 سياسة) =====
begin;
set local lock_timeout='3s';
set local statement_timeout='60s';
ALTER POLICY "Tenant users can delete invoices" ON public.invoices
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'invoices'::text, 'delete'::text))));
ALTER POLICY "Tenant users can update invoices" ON public.invoices
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'invoices'::text, 'edit'::text))));
ALTER POLICY "Tenant users can view invoices" ON public.invoices
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'invoices'::text, 'view'::text))));
ALTER POLICY "invoices_delete_policy" ON public.invoices
  USING (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select check_section_permission(auth.uid(), 'invoices'::text, 'delete'::text)))));
ALTER POLICY "invoices_deny_delete_invoices" ON public.invoices
  USING ((NOT (select explicit_section_deny(auth.uid(), 'invoices'::text, 'delete'::text))));
ALTER POLICY "invoices_deny_select_invoices" ON public.invoices
  USING ((NOT (select explicit_section_deny(auth.uid(), 'invoices'::text, 'view'::text))));
ALTER POLICY "invoices_deny_update_invoices" ON public.invoices
  USING ((NOT (select explicit_section_deny(auth.uid(), 'invoices'::text, 'edit'::text))));
ALTER POLICY "invoices_hide_cancelled" ON public.invoices
  USING ((((status)::text IS DISTINCT FROM 'cancelled'::text) OR (select check_permission_item('invoices.view_cancelled'::text))));
ALTER POLICY "invoices_hide_drafts" ON public.invoices
  USING ((((status)::text IS DISTINCT FROM 'draft'::text) OR (select check_permission_item('invoices.view_drafts'::text))));
ALTER POLICY "invoices_insert_policy" ON public.invoices
  WITH CHECK (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'invoices'::text, 'create'::text)) AND check_financial_limit(auth.uid(), 'invoice_amount'::text, total_amount)));
ALTER POLICY "invoices_lock_after_approval" ON public.invoices
  USING (((approval_status IS DISTINCT FROM 'approved'::text) OR (select check_permission_item('invoices.edit_after_approval'::text))));
ALTER POLICY "invoices_select_policy" ON public.invoices
  USING (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select has_role(auth.uid(), 'sales'::app_role)) OR (select has_role(auth.uid(), 'accountant'::app_role)) OR (select check_section_permission(auth.uid(), 'invoices'::text, 'view'::text)))));
ALTER POLICY "invoices_tenant_restrict_delete" ON public.invoices
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "invoices_tenant_restrict_insert" ON public.invoices
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "invoices_tenant_restrict_select" ON public.invoices
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "invoices_tenant_restrict_update" ON public.invoices
  USING ((tenant_id = (select get_current_tenant())))
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "invoices_update_policy" ON public.invoices
  USING (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select has_role(auth.uid(), 'sales'::app_role)) OR (select has_role(auth.uid(), 'accountant'::app_role)) OR (select check_section_permission(auth.uid(), 'invoices'::text, 'edit'::text)))))
  WITH CHECK ((tenant_id = (select get_current_tenant())));
commit;

-- ===== journal_entries (8 سياسة) =====
begin;
set local lock_timeout='3s';
set local statement_timeout='60s';
ALTER POLICY "Tenant users can create journal entries" ON public.journal_entries
  WITH CHECK (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'accounting'::text, 'create'::text))));
ALTER POLICY "Tenant users can delete journal entries" ON public.journal_entries
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'accounting'::text, 'delete'::text))));
ALTER POLICY "Tenant users can update journal entries" ON public.journal_entries
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'accounting'::text, 'edit'::text))));
ALTER POLICY "Tenant users can view journal entries" ON public.journal_entries
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'accounting'::text, 'view'::text))));
ALTER POLICY "journal_entries_tenant_restrict_delete" ON public.journal_entries
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "journal_entries_tenant_restrict_insert" ON public.journal_entries
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "journal_entries_tenant_restrict_select" ON public.journal_entries
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "journal_entries_tenant_restrict_update" ON public.journal_entries
  USING ((tenant_id = (select get_current_tenant())))
  WITH CHECK ((tenant_id = (select get_current_tenant())));
commit;

-- ===== journals (8 سياسة) =====
begin;
set local lock_timeout='3s';
set local statement_timeout='60s';
ALTER POLICY "Tenant users can create journals" ON public.journals
  WITH CHECK (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'accounting'::text, 'create'::text))));
ALTER POLICY "Tenant users can delete journals" ON public.journals
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'accounting'::text, 'delete'::text))));
ALTER POLICY "Tenant users can update journals" ON public.journals
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'accounting'::text, 'edit'::text))));
ALTER POLICY "Tenant users can view journals" ON public.journals
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'accounting'::text, 'view'::text))));
ALTER POLICY "journals_tenant_restrict_delete" ON public.journals
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "journals_tenant_restrict_insert" ON public.journals
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "journals_tenant_restrict_select" ON public.journals
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "journals_tenant_restrict_update" ON public.journals
  USING ((tenant_id = (select get_current_tenant())))
  WITH CHECK ((tenant_id = (select get_current_tenant())));
commit;

-- ===== payments (13 سياسة) =====
begin;
set local lock_timeout='3s';
set local statement_timeout='60s';
ALTER POLICY "Tenant users can create payments" ON public.payments
  WITH CHECK (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'payments'::text, 'create'::text))));
ALTER POLICY "Tenant users can delete payments" ON public.payments
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'payments'::text, 'delete'::text))));
ALTER POLICY "Tenant users can update payments" ON public.payments
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'payments'::text, 'edit'::text))));
ALTER POLICY "Tenant users can view payments" ON public.payments
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'payments'::text, 'view'::text))));
ALTER POLICY "payments_delete_policy" ON public.payments
  USING (((tenant_id = (select get_current_tenant())) AND (select has_role(auth.uid(), 'admin'::app_role))));
ALTER POLICY "payments_deny_select_payments" ON public.payments
  USING ((NOT (select explicit_section_deny(auth.uid(), 'payments'::text, 'view'::text))));
ALTER POLICY "payments_insert_policy" ON public.payments
  WITH CHECK (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select has_role(auth.uid(), 'accountant'::app_role)) OR (select has_role(auth.uid(), 'sales'::app_role)))));
ALTER POLICY "payments_select_policy" ON public.payments
  USING (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select has_role(auth.uid(), 'accountant'::app_role)) OR (select check_section_permission(auth.uid(), 'payments'::text, 'view'::text)))));
ALTER POLICY "payments_tenant_restrict_delete" ON public.payments
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "payments_tenant_restrict_insert" ON public.payments
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "payments_tenant_restrict_select" ON public.payments
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "payments_tenant_restrict_update" ON public.payments
  USING ((tenant_id = (select get_current_tenant())))
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "payments_update_policy" ON public.payments
  USING (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select has_role(auth.uid(), 'accountant'::app_role)))))
  WITH CHECK ((tenant_id = (select get_current_tenant())));
commit;

-- ===== product_stock (13 سياسة) =====
begin;
set local lock_timeout='3s';
set local statement_timeout='60s';
ALTER POLICY "Tenant users can create product stock" ON public.product_stock
  WITH CHECK (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'inventory'::text, 'create'::text))));
ALTER POLICY "Tenant users can delete product stock" ON public.product_stock
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'inventory'::text, 'delete'::text))));
ALTER POLICY "Tenant users can update product stock" ON public.product_stock
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'inventory'::text, 'edit'::text))));
ALTER POLICY "Tenant users can view product stock" ON public.product_stock
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'inventory'::text, 'view'::text))));
ALTER POLICY "product_stock_delete_policy" ON public.product_stock
  USING (((tenant_id = (select get_current_tenant())) AND (select has_role(auth.uid(), 'admin'::app_role))));
ALTER POLICY "product_stock_deny_select_inventory" ON public.product_stock
  USING ((NOT (select explicit_section_deny(auth.uid(), 'inventory'::text, 'view'::text))));
ALTER POLICY "product_stock_insert_policy" ON public.product_stock
  WITH CHECK (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select has_role(auth.uid(), 'warehouse'::app_role)))));
ALTER POLICY "product_stock_select_policy" ON public.product_stock
  USING (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select has_role(auth.uid(), 'warehouse'::app_role)) OR (select has_role(auth.uid(), 'sales'::app_role)) OR (select check_section_permission(auth.uid(), 'inventory'::text, 'view'::text)))));
ALTER POLICY "product_stock_tenant_restrict_delete" ON public.product_stock
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "product_stock_tenant_restrict_insert" ON public.product_stock
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "product_stock_tenant_restrict_select" ON public.product_stock
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "product_stock_tenant_restrict_update" ON public.product_stock
  USING ((tenant_id = (select get_current_tenant())))
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "product_stock_update_policy" ON public.product_stock
  USING (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select has_role(auth.uid(), 'warehouse'::app_role)))))
  WITH CHECK ((tenant_id = (select get_current_tenant())));
commit;

-- ===== products (16 سياسة) =====
begin;
set local lock_timeout='3s';
set local statement_timeout='60s';
ALTER POLICY "Tenant users can create products" ON public.products
  WITH CHECK (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'products'::text, 'create'::text))));
ALTER POLICY "Tenant users can delete products" ON public.products
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'products'::text, 'delete'::text))));
ALTER POLICY "Tenant users can update products" ON public.products
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'products'::text, 'edit'::text))));
ALTER POLICY "Tenant users can view products" ON public.products
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'products'::text, 'view'::text))));
ALTER POLICY "products_delete_policy" ON public.products
  USING (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select check_section_permission(auth.uid(), 'products'::text, 'delete'::text)))));
ALTER POLICY "products_deny_delete_products" ON public.products
  USING ((NOT (select explicit_section_deny(auth.uid(), 'products'::text, 'delete'::text))));
ALTER POLICY "products_deny_insert_products" ON public.products
  WITH CHECK ((NOT (select explicit_section_deny(auth.uid(), 'products'::text, 'create'::text))));
ALTER POLICY "products_deny_select_products" ON public.products
  USING ((NOT (select explicit_section_deny(auth.uid(), 'products'::text, 'view'::text))));
ALTER POLICY "products_deny_update_products" ON public.products
  USING ((NOT (select explicit_section_deny(auth.uid(), 'products'::text, 'edit'::text))));
ALTER POLICY "products_insert_policy" ON public.products
  WITH CHECK (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select has_role(auth.uid(), 'warehouse'::app_role)) OR (select check_section_permission(auth.uid(), 'products'::text, 'create'::text)))));
ALTER POLICY "products_select_policy" ON public.products
  USING (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select has_role(auth.uid(), 'sales'::app_role)) OR (select has_role(auth.uid(), 'warehouse'::app_role)) OR (select check_section_permission(auth.uid(), 'products'::text, 'view'::text)))));
ALTER POLICY "products_tenant_restrict_delete" ON public.products
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "products_tenant_restrict_insert" ON public.products
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "products_tenant_restrict_select" ON public.products
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "products_tenant_restrict_update" ON public.products
  USING ((tenant_id = (select get_current_tenant())))
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "products_update_policy" ON public.products
  USING (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select has_role(auth.uid(), 'warehouse'::app_role)) OR (select check_section_permission(auth.uid(), 'products'::text, 'edit'::text)))))
  WITH CHECK ((tenant_id = (select get_current_tenant())));
commit;

-- ===== purchase_orders (9 سياسة) =====
begin;
set local lock_timeout='3s';
set local statement_timeout='60s';
ALTER POLICY "purchase_orders_delete_policy" ON public.purchase_orders
  USING (((tenant_id = (select get_current_tenant())) AND (select has_role(auth.uid(), 'admin'::app_role))));
ALTER POLICY "purchase_orders_deny_select_purchase_orders" ON public.purchase_orders
  USING ((NOT (select explicit_section_deny(auth.uid(), 'purchase_orders'::text, 'view'::text))));
ALTER POLICY "purchase_orders_insert_policy" ON public.purchase_orders
  WITH CHECK (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select has_role(auth.uid(), 'warehouse'::app_role)))));
ALTER POLICY "purchase_orders_select_policy" ON public.purchase_orders
  USING (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select has_role(auth.uid(), 'warehouse'::app_role)) OR (select has_role(auth.uid(), 'accountant'::app_role)) OR (select check_section_permission(auth.uid(), 'purchase_orders'::text, 'view'::text)))));
ALTER POLICY "purchase_orders_tenant_restrict_delete" ON public.purchase_orders
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "purchase_orders_tenant_restrict_insert" ON public.purchase_orders
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "purchase_orders_tenant_restrict_select" ON public.purchase_orders
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "purchase_orders_tenant_restrict_update" ON public.purchase_orders
  USING ((tenant_id = (select get_current_tenant())))
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "purchase_orders_update_policy" ON public.purchase_orders
  USING (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select has_role(auth.uid(), 'warehouse'::app_role)))))
  WITH CHECK ((tenant_id = (select get_current_tenant())));
commit;

-- ===== quotes (7 سياسة) =====
begin;
set local lock_timeout='3s';
set local statement_timeout='60s';
ALTER POLICY "quotes_select_perm" ON public.quotes
  USING (((tenant_id = (select get_current_tenant())) AND ((select check_section_permission(auth.uid(), 'quotations'::text, 'view'::text)) OR (select check_section_permission(auth.uid(), 'sales_orders'::text, 'view'::text)) OR (select check_section_permission(auth.uid(), 'accounting'::text, 'view'::text)))));
ALTER POLICY "quotes_tenant_restrict_delete" ON public.quotes
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "quotes_tenant_restrict_insert" ON public.quotes
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "quotes_tenant_restrict_update" ON public.quotes
  USING ((tenant_id = (select get_current_tenant())))
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "tenant_quotes_delete" ON public.quotes
  USING (((tenant_id = (select get_current_tenant())) AND (status = 'draft'::quote_status) AND (select check_section_permission(auth.uid(), 'sales_orders'::text, 'delete'::text))));
ALTER POLICY "tenant_quotes_insert" ON public.quotes
  WITH CHECK (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'sales_orders'::text, 'create'::text))));
ALTER POLICY "tenant_quotes_update" ON public.quotes
  USING ((tenant_id = (select get_current_tenant())))
  WITH CHECK (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'sales_orders'::text, 'edit'::text))));
commit;

-- ===== sales_orders (10 سياسة) =====
begin;
set local lock_timeout='3s';
set local statement_timeout='60s';
ALTER POLICY "sales_orders_delete_policy" ON public.sales_orders
  USING (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select check_section_permission(auth.uid(), 'sales_orders'::text, 'delete'::text)))));
ALTER POLICY "sales_orders_deny_delete_sales_orders" ON public.sales_orders
  USING ((NOT (select explicit_section_deny(auth.uid(), 'sales_orders'::text, 'delete'::text))));
ALTER POLICY "sales_orders_deny_select_sales_orders" ON public.sales_orders
  USING ((NOT (select explicit_section_deny(auth.uid(), 'sales_orders'::text, 'view'::text))));
ALTER POLICY "sales_orders_insert_policy" ON public.sales_orders
  WITH CHECK (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select has_role(auth.uid(), 'sales'::app_role)))));
ALTER POLICY "sales_orders_select_policy" ON public.sales_orders
  USING (((tenant_id = (select get_current_tenant())) AND ((select has_role(auth.uid(), 'admin'::app_role)) OR (select has_role(auth.uid(), 'sales'::app_role)) OR (select check_section_permission(auth.uid(), 'sales_orders'::text, 'view'::text)))));
ALTER POLICY "sales_orders_tenant_restrict_delete" ON public.sales_orders
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "sales_orders_tenant_restrict_insert" ON public.sales_orders
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "sales_orders_tenant_restrict_select" ON public.sales_orders
  USING ((tenant_id = (select get_current_tenant())));
ALTER POLICY "sales_orders_tenant_restrict_update" ON public.sales_orders
  USING ((tenant_id = (select get_current_tenant())))
  WITH CHECK ((tenant_id = (select get_current_tenant())));
ALTER POLICY "sales_orders_update_policy" ON public.sales_orders
  USING (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'sales_orders'::text, 'edit'::text))))
  WITH CHECK (((tenant_id = (select get_current_tenant())) AND (select check_section_permission(auth.uid(), 'sales_orders'::text, 'edit'::text))));
commit;
