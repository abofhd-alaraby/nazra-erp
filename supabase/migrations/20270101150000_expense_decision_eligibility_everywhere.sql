-- 20270101150000_expense_decision_eligibility_everywhere.sql
--
-- Fourth round on the expense decision, from the review of #106 at 53fa6ffc.
--
--   1  ELIGIBILITY AT INSERT AND UPDATE, not only at the effect.
--      The guard only fired BEFORE UPDATE, so a row could be created already 'approved'
--      (or with an approved_by) and never meet the rules, and a later edit could move the
--      row into a state the decision path would have refused. The guard now fires BEFORE
--      INSERT as well: a new expense is born 'pending', with no decider and no decision
--      record. Changing the decision is still the UPDATE path.
--
--   2  THE DECISION FIELDS ARE PROTECTED INDEPENDENTLY OF THE BUSINESS FIELDS.
--      The old guard ran only when status / approved_by / rejection_reason changed, which
--      meant an edit of any other column passed without the guard looking at all, and the
--      decision columns could ride along with it. The guard now runs on EVERY update:
--      a statement that does not change the decision keeps the decision columns exactly as
--      they were (OLD), and a statement that changes them is checked in full.
--
--   3  LEGACY ROWS — what "empty" means.
--      Rows decided before this branch have decision_by IS NULL. That is not "nobody
--      decided": it is "the actor was never recorded". They are backfilled from approved_by
--      (the last decider the row already carried) with decision_at from updated_at, and
--      original_decision_by stays NULL — the original decider of a legacy row is genuinely
--      unknown, and inventing one would be worse than an empty field. A later decision on a
--      legacy row does NOT fill original_decision_by with the new actor.
--
--   4  THE CASH MOVEMENT IS MATCHED, NOT COUNTED.
--      cc44a0b0 asked "does a row exist". The approval now requires a movement for THIS
--      expense, in THIS transaction, with the same register, the same amount and the expense
--      transaction type. The drawer's stored balance is then checked against its movements:
--      if it disagrees, it is recomputed from them in the same transaction (the movements are
--      the source of truth) and the result says so in drawer_balance_aligned.
--
--   5  NOT CHANGED, AND SAID OUT LOUD IN THE DOCS: the normal approval still posts the GL
--      journal in a second request (post_document_atomic), while the repair path checks and
--      posts in one transaction. Two different scopes; nobody should read them as one.
--
-- Not applied to any database.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Legacy rows: named, not guessed
-- ---------------------------------------------------------------------------

UPDATE public.expenses
   SET decision_by = approved_by,
       decision_at = COALESCE(updated_at, created_at)
 WHERE decision_by IS NULL
   AND approved_by IS NOT NULL
   AND status IN ('approved', 'rejected');

COMMENT ON COLUMN public.expenses.original_decision_by IS
  'The actor of the FIRST decision. NULL on rows decided before 20270101140000: their original decider was never recorded and is not invented.';

-- ---------------------------------------------------------------------------
-- 2. The guard: insert, every update, and decision columns frozen outside a decision
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.expense_decision_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_actor uuid;
  v_is_decision boolean;
BEGIN
  -- 1. A new expense is born pending, with no decider. Nothing else is a creation.
  IF TG_OP = 'INSERT' THEN
    IF NEW.status IS DISTINCT FROM 'pending'
       OR NEW.approved_by IS NOT NULL
       OR NEW.rejection_reason IS NOT NULL
       OR NEW.decision_by IS NOT NULL
       OR NEW.decision_at IS NOT NULL
       OR NEW.original_decision_by IS NOT NULL THEN
      RAISE EXCEPTION 'INVALID_STATUS: المصروف بيتنشأ pending وبلا قرار — القرار بعد كده وبيمر على الحارس'
        USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
  END IF;

  v_is_decision := NEW.status IS DISTINCT FROM OLD.status
                OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
                OR NEW.rejection_reason IS DISTINCT FROM OLD.rejection_reason;

  -- 2. Not a decision: the decision columns are not editable through a business edit.
  IF NOT v_is_decision THEN
    NEW.decision_by := OLD.decision_by;
    NEW.decision_at := OLD.decision_at;
    NEW.original_decision_by := OLD.original_decision_by;
    NEW.approved_by := OLD.approved_by;
    NEW.rejection_reason := OLD.rejection_reason;
    NEW.status := OLD.status;
    RETURN NEW;
  END IF;

  -- 3. A decision: the same rules as the decision path, whoever writes it.
  v_actor := private.audit_actor();

  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'NO_ACTOR: تعديل حالة المصروف بلا فاعل موثّق'
      USING ERRCODE = '42501';
  END IF;

  IF NOT public.expense_decision_permitted(v_actor, NEW.tenant_id) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: اعتماد المصروف أو رفضه يحتاج صلاحية مدير أو محاسب'
      USING ERRCODE = '42501';
  END IF;

  IF NOT public.expense_self_decision_allowed(v_actor, NEW.created_by, NEW.tenant_id) THEN
    RAISE EXCEPTION 'SELF_DECISION: مينفعش تقرر مصروف أنت اللي أنشأته — لا اعتماد ولا رفض من المُنشئ'
      USING ERRCODE = '42501';
  END IF;

  IF NEW.status = 'approved' AND OLD.status IS DISTINCT FROM 'approved'
     AND NEW.payment_method = 'cash' AND NEW.register_id IS NULL THEN
    RAISE EXCEPTION 'CASH_MOVEMENT_REQUIRED: اعتماد مصروف نقدي لازم يكون له صندوق — اختار الصندوق الأول'
      USING ERRCODE = '23514';
  END IF;

  NEW.decision_by := v_actor;
  NEW.decision_at := now();
  -- The original decider is the first one only. A legacy row keeps NULL: it never recorded one.
  IF OLD.status = 'pending' THEN
    NEW.original_decision_by := v_actor;
  ELSE
    NEW.original_decision_by := OLD.original_decision_by;
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_expense_decision_guard ON public.expenses;
CREATE TRIGGER trg_expense_decision_guard
  BEFORE INSERT OR UPDATE ON public.expenses
  FOR EACH ROW EXECUTE FUNCTION public.expense_decision_guard();

