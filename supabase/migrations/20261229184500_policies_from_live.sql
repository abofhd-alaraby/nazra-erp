-- 20261229184500_policies_from_live
--
-- ١٥ سياسة موجودة على لايف ومش موجودة في الملفات. منهم اتنين حرّاس على مسار
-- الفلوس:
--   payments           | zzz_no_direct_payment_insert          | RESTRICTIVE INSERT | with check (false)
--   cash_transactions  | zzz_no_direct_cash_tx_insert          | RESTRICTIVE INSERT | with check (false)
--
-- من غيرهم، أي مستخدم عنده صلاحية payments:create (أو cash) بيدخل دفعة في
-- `payments` مباشرة عبر PostgREST، ويأخد رقم مستند، والفاتورة بتتحول لمدفوعة.
-- مقيس على بناء من غيرهم: INSERT 0 1.
--
-- الباقي سياسات SELECT/INSERT/UPDATE على جداول الإعدادات والصلاحيات.
--
-- النصوص من pg_policies على لايف. الفرق الوحيد: pg_get_expr بيطبع
-- get_current_tenant() كـ( SELECT get_current_tenant()), وده نفس الشرط.

-- ١+٢: حرّاس مسار الفلوس
drop policy if exists zzz_no_direct_payment_insert on public.payments;
create policy zzz_no_direct_payment_insert on public.payments
  as restrictive for insert to authenticated with check (false);

drop policy if exists zzz_no_direct_cash_tx_insert on public.cash_transactions;
create policy zzz_no_direct_cash_tx_insert on public.cash_transactions
  as restrictive for insert to authenticated with check (false);

-- ٣: الأدوار المخصّصة — صاحب الدور أو الأدمن
drop policy if exists custom_roles_select_own_or_admin on public.custom_roles;
create policy custom_roles_select_own_or_admin on public.custom_roles
  for select to authenticated
  using ((tenant_id = get_current_tenant()) AND (has_role(auth.uid(), 'admin'::app_role) OR (id IN ( SELECT ur.custom_role_id FROM user_roles ur WHERE ((ur.user_id = auth.uid()) AND (ur.custom_role_id IS NOT NULL))))));

-- ٤: سجل الترحيل — قسم المحاسبة
drop policy if exists dpl_select_accounting on public.document_posting_log;
create policy dpl_select_accounting on public.document_posting_log
  for select to authenticated
  using ((tenant_id = get_current_tenant()) AND check_section_permission(auth.uid(), 'accounting'::text, 'view'::text));

-- ٥: تصنيفات المصروفات
drop policy if exists expense_categories_select_perm on public.expense_categories;
create policy expense_categories_select_perm on public.expense_categories
  for select to authenticated
  using ((tenant_id = get_current_tenant()) AND (check_section_permission(auth.uid(), 'expenses'::text, 'view'::text) OR check_section_permission(auth.uid(), 'expenses'::text, 'create'::text)));

-- ٦: تصنيفات المنتجات
drop policy if exists product_categories_select_perm on public.product_categories;
create policy product_categories_select_perm on public.product_categories
  for select to authenticated
  using ((tenant_id = get_current_tenant()) AND (check_section_permission(auth.uid(), 'products'::text, 'view'::text) OR check_section_permission(auth.uid(), 'inventory'::text, 'view'::text) OR check_section_permission(auth.uid(), 'sales_orders'::text, 'view'::text)));

-- ٧: عروض الأسعار
drop policy if exists quotes_select_perm on public.quotes;
create policy quotes_select_perm on public.quotes
  for select to authenticated
  using ((tenant_id = get_current_tenant()) AND (check_section_permission(auth.uid(), 'quotations'::text, 'view'::text) OR check_section_permission(auth.uid(), 'sales_orders'::text, 'view'::text) OR check_section_permission(auth.uid(), 'accounting'::text, 'view'::text)));

-- ٨+٩: صلاحيات الأدوار — صاحب الدور أو الأدمن
drop policy if exists rfp_select_own_or_admin on public.role_field_permissions;
create policy rfp_select_own_or_admin on public.role_field_permissions
  for select to authenticated
  using ((tenant_id = get_current_tenant()) AND (has_role(auth.uid(), 'admin'::app_role) OR (role_id IN ( SELECT ur.custom_role_id FROM user_roles ur WHERE ((ur.user_id = auth.uid()) AND (ur.custom_role_id IS NOT NULL))))));

drop policy if exists rsp_select_own_or_admin on public.role_section_permissions;
create policy rsp_select_own_or_admin on public.role_section_permissions
  for select to authenticated
  using ((tenant_id = get_current_tenant()) AND (has_role(auth.uid(), 'admin'::app_role) OR (role_id IN ( SELECT ur.custom_role_id FROM user_roles ur WHERE ((ur.user_id = auth.uid()) AND (ur.custom_role_id IS NOT NULL))))));

-- ١٠-١٣: الشركات
drop policy if exists "Admins can create tenants" on public.tenants;
create policy "Admins can create tenants" on public.tenants
  for insert to authenticated with check (has_role(auth.uid(), 'admin'::app_role));

drop policy if exists "Platform admins can insert tenants" on public.tenants;
create policy "Platform admins can insert tenants" on public.tenants
  for insert to authenticated with check (is_platform_admin(auth.uid()));

drop policy if exists "Platform admins can update tenants" on public.tenants;
create policy "Platform admins can update tenants" on public.tenants
  for update to authenticated
  using (is_platform_admin(auth.uid())) with check (is_platform_admin(auth.uid()));

drop policy if exists "Tenant admins can update their tenant" on public.tenants;
create policy "Tenant admins can update their tenant" on public.tenants
  for update to authenticated
  using ((id = get_current_tenant()) AND has_role(auth.uid(), 'admin'::app_role));

-- ١٤: عضوية الشركات
drop policy if exists "Admins can manage tenant memberships" on public.user_tenants;
create policy "Admins can manage tenant memberships" on public.user_tenants
  for all to authenticated
  using ((tenant_id = get_current_tenant()) AND has_role(auth.uid(), 'admin'::app_role));

-- ١٥: المخازن
drop policy if exists warehouses_select_perm on public.warehouses;
create policy warehouses_select_perm on public.warehouses
  for select to authenticated
  using ((tenant_id = get_current_tenant()) AND (check_section_permission(auth.uid(), 'inventory'::text, 'view'::text) OR check_section_permission(auth.uid(), 'sales_orders'::text, 'view'::text) OR check_section_permission(auth.uid(), 'purchase_orders'::text, 'view'::text)));
