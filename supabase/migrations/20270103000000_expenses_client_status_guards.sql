-- 20270103000000_expenses_client_status_guards.sql
-- This migration binds the two client-expense status triggers only. It deliberately
-- does not define or replace either trigger function and does not change grants.
-- Function bodies are owned by the payment family-four catalog-sync migration.
-- The function sync must be applied first. Direct CREATE TRIGGER statements below
-- fail with PostgreSQL's missing-function error if either dependency is absent.
-- The migration route runs each file in its own psql --single-transaction with
-- ON_ERROR_STOP. CI's supabase db reset is local validation, not a published deploy.
-- These bindings do not add a status-transition policy or prove consistent financial
-- effects across every write path; those are outside this migration's scope.

DROP TRIGGER IF EXISTS trg_block_client_expense_status ON public.expenses;
CREATE TRIGGER trg_block_client_expense_status
  BEFORE UPDATE ON public.expenses
  FOR EACH ROW EXECUTE FUNCTION public.block_client_expense_status_change();

DROP TRIGGER IF EXISTS trg_force_client_expense_pending ON public.expenses;
CREATE TRIGGER trg_force_client_expense_pending
  BEFORE INSERT ON public.expenses
  FOR EACH ROW EXECUTE FUNCTION public.force_client_expense_pending();

DO $verify_expense_status_triggers$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_trigger AS trigger_row
    JOIN pg_class AS table_row ON table_row.oid = trigger_row.tgrelid
    JOIN pg_namespace AS schema_row ON schema_row.oid = table_row.relnamespace
    WHERE schema_row.nspname = 'public'
      AND table_row.relname = 'expenses'
      AND trigger_row.tgname = 'trg_block_client_expense_status'
      AND trigger_row.tgfoid = 'public.block_client_expense_status_change()'::regprocedure
      AND trigger_row.tgenabled IN ('O', 'A')
      AND NOT trigger_row.tgisinternal
  ) THEN
    RAISE EXCEPTION 'Post-check failed: trg_block_client_expense_status is missing, misbound, or disabled';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_trigger AS trigger_row
    JOIN pg_class AS table_row ON table_row.oid = trigger_row.tgrelid
    JOIN pg_namespace AS schema_row ON schema_row.oid = table_row.relnamespace
    WHERE schema_row.nspname = 'public'
      AND table_row.relname = 'expenses'
      AND trigger_row.tgname = 'trg_force_client_expense_pending'
      AND trigger_row.tgfoid = 'public.force_client_expense_pending()'::regprocedure
      AND trigger_row.tgenabled IN ('O', 'A')
      AND NOT trigger_row.tgisinternal
  ) THEN
    RAISE EXCEPTION 'Post-check failed: trg_force_client_expense_pending is missing, misbound, or disabled';
  END IF;
END;
$verify_expense_status_triggers$;
