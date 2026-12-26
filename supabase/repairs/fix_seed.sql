-- ===================================================================================
-- HISTORICAL RECORD ONLY — DO NOT RUN.
-- سجل تاريخي فقط — لا يُشغَّل على أي قاعدة.
--
-- Executed on the published database before it was folded into the migrations.
-- مُنفَّذ على قاعدة الإنتاج في وقته. تاريخ إضافته للمستودع: 2026-12-04 (تاريخ التنفيذ على الإنتاج غير مسجَّل).
-- Measured on a clean build (280/280 migrations) on 2026-12-26: غير قابل للقياس محليًا
-- not measurable locally - it assigns tenant_id to seeded rows, and a clean build has no seeded rows
--
-- A production data repair never runs on a fresh database and never belongs in a migration.
-- الإصلاحات لا تُشغَّل على قاعدة نظيفة، ولا تدخل ملفات الترحيل. الترحيلات هي المصدر الوحيد للمخطط.
-- ===================================================================================
DO $$
DECLARE t uuid := 'a0000000-0000-0000-0000-000000000001';
BEGIN
  UPDATE public.chart_of_accounts SET tenant_id=t WHERE tenant_id IS NULL;
  UPDATE public.product_categories SET tenant_id=t WHERE tenant_id IS NULL;
  UPDATE public.customer_categories SET tenant_id=t WHERE tenant_id IS NULL;
  UPDATE public.system_settings SET tenant_id=t WHERE tenant_id IS NULL;
  UPDATE public.warehouses SET tenant_id=t WHERE tenant_id IS NULL;
  UPDATE public.custom_roles SET tenant_id=t WHERE tenant_id IS NULL;
  UPDATE public.fiscal_periods SET tenant_id=t WHERE tenant_id IS NULL;
  UPDATE public.company_settings SET tenant_id=t WHERE tenant_id IS NULL;
END $$;
