-- 20261209125000_repo_sync_00_tables.sql · sha256(lines 2..N) = d8e3e756a0cf74db642f57e8cac44cc863ffddf6aa11b168504e6afce716b3f1
-- repo_sync 00/05 — الجداول الناقصة في الريبو (جدول واحد).
-- المصدر: كتالوج المنشورة (pg_attribute + pg_constraint) — الأعمدة بترتيب attnum.
-- tenant_pdf_profiles مش محتاج: موجود في الريبو.
-- بره النطاق: RLS/السياسات/الصلاحيات على الجدول ده.
-- idempotent: CREATE TABLE IF NOT EXISTS → no-op على قاعدة فيها الجدول.

BEGIN;

CREATE TABLE IF NOT EXISTS public.user_limit_overrides (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  tenant_id uuid NOT NULL,
  user_id uuid NOT NULL,
  max_invoice_amount numeric,
  max_credit_limit numeric,
  max_discount_percentage numeric,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  created_by uuid,
  CONSTRAINT user_limit_overrides_tenant_id_user_id_key UNIQUE (tenant_id, user_id),
  CONSTRAINT user_limit_overrides_pkey PRIMARY KEY (id),
  CONSTRAINT user_limit_overrides_non_negative CHECK ((((max_invoice_amount IS NULL) OR (max_invoice_amount >= (0)::numeric)) AND ((max_credit_limit IS NULL) OR (max_credit_limit >= (0)::numeric)) AND ((max_discount_percentage IS NULL) OR ((max_discount_percentage >= (0)::numeric) AND (max_discount_percentage <= (100)::numeric)))))
);

COMMIT;
