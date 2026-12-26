-- ===================================================================================
-- HISTORICAL RECORD ONLY — DO NOT RUN.
-- سجل تاريخي فقط — لا يُشغَّل على أي قاعدة.
--
-- Executed on the published database before it was folded into the migrations.
-- مُنفَّذ على قاعدة الإنتاج في وقته. تاريخ إضافته للمستودع: 2026-12-04 (تاريخ التنفيذ على الإنتاج غير مسجَّل).
-- Measured on a clean build (280/280 migrations) on 2026-12-26: مرفوض — انحدار أمني
-- REGRESSION: grants anon USAGE on the 8 public sequences again (anon sequence grants 0 -> 8), reopening the hole that 20261210400000_revoke_anon_on_public_sequences closed
--
-- A production data repair never runs on a fresh database and never belongs in a migration.
-- الإصلاحات لا تُشغَّل على قاعدة نظيفة، ولا تدخل ملفات الترحيل. الترحيلات هي المصدر الوحيد للمخطط.
-- ===================================================================================
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO authenticated;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO service_role;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO anon;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO authenticated, service_role, anon;
