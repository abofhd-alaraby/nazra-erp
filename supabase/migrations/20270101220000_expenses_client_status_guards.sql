-- 20270101220000_expenses_client_status_guards.sql
-- Codifies the client-side status guards in a fresh-install migration.
-- The repository snapshot lacked the two live-reported triggers, leaving the
-- client able to approve its own expense through direct table writes.
-- The 20270101220000 prefix is the next checked, collision-free value after
-- the required 20270101200000 threshold; no version in main uses this ID.

BEGIN;

CREATE OR REPLACE FUNCTION public.block_client_expense_status_change()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
  IF current_user IN ('authenticated', 'anon')
     AND NEW.status IS DISTINCT FROM OLD.status THEN
    RAISE EXCEPTION 'EXPENSE_STATUS_CLIENT_FORBIDDEN: تغيير حالة المصروف من العميل ممنوع — استخدم approve-expense'
      USING ERRCODE = '42501';
  END IF;
  IF current_user IN ('authenticated', 'anon')
     AND (NEW.approved_by IS DISTINCT FROM OLD.approved_by
          OR NEW.rejection_reason IS DISTINCT FROM OLD.rejection_reason) THEN
    RAISE EXCEPTION 'EXPENSE_APPROVAL_FIELDS_FORBIDDEN: حقول الاعتماد بتتكتب من الاعتماد فقط'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.force_client_expense_pending()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
  -- The trusted approval functions run with their owner as current_user, so they pass through unchanged.
  IF current_user IN ('authenticated', 'anon') THEN
    NEW.status := 'pending';
    NEW.approved_by := NULL;
    NEW.rejection_reason := NULL;
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_block_client_expense_status ON public.expenses;
CREATE TRIGGER trg_block_client_expense_status
  BEFORE UPDATE ON public.expenses
  FOR EACH ROW EXECUTE FUNCTION public.block_client_expense_status_change();

DROP TRIGGER IF EXISTS trg_force_client_expense_pending ON public.expenses;
CREATE TRIGGER trg_force_client_expense_pending
  BEFORE INSERT ON public.expenses
  FOR EACH ROW EXECUTE FUNCTION public.force_client_expense_pending();

-- These trigger-only functions do not need to be callable by API roles.
-- PostgreSQL grants EXECUTE to PUBLIC on new functions unless revoked.
REVOKE ALL PRIVILEGES ON FUNCTION public.block_client_expense_status_change()
  FROM PUBLIC, anon, authenticated;
REVOKE ALL PRIVILEGES ON FUNCTION public.force_client_expense_pending()
  FROM PUBLIC, anon, authenticated;

COMMIT;
