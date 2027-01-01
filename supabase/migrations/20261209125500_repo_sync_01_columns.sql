-- 20261209125500_repo_sync_01_columns.sql · sha256(lines 2..N) = 3034c4a38fe7e5d2d689b1597d10ec11c94eb86e04fb8dc30fd10da2d49e9dd8
-- repo_sync 01/05 — الأعمدة الناقصة في الريبو (٥ أعمدة في جدولين).
-- المصدر: كتالوج المنشورة (pg_attribute + pg_attrdef). النوع والنولّابيليتي والافتراضي حرفي.
-- invoices.approval_source لازم قبل تريجر trg_guard_invoice_self_approval (بيذكرها في UPDATE OF).
-- idempotent: ADD COLUMN IF NOT EXISTS → no-op على قاعدة فيها الأعمدة.

BEGIN;

ALTER TABLE public.custom_roles ADD COLUMN IF NOT EXISTS base_role app_role;
ALTER TABLE public.invoices ADD COLUMN IF NOT EXISTS approval_source text;
ALTER TABLE public.invoices ADD COLUMN IF NOT EXISTS reference_number text;
ALTER TABLE public.invoices ADD COLUMN IF NOT EXISTS sales_rep text;
ALTER TABLE public.invoices ADD COLUMN IF NOT EXISTS warehouse_id uuid;

COMMIT;
