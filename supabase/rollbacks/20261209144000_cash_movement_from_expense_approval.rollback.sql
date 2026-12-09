-- Rollback for 20261209144000_cash_movement_from_expense_approval.sql | sha256 of lines 2..N = 72bcac6cbbc09a0d3424a5f0e58dc32b205de9d10fb0f37bcc2f7391e5dc2f72
--
-- rollback-cash-movement-from-expense-approval-20261209.sql
-- Reverts the package above: both triggers, both functions and the partial unique index.
-- One transaction.

BEGIN;

DROP TRIGGER IF EXISTS trg_sync_expense_cash_movement ON public.expenses;
DROP TRIGGER IF EXISTS trg_pin_cash_register_balance ON public.cash_registers;
DROP FUNCTION IF EXISTS public.sync_expense_cash_movement();
DROP FUNCTION IF EXISTS public.pin_cash_register_balance();
DROP INDEX IF EXISTS public.ux_cash_transactions_expense_reference;

COMMIT;
