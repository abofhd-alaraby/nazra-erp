-- 20261209144000_cash_movement_from_expense_approval.sql | sha256 of lines 2..N = abd5569b43c12ab13e08391be78719749348f1900f7e637cad588abfeed1af40
--
-- package-cash-movement-from-expense-approval-20261209.sql
-- ONE TRANSACTION. Not run on the published database. Not pushed, not merged.
--
-- WHAT THIS FILE DOES - two objects that belong together, in this order.
--
--   1  public.sync_expense_cash_movement() - trigger on public.expenses,
--        AFTER UPDATE OF status, both directions:
--        a) an expense BECOMES 'approved' and has a register_id -> exactly one
--           cash_transactions row: transaction_type 'expense', amount POSITIVE
--           (cash_transactions_amount_check requires > 0; the existing trigger
--           cash_transaction_set_balance_after signs it by type), reference_type 'expense',
--           reference_id = the expense id. The drawer row is locked FOR UPDATE first.
--        b) an expense LEAVES 'approved' -> that same row is removed, so the drawer balance
--           goes back exactly to where it was and a later re-approval writes one row again.
--        Remove-not-reverse, and why: one row per approved expense keeps the unique reference
--        index meaningful in both directions; a reversal row would need a second key and would
--        pile up a row per approve/reject cycle. The status history stays in the existing audit
--        triggers on expenses (log_activity, track_changes) and the GL journal is a separate
--        idempotent record keyed by source.
--        NOTE: public.expenses has CHECK status IN ('pending','approved','rejected'), so
--        "leaving approved" can only be 'rejected' today. There is no draft state to return to.
--
--   2  public.pin_cash_register_balance() - trigger on public.cash_registers, BEFORE UPDATE.
--        Any write to current_balance is ignored and the value is recomputed from
--        opening_balance + the signed sum of that register's cash_transactions, so no code -
--        edge function or otherwise - can leave the stored balance different from the
--        movements behind it. It sets NEW.current_balance and writes nothing itself, so it
--        does not recurse and it does not fight the existing zzz_recompute_cash_balance trigger
--        (which recomputes the same number after a movement is inserted).
--        NOT COVERED: INSERT of a new register is not pinned (only UPDATE).
--
--   3  a partial unique index on cash_transactions (reference_type, reference_id)
--        WHERE reference_type = 'expense'. A second movement for the same expense is refused,
--        which is what keeps a repaired edge function from double-counting later.
--
-- No existing object is replaced and nothing is granted to anon or authenticated.
--
-- NOT COVERED, and not claimed: the edge function approve-expense still writes
-- cash_registers.current_balance by hand and still sends transaction_type 'withdrawal' with a
-- negative amount; that insert keeps failing and the edge still ignores the failure, so the
-- approval still returns success. Object 2 only stops that hand-write from corrupting the
-- number. The edge itself is a repo change, not a database change.

BEGIN;

CREATE UNIQUE INDEX IF NOT EXISTS ux_cash_transactions_expense_reference
  ON public.cash_transactions (reference_type, reference_id)
  WHERE reference_type = 'expense';

CREATE OR REPLACE FUNCTION public.sync_expense_cash_movement()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF NEW.status = 'approved' AND OLD.status IS DISTINCT FROM 'approved' THEN
    IF NEW.register_id IS NOT NULL THEN
      PERFORM 1 FROM public.cash_registers r WHERE r.id = NEW.register_id FOR UPDATE;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'CASH_REGISTER_NOT_FOUND' USING ERRCODE = 'P0002';
      END IF;
      INSERT INTO public.cash_transactions (
        tenant_id, register_id, transaction_type, amount, balance_after,
        reference_type, reference_id, description, created_by, transaction_number
      ) VALUES (
        NEW.tenant_id, NEW.register_id, 'expense', NEW.amount, 0,
        'expense', NEW.id,
        'مصروف: ' || COALESCE(NEW.description, NEW.expense_number), NEW.approved_by,
        'TXN-' || to_char(clock_timestamp(),'YYYYMMDDHH24MISSMS') || '-' || substr(replace(gen_random_uuid()::text,'-',''),1,6)
      );
    END IF;
  ELSIF OLD.status = 'approved' AND NEW.status IS DISTINCT FROM 'approved' THEN
    DELETE FROM public.cash_transactions t
     WHERE t.reference_type = 'expense' AND t.reference_id = NEW.id;
  END IF;
  RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public.pin_cash_register_balance()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_sum numeric;
BEGIN
  SELECT COALESCE(SUM(CASE
                        WHEN t.transaction_type IN ('income','transfer_in')  THEN  t.amount
                        WHEN t.transaction_type IN ('expense','transfer_out') THEN -t.amount
                        ELSE 0
                      END), 0)
    INTO v_sum
    FROM public.cash_transactions t
   WHERE t.register_id = NEW.id;
  NEW.current_balance := ROUND(COALESCE(NEW.opening_balance, 0) + v_sum, 2);
  RETURN NEW;
END;
$function$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger
                  WHERE tgrelid = 'public.expenses'::regclass
                    AND tgname = 'trg_sync_expense_cash_movement') THEN
    EXECUTE 'CREATE TRIGGER trg_sync_expense_cash_movement AFTER UPDATE OF status ON public.expenses FOR EACH ROW EXECUTE FUNCTION public.sync_expense_cash_movement()';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger
                  WHERE tgrelid = 'public.cash_registers'::regclass
                    AND tgname = 'trg_pin_cash_register_balance') THEN
    EXECUTE 'CREATE TRIGGER trg_pin_cash_register_balance BEFORE UPDATE ON public.cash_registers FOR EACH ROW EXECUTE FUNCTION public.pin_cash_register_balance()';
  END IF;
END $$;

COMMIT;
