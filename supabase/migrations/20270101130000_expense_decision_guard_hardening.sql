-- 20270101130000_expense_decision_guard_hardening.sql
--
-- Follow-up to 20270101120000, from the review of PR #106. Three gaps in that file:
--
--   1  THE REPAIR PATH had no permission or company check of its own. The approve-expense
--      edge function posts the journal for an expense that is already 'approved' (the
--      "2.9 repair path"); before this branch that path sat behind the has_role() gate at
--      the top of the function, and 20270101120000 moved the gate into decide_expense() —
--      which the repair path never calls. A path that writes a financial effect must check
--      the actor itself, not inherit the check from a path it does not go through.
--      -> public.assert_expense_repair_allowed()
--
--   2  THE AUDIT CHECK was too weak. decide_expense() compared row counts and then asked
--      "is there a row naming the actor", which an older row satisfies: it did not prove
--      the row was ADDED by this attempt, and it looked at activity_logs only, never at
--      audit_trail. Both tables are checked now, for a row written in this transaction
--      (created_at = now(), the transaction timestamp) and naming this attempt's actor.
--
--   3  THE RULE WAS ONLY IN decide_expense(). public.expenses is still writable straight
--      from a client session (the accountant/admin policies in 20260121003341 are FOR ALL),
--      and a direct UPDATE of status would skip the rule entirely. The rule is now a BEFORE
--      UPDATE trigger on the table, so every write path — the edge function, the SQL
--      function, and a client — meets the same guard.
--
-- Also here: the shared rule now refuses a missing company instead of reading a NULL
-- tenant as "any company", and the cash movement is verified instead of assumed (the
-- trigger is re-created if it is absent, and decide_expense() checks the movement exists).
--
-- Not applied to any database.

BEGIN;

-- ---------------------------------------------------------------------------
-- 0. audit_actor(): the actor a service-role function verified wins over the session
-- ---------------------------------------------------------------------------
-- When a service-role function has already verified the caller and recorded that actor for
-- this transaction, that is the actor of the write — even if the connection happens to carry
-- a JWT of its own. auth.uid() is the answer only when nothing recorded one. A browser client
-- cannot set app.* through PostgREST, so this is not a value a caller can supply.

CREATE OR REPLACE FUNCTION private.audit_actor()
RETURNS uuid
LANGUAGE plpgsql
STABLE
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_recorded uuid;
BEGIN
  BEGIN
    v_recorded := NULLIF(current_setting('app.actor_id', true), '')::uuid;
  EXCEPTION WHEN others THEN
    v_recorded := NULL;
  END;
  IF v_recorded IS NOT NULL THEN
    RETURN v_recorded;
  END IF;
  RETURN auth.uid();
END;
$function$;

REVOKE ALL ON FUNCTION private.audit_actor() FROM PUBLIC;

