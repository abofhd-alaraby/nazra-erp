-- rollback for 20270101220000_expenses_client_status_guards.sql
-- Removes only these two trigger bindings and their functions.
-- It does not restore any pre-existing function bodies or privilege grants.
-- Run only with scripts/deploy/apply_rollback.sh; the file wrapper owns the transaction. Do not use psql --single-transaction.
-- This rollback is not a tested replacement path for an existing deployment.

BEGIN;


DROP TRIGGER IF EXISTS trg_block_client_expense_status ON public.expenses;
DROP TRIGGER IF EXISTS trg_force_client_expense_pending ON public.expenses;

DROP FUNCTION IF EXISTS public.block_client_expense_status_change();
DROP FUNCTION IF EXISTS public.force_client_expense_pending();
COMMIT;
