-- rollback for 20270101220000_expenses_client_status_guards.sql
-- Removes the client expense status triggers and their private trigger functions.

BEGIN;

DROP TRIGGER IF EXISTS trg_block_client_expense_status ON public.expenses;
DROP TRIGGER IF EXISTS trg_force_client_expense_pending ON public.expenses;

DROP FUNCTION IF EXISTS public.block_client_expense_status_change();
DROP FUNCTION IF EXISTS public.force_client_expense_pending();

COMMIT;