-- ---------------------------------------------------------------------------
-- 1. Who may decide — one definition, tenant named explicitly
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.expense_decision_permitted(_actor uuid, _tenant uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  -- admin or accountant of THAT company. Named tenant, not has_role(): the approve-expense
  -- edge function runs on the service-role key, where auth.uid() and therefore
  -- get_current_tenant() are empty. A missing company is a refusal, not a wildcard.
  SELECT _actor IS NOT NULL
     AND _tenant IS NOT NULL
     AND EXISTS (
          SELECT 1
            FROM public.user_roles ur
           WHERE ur.user_id = _actor
             AND ur.role IN ('admin'::public.app_role, 'accountant'::public.app_role)
             AND ur.tenant_id = _tenant
        );
$function$;

REVOKE ALL ON FUNCTION public.expense_decision_permitted(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.expense_decision_permitted(uuid, uuid) TO authenticated, service_role;

COMMENT ON FUNCTION public.expense_decision_permitted(uuid, uuid) IS
  'Admin or accountant of this company may decide an expense. One definition, every path; a missing company refuses.';

-- The shared rule: a missing company refuses instead of matching any company.
CREATE OR REPLACE FUNCTION public.expense_self_decision_allowed(
  _actor uuid,
  _created_by uuid,
  _tenant uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT _actor IS NOT NULL
     AND _tenant IS NOT NULL
     AND (
       _created_by IS NULL
       OR _created_by <> _actor
       OR EXISTS (
            SELECT 1
              FROM public.user_roles ur
             WHERE ur.user_id = _actor
               AND ur.role = 'admin'::public.app_role
               AND ur.tenant_id = _tenant
          )
     );
$function$;

-- ---------------------------------------------------------------------------
-- 2. The cash movement: present, enabled, and re-created if it went missing
-- ---------------------------------------------------------------------------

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

-- Re-created if absent, so "the trigger writes it" is a fact and not an assumption.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger
                  WHERE tgrelid = 'public.expenses'::regclass
                    AND tgname = 'trg_sync_expense_cash_movement') THEN
    EXECUTE 'CREATE TRIGGER trg_sync_expense_cash_movement AFTER UPDATE OF status ON public.expenses FOR EACH ROW EXECUTE FUNCTION public.sync_expense_cash_movement()';
  ELSIF EXISTS (SELECT 1 FROM pg_trigger
                 WHERE tgrelid = 'public.expenses'::regclass
                   AND tgname = 'trg_sync_expense_cash_movement'
                   AND tgenabled = 'D') THEN
    EXECUTE 'ALTER TABLE public.expenses ENABLE TRIGGER trg_sync_expense_cash_movement';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 3. The decision guard on the table itself
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.expense_decision_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_actor uuid;
BEGIN
  -- Only a decision is guarded. A description or a receipt can still be edited.
  IF NEW.status IS NOT DISTINCT FROM OLD.status
     AND NEW.approved_by IS NOT DISTINCT FROM OLD.approved_by
     AND NEW.rejection_reason IS NOT DISTINCT FROM OLD.rejection_reason THEN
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

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_expense_decision_guard ON public.expenses;
CREATE TRIGGER trg_expense_decision_guard
  BEFORE UPDATE ON public.expenses
  FOR EACH ROW EXECUTE FUNCTION public.expense_decision_guard();

COMMENT ON TRIGGER trg_expense_decision_guard ON public.expenses IS
  'The creator may not decide their own expense and only an admin/accountant of that company may — on every write path, including a client session.';

-- ---------------------------------------------------------------------------
-- 4. decide_expense(): same decision, stronger proof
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

  SELECT count(*) INTO v_activity_before
    FROM public.activity_logs WHERE entity_type = 'expenses' AND entity_id = v_exp.id::text;
  SELECT count(*) INTO v_trail_before
    FROM public.audit_trail WHERE table_name = 'expenses' AND record_id = v_exp.id;

  -- The audit triggers read this, so the rows they write name the verified caller.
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

  -- Both audit tables, one new row each, written in THIS transaction, naming THIS actor.
  -- A row that was already there does not satisfy this: the counts have to move.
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

  -- The cash movement is written by the trigger, in this transaction. Verified, not assumed.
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
    'actor', p_actor
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.decide_expense(uuid, text, uuid, uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.decide_expense(uuid, text, uuid, uuid, text) FROM anon;
REVOKE ALL ON FUNCTION public.decide_expense(uuid, text, uuid, uuid, text) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.decide_expense(uuid, text, uuid, uuid, text) TO service_role;

-- ---------------------------------------------------------------------------
-- 5. The repair path gets its own check
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.assert_expense_repair_allowed(
  p_expense_id uuid,
  p_actor      uuid,
  p_tenant_id  uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_exp public.expenses%ROWTYPE;
BEGIN
  IF p_actor IS NULL THEN
    RAISE EXCEPTION 'NO_ACTOR: مفيش فاعل موثّق' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_exp FROM public.expenses WHERE id = p_expense_id;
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

  -- Only this transaction. set_config(..., true) ends with the transaction, and the journal
  -- is written in a later request, so this does NOT carry the actor into the posting. That
  -- is why 20270101140000 moves the check and the posting into one function.
  PERFORM set_config('app.actor_id', p_actor::text, true);

  RETURN jsonb_build_object(
    'expense_id', v_exp.id,
    'expense_number', v_exp.expense_number,
    'status', v_exp.status,
    'tenant_id', v_exp.tenant_id,
    'amount', v_exp.amount
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.assert_expense_repair_allowed(uuid, uuid, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.assert_expense_repair_allowed(uuid, uuid, uuid) FROM anon;
REVOKE ALL ON FUNCTION public.assert_expense_repair_allowed(uuid, uuid, uuid) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.assert_expense_repair_allowed(uuid, uuid, uuid) TO service_role;

COMMIT;
