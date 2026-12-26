-- ===================================================================================
-- HISTORICAL RECORD ONLY — DO NOT RUN.
-- سجل تاريخي فقط — لا يُشغَّل على أي قاعدة.
--
-- Executed on the published database before it was folded into the migrations.
-- مُنفَّذ على قاعدة الإنتاج في وقته. تاريخ إضافته للمستودع: 2026-12-04 (تاريخ التنفيذ على الإنتاج غير مسجَّل).
-- Measured on a clean build (280/280 migrations) on 2026-12-26: مرفوض — مكرر ويفشل
-- FAILS on a clean build: policy poi_insert already exists (the migrations create all 12 policies)
--
-- A production data repair never runs on a fresh database and never belongs in a migration.
-- الإصلاحات لا تُشغَّل على قاعدة نظيفة، ولا تدخل ملفات الترحيل. الترحيلات هي المصدر الوحيد للمخطط.
-- ===================================================================================
CREATE POLICY poi_insert ON public.purchase_order_items FOR INSERT TO authenticated
  WITH CHECK (tenant_id = get_current_tenant() AND (has_role(auth.uid(), 'admin'::app_role) OR has_role(auth.uid(), 'warehouse'::app_role)));
CREATE POLICY poi_update ON public.purchase_order_items FOR UPDATE TO authenticated
  USING (tenant_id = get_current_tenant() AND (has_role(auth.uid(), 'admin'::app_role) OR has_role(auth.uid(), 'warehouse'::app_role)))
  WITH CHECK (tenant_id = get_current_tenant() AND (has_role(auth.uid(), 'admin'::app_role) OR has_role(auth.uid(), 'warehouse'::app_role)));
CREATE POLICY poi_delete ON public.purchase_order_items FOR DELETE TO authenticated
  USING (tenant_id = get_current_tenant() AND (has_role(auth.uid(), 'admin'::app_role) OR has_role(auth.uid(), 'warehouse'::app_role)));
