-- 20270101160000_expense_decision_import_delete_loud.sql
--
-- Review of #106 at c014e34a. Four gaps in the guard, and one restored comment to put back.
--
--   1  CREATION FORCED TO 'pending' CONFLICTED WITH LOADING EXISTING DATA.
--      A restore or a seed carries expenses that are already approved. Those rows have a
--      decider, and refusing them outright made the load impossible. An INSERT may now carry
--      a decision, but only on a connection that says so: app.import = 'true', set by an
--      import function, plus a verified actor. The decision columns are then taken from that
--      actor, not from the statement, and original_decision_by is left NULL — the original
--      decider of an imported row is not known, exactly like a legacy row.
--
--   2  DELETE WAS NOT COVERED. A decided expense could be deleted, which removes the row the
--      audit trail points at. A decision row cannot be deleted at all; a pending one can, by
--      the same permitted actor, and the delete is audited by the existing triggers.
--
--   3  THE FREEZE WAS SILENT. Reverting a decision column that a statement tried to change,
--      without a word, is the same silence this branch set out to remove. A statement that
--      changes a decision column without being a decision is now refused outright.
--
--   4  decision_at ON LEGACY ROWS WAS A GUESS. c014e34a filled it from updated_at, which is
--      the time of the last edit, not the time of the decision. Legacy rows now carry NULL
--      there: unknown is recorded as unknown.
--
-- Not applied to any database.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Legacy decision_at: unknown, not "last edit"
-- ---------------------------------------------------------------------------

UPDATE public.expenses
   SET decision_at = NULL
 WHERE original_decision_by IS NULL
   AND decision_at IS NOT NULL
   AND decision_by IS NOT NULL;

COMMENT ON COLUMN public.expenses.decision_at IS
  'When the latest decision was taken. NULL on rows decided before 20270101140000: their decision time was never recorded, and updated_at is not it.';

-- ---------------------------------------------------------------------------
-- 2. The guard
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
  v_importing boolean;
BEGIN
  v_actor := private.audit_actor();

  -- 1. Creation. Pending, with no decision — unless this is an import, which is how existing
  --    data arrives, and then the decider is the verified actor, never the statement.
  IF TG_OP = 'INSERT' THEN
    IF NEW.status = 'pending'
       AND NEW.approved_by IS NULL
       AND NEW.rejection_reason IS NULL
       AND NEW.decision_by IS NULL
       AND NEW.decision_at IS NULL
       AND NEW.original_decision_by IS NULL THEN
      RETURN NEW;
    END IF;

    v_importing := coalesce(current_setting('app.import', true), '') = 'true';
    IF NOT v_importing THEN
      RAISE EXCEPTION 'INVALID_STATUS: المصروف بيتنشأ pending وبلا قرار — القرار بعد كده وبيمر على الحارس (تحميل بيانات قديمة بيتم عبر app.import)'
        USING ERRCODE = '23514';
    END IF;
    IF v_actor IS NULL THEN
      RAISE EXCEPTION 'NO_ACTOR: تحميل مصروف بقرار بلا فاعل موثّق' USING ERRCODE = '42501';
    END IF;
    IF NEW.status NOT IN ('approved', 'rejected') THEN
      RAISE EXCEPTION 'INVALID_STATUS: تحميل مصروف بحالة % — المسموح pending/approved/rejected', NEW.status
        USING ERRCODE = '23514';
    END IF;

    NEW.approved_by := v_actor;
    NEW.decision_by := v_actor;
    NEW.decision_at := now();
    NEW.original_decision_by := NULL;  -- unknown for imported rows, not invented
    RETURN NEW;
  END IF;

  -- 2. Deletion. A decision row is the anchor of the audit trail; it is not deletable.
  IF TG_OP = 'DELETE' THEN
    IF OLD.status IS DISTINCT FROM 'pending' THEN
      RAISE EXCEPTION 'INVALID_STATUS: مصروف متخذ فيه قرار (%) مايتحذفش — رفضه أو اعتماده جزء من سجله', OLD.status
        USING ERRCODE = '23514';
    END IF;
    RETURN OLD;
  END IF;

  v_is_decision := NEW.status IS DISTINCT FROM OLD.status
                OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
                OR NEW.rejection_reason IS DISTINCT FROM OLD.rejection_reason;

  -- 3. Not a decision: the decision columns are not editable through a business edit, and a
  --    statement that tries to change them is told so instead of being quietly overruled.
  IF NOT v_is_decision THEN
    IF NEW.decision_by IS DISTINCT FROM OLD.decision_by
       OR NEW.decision_at IS DISTINCT FROM OLD.decision_at
       OR NEW.original_decision_by IS DISTINCT FROM OLD.original_decision_by THEN
      RAISE EXCEPTION 'DECISION_FIELDS_READ_ONLY: حقول القرار مش بتتغيّر في تعديل مش قرار — القرار ليه مساره'
        USING ERRCODE = '42501';
    END IF;
    NEW.status := OLD.status;
    NEW.approved_by := OLD.approved_by;
    NEW.rejection_reason := OLD.rejection_reason;
    RETURN NEW;
  END IF;

  -- 4. A decision: the same rules as the decision path, whoever writes it.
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
  BEFORE INSERT OR UPDATE OR DELETE ON public.expenses
  FOR EACH ROW EXECUTE FUNCTION public.expense_decision_guard();

-- ---------------------------------------------------------------------------
-- 3. The corrected comment, back where it belongs
-- ---------------------------------------------------------------------------
-- 20270101130000 carries this comment inside assert_expense_repair_allowed(), which
-- 20270101140000 drops. The version restored into the branch had the older, false wording
-- ("the journal rows this path writes are audited too"); this is the true statement, kept
-- next to the function that replaced it.

COMMENT ON FUNCTION public.repair_expense_posting(uuid, uuid, uuid) IS
  'Repair posting for an already-approved expense: permission, company and self-decision are checked in the same transaction as post_document_atomic. The actor recorded with set_config(..., true) applies to rows written inside that transaction only — nothing is inherited from an earlier request, and the journal rows are only attributed if the journal tables are themselves audited.';

COMMIT;
