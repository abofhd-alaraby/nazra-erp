-- ============================================================================
-- W2-04 · إغلاق سياسات RLS مفتوحة (الحزم الأدنى)
-- ----------------------------------------------------------------------------
-- القياس على بناء من المستودع (pg_policies، السياسات PERMISSIVE هي اللي بتحدد):
--   1) invoice_items · DELETE — سياستان permissive:
--        "Tenant users can delete invoice items" = شركة + check_section_permission(invoices,delete)
--        invoice_items_delete_policy           = شركة + (has_role(admin) OR has_role(sales))  ← الثغرة
--      الاتحاد = أي مستخدم بدور sales بيمسح أي بند فاتورة في شركته بلا أي فحص صلاحية.
--      الإصلاح: إسقاط السياسة دي بس، وإضافة بوابة permissive بصلاحية صريحة
--      (أو أدمن — قرار محمد: الأدمن ما بيتمنعش من حاجة). باقي السياسات زي ما هي.
--   2) rate_limit_config · ALL — سياسة واحدة = has_role(admin) بلا شرط شركة،
--      والجدول مالهوش tenant_id ⇒ أدمن أي شركة بيعدّل حدود المنصة كلها.
--      الإصلاح: الكتابة لأدمن المنصة (is_platform_admin)، والقراءة تفضل للأدمن.
--   3) fiscal_periods · UPDATE — **مش عيب على المستودع**: السياسة permissive
--      الوحيدة "Tenant users can update fiscal periods" فيها
--      check_section_permission(auth.uid(),'accounting','edit'). اللي بلا فحص
--      هي سياسة RESTRICTIVE (بتضيّق مش بتوسّع). فمفيش تغيير هنا — القياس على
--      المنشورة هو اللي يحكم (سكربت القياس بيطبع الحالة الفعلية).
-- تراجع: supabase/rollbacks/20261231013000_w2_close_open_rls_policies_rollback.sql
-- ============================================================================
begin;

-- 1) invoice_items DELETE: إسقاط سياسة الدور المفتوحة + بوابة صلاحية صريحة
drop policy if exists invoice_items_delete_policy on public.invoice_items;
drop policy if exists invoice_items_delete_permission_gate on public.invoice_items;

create policy invoice_items_delete_permission_gate on public.invoice_items
  for delete
  to authenticated
  using (
    tenant_id = public.get_current_tenant()
    and (
      public.has_role(auth.uid(), 'admin'::public.app_role)
      or public.check_permission_item('invoices.delete_line')
      or public.check_section_permission(auth.uid(), 'invoices', 'delete')
    )
  );

-- 2) rate_limit_config: الكتابة لأدمن المنصة فقط
drop policy if exists "Admins can manage rate limit config" on public.rate_limit_config;
drop policy if exists "platform admins manage rate limit config" on public.rate_limit_config;

create policy "platform admins manage rate limit config" on public.rate_limit_config
  for all
  to authenticated
  using (public.is_platform_admin())
  with check (public.is_platform_admin());

commit;

-- بوابة تحقق: مفيش سياسة permissive على invoice_items DELETE بلا بوابة صلاحية
do $$
declare _bad int;
begin
  select count(*) into _bad
  from pg_policies
  where schemaname = 'public' and tablename = 'invoice_items' and cmd = 'DELETE'
    and permissive = 'PERMISSIVE'
    and coalesce(qual,'') !~ 'check_section_permission|check_permission_item';
  if _bad > 0 then
    raise exception 'W2-04 فشل التحقق: % سياسة permissive على invoice_items DELETE بلا بوابة صلاحية', _bad;
  end if;

  select count(*) into _bad
  from pg_policies
  where schemaname = 'public' and tablename = 'rate_limit_config' and permissive = 'PERMISSIVE'
    and cmd <> 'SELECT'
    and coalesce(qual,'') !~ 'is_platform_admin';
  if _bad > 0 then
    raise exception 'W2-04 فشل التحقق: % سياسة كتابة على rate_limit_config بلا بوابة منصة', _bad;
  end if;
end $$;
