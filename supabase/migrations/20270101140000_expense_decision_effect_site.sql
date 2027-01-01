-- 20270101140000_expense_decision_effect_site.sql
--
-- Third round on the expense decision, from the review of #106 at cc44a0b0.
--
--   1  THE CHECK MUST SIT AT THE EFFECT, IN THE EFFECT'S OWN TRANSACTION.
--      cc44a0b0 checked the repair path with assert_expense_repair_allowed() in one call and
--      then posted the journal in a second one. A check that runs in an earlier transaction
--      can be skipped, and it says nothing about the state the effect actually saw. The
--      check and the posting are one function now: public.repair_expense_posting() verifies
--      the actor, the company and the self-decision rule, and calls post_document_atomic()
--      in the same transaction, so the journal cannot be written by a caller that did not
--      pass the check.
--
--   2  WHO DECIDED — and who decided FIRST.
--      approved_by is overwritten by every later decision, so "who approved this and then
--      who rejected it" was unrecoverable from the row. expenses gains decision_by (the
--      actor of the latest decision), decision_at, and original_decision_by (set once, on the
--      first decision, and never overwritten). The guard trigger fills all three on every
--      path that changes the decision, and both audit tables keep the per-attempt record.
--
--   3  A CASH EXPENSE CANNOT BE APPROVED WITHOUT ITS MOVEMENT.
--      The check in cc44a0b0 was existence-only and it was skipped when register_id was
--      NULL — so an approval with no drawer to take the money from passed. A "cash expense"
--      here is payment_method = 'cash': the money leaves a drawer, so the approval is only
--      complete when that drawer's movement exists. With no register there is nothing to
--      take it from, so the approval is refused instead of silently leaving the cash out.
--
--   4  CORRECTED CLAIM. cc44a0b0's comment said the repair path "records the actor for the
--      journal's audit rows". That was false as written: set_config(..., true) is
--      transaction-local, and the journal was written in a separate request, so nothing was
--      inherited. It is true now only because the posting moved into the same transaction as
--      the check (item 1) — and only for rows written inside that transaction.
--
-- Not applied to any database.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. The decision columns
-- ---------------------------------------------------------------------------

ALTER TABLE public.expenses ADD COLUMN IF NOT EXISTS decision_by uuid;
ALTER TABLE public.expenses ADD COLUMN IF NOT EXISTS decision_at timestamptz;
ALTER TABLE public.expenses ADD COLUMN IF NOT EXISTS original_decision_by uuid;

COMMENT ON COLUMN public.expenses.decision_by IS
  'The actor of the latest decision on this expense (approve or reject), from the verified identity.';
COMMENT ON COLUMN public.expenses.original_decision_by IS
  'The actor of the FIRST decision on this expense. Never overwritten: a later change of decision keeps the original decider.';

-- ---------------------------------------------------------------------------
-- 2. The guard: every path, plus the cash condition and the decision columns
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
  v_is_decision := NEW.status IS DISTINCT FROM OLD.status
                OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
                OR NEW.rejection_reason IS DISTINCT FROM OLD.rejection_reason;

  IF NOT v_is_decision THEN
    RETURN NEW;
  END IF;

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

  -- A cash expense that becomes approved must have a drawer behind it: the money leaves the
  -- register, and an approval with no register would leave the cash unaccounted for.
  IF NEW.status = 'approved' AND OLD.status IS DISTINCT FROM 'approved'
     AND NEW.payment_method = 'cash' AND NEW.register_id IS NULL THEN
    RAISE EXCEPTION 'CASH_MOVEMENT_REQUIRED: اعتماد مصروف نقدي لازم يكون له صندوق — اختار الصندوق الأول'
      USING ERRCODE = '23514';
  END IF;

  NEW.decision_by := v_actor;
  NEW.decision_at := now();
  NEW.original_decision_by := COALESCE(OLD.original_decision_by, v_actor);

  RETURN NEW;
END;
$function$;

