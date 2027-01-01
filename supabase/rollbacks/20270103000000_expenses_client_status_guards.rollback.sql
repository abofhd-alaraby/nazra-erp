-- rollback for 20270103000000_expenses_client_status_guards.sql
-- Removes only these two trigger bindings. Function bodies and their grants are
-- owned by the payment family-four catalog-sync migration and are left intact.
-- A pre-existing trigger binding with either name is not restored by this rollback.
-- Run only with scripts/deploy/apply_rollback.sh; the file wrapper owns the transaction.
-- Do not use psql --single-transaction for this wrapped rollback.

BEGIN;

DROP TRIGGER IF EXISTS trg_block_client_expense_status ON public.expenses;
DROP TRIGGER IF EXISTS trg_force_client_expense_pending ON public.expenses;

COMMIT;
