-- 20270101220000_expenses_client_status_guards.sql
-- For a fresh migration-history application, this adds the client-status guard.
-- Applying it over existing objects uses CREATE OR REPLACE and named-trigger
-- replacement; prior definitions/grants are not preserved, and that path is
-- unverified. The current state of any published database has not been checked.
-- Scope limits: no transition policy, actor-identity validation, complete
-- decision-field coverage, or financial-effect consistency across write paths.
-- 20270101210000 is reserved by a concurrent change; this uses the next checked
-- number after the required 20270101200000 threshold.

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
