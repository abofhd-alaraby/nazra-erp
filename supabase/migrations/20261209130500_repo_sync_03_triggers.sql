-- 20261209130500_repo_sync_03_triggers.sql · sha256(lines 2..N) = 9eb5ad5ab0469ce02aebe5ec131154aa94e2d6c5a739d93a7e56689820624db2
-- repo_sync 03/05 — التريجرات الناقصة (٧) + توسيع تريجرين لتعريف المنشورة.
-- النص من pg_get_triggerdef على المنشورة، حرفي، بلا إعادة كتابة.
-- الـ١١ zz_doc_number_* موجودة في البناء من SQL ديناميكي — مش ناقصة.
-- idempotent: الـ٧ ملفوفين في DO بشرط NOT EXISTS (واحد منهم CONSTRAINT TRIGGER
--   و CREATE OR REPLACE مش مدعوم عليه: "CREATE OR REPLACE CONSTRAINT TRIGGER is not supported").
--   والاتنين المتوسّعين بـCREATE OR REPLACE TRIGGER (توسيع UPDATE OF بـapproval_status).
-- صفر DROP في الملف ده.

BEGIN;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_reset_approval_on_item_change' AND tgrelid = 'public.invoice_items'::regclass) THEN
    EXECUTE $q$CREATE TRIGGER trg_reset_approval_on_item_change AFTER INSERT OR DELETE OR UPDATE ON public.invoice_items FOR EACH ROW EXECUTE FUNCTION reset_approval_on_invoice_item_change()$q$;
  END IF;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_guard_invoice_self_approval' AND tgrelid = 'public.invoices'::regclass) THEN
    EXECUTE $q$CREATE TRIGGER trg_guard_invoice_self_approval BEFORE UPDATE OF approval_status, approved_by, approved_at, approval_source ON public.invoices FOR EACH ROW EXECUTE FUNCTION guard_invoice_self_approval()$q$;
  END IF;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_require_invoice_journal' AND tgrelid = 'public.invoices'::regclass) THEN
    EXECUTE $q$CREATE CONSTRAINT TRIGGER trg_require_invoice_journal AFTER INSERT OR UPDATE OF approval_status ON public.invoices DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION require_invoice_journal()$q$;
  END IF;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_reset_approval_on_edit' AND tgrelid = 'public.invoices'::regclass) THEN
    EXECUTE $q$CREATE TRIGGER trg_reset_approval_on_edit BEFORE UPDATE ON public.invoices FOR EACH ROW EXECUTE FUNCTION reset_approval_on_invoice_edit()$q$;
  END IF;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_sync_invoice_status' AND tgrelid = 'public.invoices'::regclass) THEN
    EXECUTE $q$CREATE TRIGGER trg_sync_invoice_status BEFORE INSERT OR UPDATE ON public.invoices FOR EACH ROW EXECUTE FUNCTION sync_invoice_status()$q$;
  END IF;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_touch_user_limit_overrides' AND tgrelid = 'public.user_limit_overrides'::regclass) THEN
    EXECUTE $q$CREATE TRIGGER trg_touch_user_limit_overrides BEFORE UPDATE ON public.user_limit_overrides FOR EACH ROW EXECUTE FUNCTION touch_user_limit_overrides()$q$;
  END IF;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_guard_user_roles_custom_role' AND tgrelid = 'public.user_roles'::regclass) THEN
    EXECUTE $q$CREATE TRIGGER trg_guard_user_roles_custom_role BEFORE INSERT OR UPDATE ON public.user_roles FOR EACH ROW EXECUTE FUNCTION guard_user_roles_custom_role()$q$;
  END IF;
END $$;

CREATE OR REPLACE TRIGGER zzz_lock_customer_invoices BEFORE INSERT OR DELETE OR UPDATE OF customer_id, total_amount, status, approval_status ON public.invoices FOR EACH ROW EXECUTE FUNCTION lock_customer_for_doc();

CREATE OR REPLACE TRIGGER zzz_sync_customer_balance_invoices AFTER INSERT OR DELETE OR UPDATE OF customer_id, total_amount, status, approval_status ON public.invoices FOR EACH ROW EXECUTE FUNCTION sync_customer_balance_from_doc();

COMMIT;
