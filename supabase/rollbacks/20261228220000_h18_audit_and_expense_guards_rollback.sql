-- رجوع الحزمة H18 — حذف حراس سجلات التدقيق وحراس المصاريف
--
-- تحذير: على المنشورة ده **بيرجّع سجل التدقيق قابل للتعديل والحذف والتفريغ**، وبيشيل تعمية
-- الحقول الحساسة، وبيسمح للعميل يغيّر حالة المصروف. الحزمة كانت CREATE OR REPLACE/IF NOT EXISTS
-- لعناصر موجودة، فالحذف مش رجوع لحالة سابقة، ده إزالة حماية.
-- استخدمه على قاعدة مبنية من الريبو للتحقق من إن الحزمة هي اللي بتضيف الحماية.
-- مفيش بيانات بتضيع: الدوال مابتخزّنش صفوف.

DO $$ BEGIN
  RAISE NOTICE 'H18 rollback | db=% | user=%', current_database(), current_user;
END $$;

DROP TRIGGER IF EXISTS trg_force_client_expense_pending ON public.expenses;
DROP TRIGGER IF EXISTS trg_block_client_expense_status ON public.expenses;
DROP TRIGGER IF EXISTS audit_trail_redact ON public.audit_trail;
DROP TRIGGER IF EXISTS audit_trail_no_truncate ON public.audit_trail;
DROP TRIGGER IF EXISTS audit_trail_no_delete ON public.audit_trail;
DROP TRIGGER IF EXISTS audit_trail_no_update ON public.audit_trail;
DROP TRIGGER IF EXISTS activity_logs_redact ON public.activity_logs;
DROP TRIGGER IF EXISTS activity_logs_no_truncate ON public.activity_logs;
DROP TRIGGER IF EXISTS activity_logs_no_delete ON public.activity_logs;
DROP TRIGGER IF EXISTS activity_logs_no_update ON public.activity_logs;
DROP FUNCTION IF EXISTS public.force_client_expense_pending();
DROP FUNCTION IF EXISTS public.block_client_expense_status_change();
DROP FUNCTION IF EXISTS public.audit_trail_append_only();
DROP FUNCTION IF EXISTS public.activity_logs_append_only();
DROP FUNCTION IF EXISTS public.backfill_activity_logs_redaction();
DROP FUNCTION IF EXISTS public.run_activity_logs_retention(p_tenant uuid, p_retention_days integer DEFAULT 365, p_batch integer DEFAULT 5000);
DROP FUNCTION IF EXISTS public.purge_orphan_activity_logs(p_retention_days integer DEFAULT 365, p_batch integer DEFAULT 5000);
DROP FUNCTION IF EXISTS public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer DEFAULT 365, p_batch integer DEFAULT 5000);
DROP FUNCTION IF EXISTS public.activity_logs_retention_allowed();
DROP FUNCTION IF EXISTS public.audit_trail_redact();
DROP FUNCTION IF EXISTS public.activity_logs_redact();
DROP FUNCTION IF EXISTS public.audit_redact_row(p_row jsonb);
DROP FUNCTION IF EXISTS public.activity_logs_redact_row(p_row jsonb);
DROP FUNCTION IF EXISTS public.audit_sensitive_keys();
DROP FUNCTION IF EXISTS public.audit_masked_keys();
DROP FUNCTION IF EXISTS public.activity_logs_sensitive_keys();
DROP FUNCTION IF EXISTS public.activity_logs_secret_keys();
DROP FUNCTION IF EXISTS public.activity_logs_identifying_keys();

DO $$
DECLARE
  v_left int;
  v_trg int;
BEGIN
  SELECT count(*) INTO v_left FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname IN ('activity_logs_identifying_keys', 'activity_logs_secret_keys', 'activity_logs_sensitive_keys', 'audit_masked_keys', 'audit_sensitive_keys', 'activity_logs_redact_row', 'audit_redact_row', 'activity_logs_redact', 'audit_trail_redact', 'activity_logs_retention_allowed', 'purge_old_activity_logs', 'purge_orphan_activity_logs', 'run_activity_logs_retention', 'backfill_activity_logs_redaction', 'activity_logs_append_only', 'audit_trail_append_only', 'block_client_expense_status_change', 'force_client_expense_pending');
  SELECT count(*) INTO v_trg FROM pg_trigger
   WHERE tgname IN ('activity_logs_no_update', 'activity_logs_no_delete', 'activity_logs_no_truncate', 'activity_logs_redact', 'audit_trail_no_update', 'audit_trail_no_delete', 'audit_trail_no_truncate', 'audit_trail_redact', 'trg_block_client_expense_status', 'trg_force_client_expense_pending') AND NOT tgisinternal;
  IF v_left <> 0 OR v_trg <> 0 THEN
    RAISE EXCEPTION 'H18 ROLLBACK FAILED: دوال=% تريجرات=%', v_left, v_trg;
  END IF;
  RAISE NOTICE 'H18 ROLLBACK VERIFY | functions_left=0 triggers_left=0';
END $$;