-- ---------------------------------------------------------------------------
-- 3. decide_expense(): the same cash condition, refused before the write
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

  -- A cash expense is approved only when there is a drawer to take the money from.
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

  IF v_status = 'approved' AND v_exp.register_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.cash_transactions ct
       WHERE ct.reference_type = 'expense' AND ct.reference_id = v_exp.id
    ) THEN
      RAISE EXCEPTION 'CASH_MOVEMENT_MISSING: القرار ما اتحفظش — حركة النقدية ما اتكتبتش (المحفز غايب أو متعطّل)'
        USING ERRCODE = 'P0001';
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'expense_id', v_exp.id,
    'expense_number', v_exp.expense_number,
    'amount', v_exp.amount,
    'status', v_status,
    'actor', p_actor,
    'original_decision_by', COALESCE(v_exp.original_decision_by, p_actor)
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.decide_expense(uuid, text, uuid, uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.decide_expense(uuid, text, uuid, uuid, text) FROM anon;
REVOKE ALL ON FUNCTION public.decide_expense(uuid, text, uuid, uuid, text) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.decide_expense(uuid, text, uuid, uuid, text) TO service_role;

-- ---------------------------------------------------------------------------
-- 4. The repair path: check and posting in one transaction
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.repair_expense_posting(
  p_expense_id uuid,
  p_actor      uuid,
  p_tenant_id  uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_exp public.expenses%ROWTYPE;
  v_credit_key text;
  v_journal uuid;
BEGIN
  IF p_actor IS NULL THEN
    RAISE EXCEPTION 'NO_ACTOR: مفيش فاعل موثّق' USING ERRCODE = '42501';
  END IF;

  -- Locked here, so the state the check sees is the state the posting acts on.
  SELECT * INTO v_exp FROM public.expenses WHERE id = p_expense_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'NOT_FOUND: المصروف غير موجود' USING ERRCODE = 'P0002';
  END IF;
  IF p_tenant_id IS NOT NULL AND v_exp.tenant_id IS DISTINCT FROM p_tenant_id THEN
    RAISE EXCEPTION 'NOT_FOUND: المصروف غير موجود في شركتك' USING ERRCODE = 'P0002';
  END IF;
  IF NOT public.expense_decision_permitted(p_actor, v_exp.tenant_id) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: استكمال ترحيل المصروف يحتاج صلاحية مدير أو محاسب'
      USING ERRCODE = '42501';
  END IF;
  IF NOT public.expense_self_decision_allowed(p_actor, v_exp.created_by, v_exp.tenant_id) THEN
    RAISE EXCEPTION 'SELF_DECISION: مينفعش تستكمل ترحيل مصروف أنت اللي أنشأته — لا اعتماد ولا رفض من المُنشئ'
      USING ERRCODE = '42501';
  END IF;
  IF v_exp.status IS DISTINCT FROM 'approved' THEN
    RAISE EXCEPTION 'INVALID_STATUS: استكمال الترحيل للمصروف المعتمد فقط — الحالة الحالية %', coalesce(v_exp.status,'<NULL>')
      USING ERRCODE = '23514';
  END IF;

  -- Only the actor of THIS transaction. Nothing is inherited from an earlier request.
  PERFORM set_config('app.actor_id', p_actor::text, true);
  PERFORM set_config('app.writer', 'repair_expense_posting', true);

  v_credit_key := CASE WHEN v_exp.payment_method = 'cash' THEN 'CASH' ELSE 'BANK' END;

  v_journal := public.post_document_atomic(
    'expense.approved',
    'expense',
    p_expense_id,
    jsonb_build_object(
      'tenant_id', v_exp.tenant_id,
      'journal_date', v_exp.expense_date,
      'description', 'مصروف رقم ' || COALESCE(v_exp.expense_number, p_expense_id::text),
      'lines', jsonb_build_array(
        jsonb_build_object('account_code', 'EXPENSE_DEFAULT', 'side', 'debit',  'amount', COALESCE(v_exp.amount,0), 'memo', 'مصروف — ' || COALESCE(v_exp.expense_number,'')),
        jsonb_build_object('account_code', v_credit_key,     'side', 'credit', 'amount', COALESCE(v_exp.amount,0), 'memo', 'دفع مصروف — ' || COALESCE(v_exp.expense_number,''))
      )
    )
  );

  RETURN v_journal;
END;
$function$;

REVOKE ALL ON FUNCTION public.repair_expense_posting(uuid, uuid, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.repair_expense_posting(uuid, uuid, uuid) FROM anon;
REVOKE ALL ON FUNCTION public.repair_expense_posting(uuid, uuid, uuid) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.repair_expense_posting(uuid, uuid, uuid) TO service_role;

COMMENT ON FUNCTION public.repair_expense_posting(uuid, uuid, uuid) IS
  'Repair posting for an already-approved expense: permission, company and self-decision are checked in the same transaction as post_document_atomic, so the journal cannot be written without passing them.';

-- assert_expense_repair_allowed() checked the right things in the wrong place: a separate
-- call, in a separate transaction from the effect. Kept only as a drop.
DROP FUNCTION IF EXISTS public.assert_expense_repair_allowed(uuid, uuid, uuid);

COMMIT;
