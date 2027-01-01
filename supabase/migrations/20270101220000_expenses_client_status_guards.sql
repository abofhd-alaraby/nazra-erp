-- 20270101220000_expenses_client_status_guards.sql
-- The migration route in docs/DEPLOYMENT_GUIDE.md runs one file at a time with
-- psql --single-transaction -v ON_ERROR_STOP=1 -f "$f"; psql owns this file's
-- transaction. Bare psql -f is unsupported. CI's supabase db reset is local
-- validation, not a published deployment.
-- run_package.sh is a separate hashed-package route; it records migration_log,
-- not the Supabase CLI migration ledger.
-- Existing-database replacement by CREATE OR REPLACE/named triggers is not
-- verified: prior bodies and grants are not restored, and repository contents
-- do not establish a published database's state.
-- This limited guard does not enforce allowed status transitions, actor identity,
-- every decision field, or consistent financial effects across write paths.
-- An earlier merge simulation against PR #106 was a conflict check, not a runtime
-- coexistence test. The current PR #106 head is 217d5fbc; its migration is
-- 20270101210000, while this candidate is 20270101220000.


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
  -- A SECURITY DEFINER caller runs as its function owner; this trigger only rewrites rows for client roles.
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

-- Revoking EXECUTE prevents direct API-role calls. PostgreSQL can still invoke
-- these functions through their installed triggers without caller EXECUTE.
-- Execution privileges are revoked from PUBLIC, anon, and authenticated; no
-- new explicit grants are added in this migration.
REVOKE ALL PRIVILEGES ON FUNCTION public.block_client_expense_status_change()
  FROM PUBLIC, anon, authenticated;
REVOKE ALL PRIVILEGES ON FUNCTION public.force_client_expense_pending()
  FROM PUBLIC, anon, authenticated;