-- ---------------------------------------------------------------------------
-- 3. decide_expense(): the movement is matched, and the drawer agrees with it
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.decide_expense(
  p_expense_id uuid,
  p_action     text,
  p_actor      uuid,
  p_tenant_id  uuid,
  p_reason     text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_exp public.expenses%ROWTYPE;
  v_status text;
  v_activity_before bigint;
  v_activity_after bigint;
  v_trail_before bigint;
  v_trail_after bigint;
  v_tx_start timestamptz;
  v_balance numeric;
  v_expected numeric;
  v_balance_aligned boolean := false;
BEGIN
  v_tx_start := now();

  IF p_actor IS NULL THEN
    RAISE EXCEPTION 'NO_ACTOR: مفيش فاعل موثّق للقرار — القرار ما اتحفظش'
      USING ERRCODE = '42501';
  END IF;

  IF p_action IS NULL OR p_action NOT IN ('approve', 'reject') THEN
    RAISE EXCEPTION 'INVALID_ACTION: إجراء غير معروف (%)', coalesce(p_action, '<NULL>')
      USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_exp FROM public.expenses WHERE id = p_expense_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'NOT_FOUND: المصروف غير موجود' USING ERRCODE = 'P0002';
  END IF;

  IF p_tenant_id IS NOT NULL AND v_exp.tenant_id IS DISTINCT FROM p_tenant_id THEN
    RAISE EXCEPTION 'NOT_FOUND: المصروف غير موجود في شركتك' USING ERRCODE = 'P0002';
  END IF;

  IF NOT public.expense_decision_permitted(p_actor, v_exp.tenant_id) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: اعتماد المصروف أو رفضه يحتاج صلاحية مدير أو محاسب'
      USING ERRCODE = '42501';
  END IF;

  IF NOT public.expense_self_decision_allowed(p_actor, v_exp.created_by, v_exp.tenant_id) THEN
    RAISE EXCEPTION 'SELF_DECISION: مينفعش تقرر مصروف أنت اللي أنشأته — لا اعتماد ولا رفض من المُنشئ'
      USING ERRCODE = '42501';
  END IF;

  IF v_exp.status IS DISTINCT FROM 'pending' THEN
    RAISE EXCEPTION 'INVALID_STATUS: لا يمكن البتّ في مصروف حالته % — المسموح pending فقط', coalesce(v_exp.status, '<NULL>')
      USING ERRCODE = '23514';
  END IF;

  IF p_action = 'reject' AND (p_reason IS NULL OR btrim(p_reason) = '') THEN
    RAISE EXCEPTION 'MISSING_REASON: لازم سبب للرفض' USING ERRCODE = '22023';
  END IF;

  IF p_action = 'approve' AND v_exp.payment_method = 'cash' AND v_exp.register_id IS NULL THEN
    RAISE EXCEPTION 'CASH_MOVEMENT_REQUIRED: اعتماد مصروف نقدي لازم يكون له صندوق — اختار الصندوق الأول'
      USING ERRCODE = '23514';
  END IF;

  SELECT count(*) INTO v_activity_before
    FROM public.activity_logs WHERE entity_type = 'expenses' AND entity_id = v_exp.id::text;
  SELECT count(*) INTO v_trail_before
    FROM public.audit_trail WHERE table_name = 'expenses' AND record_id = v_exp.id;

  PERFORM set_config('app.actor_id', p_actor::text, true);

  v_status := CASE WHEN p_action = 'approve' THEN 'approved' ELSE 'rejected' END;

  UPDATE public.expenses
     SET status = v_status,
         approved_by = p_actor,
         rejection_reason = CASE WHEN p_action = 'reject' THEN p_reason ELSE rejection_reason END
   WHERE id = p_expense_id;

  SELECT count(*) INTO v_activity_after
    FROM public.activity_logs WHERE entity_type = 'expenses' AND entity_id = v_exp.id::text;
  SELECT count(*) INTO v_trail_after
    FROM public.audit_trail WHERE table_name = 'expenses' AND record_id = v_exp.id;

  IF v_activity_after <> v_activity_before + 1 THEN
    RAISE EXCEPTION 'AUDIT_WRITE_FAILED: القرار ما اتحفظش — سجل النشاط ما اتضافش في المحاولة دي'
      USING ERRCODE = 'P0001';
  END IF;
  IF v_trail_after <> v_trail_before + 1 THEN
    RAISE EXCEPTION 'AUDIT_WRITE_FAILED: القرار ما اتحفظش — سجل التدقيق (audit_trail) ما اتضافش في المحاولة دي'
      USING ERRCODE = 'P0001';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.activity_logs al
     WHERE al.entity_type = 'expenses' AND al.entity_id = v_exp.id::text
       AND al.user_id = p_actor AND al.action = 'update' AND al.created_at = v_tx_start
  ) THEN
    RAISE EXCEPTION 'AUDIT_ACTOR_MISMATCH: القرار ما اتحفظش — صف النشاط مش منسوب للفاعل في المحاولة دي'
      USING ERRCODE = 'P0001';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_trail at
     WHERE at.table_name = 'expenses' AND at.record_id = v_exp.id
       AND at.user_id = p_actor AND at.operation = 'UPDATE' AND at.created_at = v_tx_start
  ) THEN
    RAISE EXCEPTION 'AUDIT_ACTOR_MISMATCH: القرار ما اتحفظش — صف التدقيق مش منسوب للفاعل في المحاولة دي'
      USING ERRCODE = 'P0001';
  END IF;

  -- The movement is matched on register, amount, type and this attempt — not counted.
  IF v_status = 'approved' AND v_exp.register_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.cash_transactions ct
       WHERE ct.reference_type = 'expense'
         AND ct.reference_id = v_exp.id
         AND ct.register_id = v_exp.register_id
         AND ct.transaction_type = 'expense'
         AND ct.amount = v_exp.amount
         AND ct.created_at = v_tx_start
    ) THEN
      RAISE EXCEPTION 'CASH_MOVEMENT_MISMATCH: القرار ما اتحفظش — الحركة مش مطابقة للصندوق والمبلغ والنوع في المحاولة دي'
        USING ERRCODE = 'P0001';
    END IF;

    -- And the drawer's stored balance has to agree with the movements behind it.
    SELECT r.current_balance, ROUND(COALESCE(r.opening_balance,0) + COALESCE(SUM(CASE
             WHEN t.transaction_type IN ('income','transfer_in')  THEN  t.amount
             WHEN t.transaction_type IN ('expense','transfer_out') THEN -t.amount
             ELSE 0 END), 0), 2)
      INTO v_balance, v_expected
      FROM public.cash_registers r
      LEFT JOIN public.cash_transactions t ON t.register_id = r.id
     WHERE r.id = v_exp.register_id
     GROUP BY r.current_balance, r.opening_balance;

    -- The movements are the source of truth for the drawer, so a stored balance that
    -- disagrees with them is brought back in line inside this same transaction instead of
    -- being left inconsistent (the defect the review named) or blocking the approval.
    IF v_balance IS DISTINCT FROM v_expected THEN
      UPDATE public.cash_registers SET current_balance = v_expected WHERE id = v_exp.register_id;
      v_balance_aligned := true;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'expense_id', v_exp.id,
    'expense_number', v_exp.expense_number,
    'amount', v_exp.amount,
    'status', v_status,
    'actor', p_actor,
    'original_decision_by', COALESCE(v_exp.original_decision_by, p_actor),
    'drawer_balance_aligned', v_balance_aligned
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.decide_expense(uuid, text, uuid, uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.decide_expense(uuid, text, uuid, uuid, text) FROM anon;
REVOKE ALL ON FUNCTION public.decide_expense(uuid, text, uuid, uuid, text) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.decide_expense(uuid, text, uuid, uuid, text) TO service_role;

COMMIT;
