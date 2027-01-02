-- 20270101180000_expense_decision_single_path.sql
--
-- Review of #106, item 2 (and the audit-row half of item 6).
--
--   1  ONE PATH DECIDES. There were two ways to change a decision: decide_expense(), which
--      checks the cash movement, and a direct UPDATE, which did not. Matching the movement in
--      two places invites the second copy to drift, so the direct path is closed instead: a
--      statement that changes a decision must say it is the decision path
--      (app.decision_path = 'decide_expense', set by decide_expense() and by nothing a client
--      can reach). Without it the guard refuses with DECISION_PATH_REQUIRED. A client can
--      still edit an expense; it cannot decide one.
--
--   2  approve_expense_posted() now decides through decide_expense(). It was the last second
--      implementation of the same rules; it keeps its tenant/session checks and its posting,
--      and the decision itself is the one function.
--
--   3  AUDIT ROWS CARRY THE ATTEMPT ID. activity_logs.correlation_id and a new
--      audit_trail.attempt_id are filled from app.attempt_id, which the guard sets when it
--      generates the attempt. decide_expense() now proves the two audit rows by that id
--      instead of by the transaction clock, so "written by this attempt" is an identity and
--      not a timestamp.
--
-- Not applied to any database.

BEGIN;

ALTER TABLE public.audit_trail ADD COLUMN IF NOT EXISTS attempt_id uuid;
COMMENT ON COLUMN public.audit_trail.attempt_id IS
  'The expense decision attempt that produced this row (expenses.decision_attempt_id).';

-- ---------------------------------------------------------------------------
-- 1. Both audit writers carry the attempt id
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.log_activity()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    _user_id UUID;
    _action TEXT;
    _old_values JSONB;
    _new_values JSONB;
    _entity_name TEXT;
    _new_jsonb JSONB;
    _old_jsonb JSONB;
    _attempt UUID;
BEGIN
    _user_id := private.audit_actor();
    BEGIN
        _attempt := NULLIF(current_setting('app.attempt_id', true), '')::UUID;
    EXCEPTION WHEN others THEN
        _attempt := NULL;
    END;

    IF TG_OP = 'INSERT' THEN
        _action := 'create';
        _new_jsonb := to_jsonb(NEW);
        _new_values := _new_jsonb;
        _old_values := NULL;
    ELSIF TG_OP = 'UPDATE' THEN
        _action := 'update';
        _old_jsonb := to_jsonb(OLD);
        _new_jsonb := to_jsonb(NEW);
        _old_values := _old_jsonb;
        _new_values := _new_jsonb;
    ELSIF TG_OP = 'DELETE' THEN
        _action := 'delete';
        _old_jsonb := to_jsonb(OLD);
        _old_values := _old_jsonb;
        _new_values := NULL;
        _new_jsonb := NULL;
    END IF;

    _entity_name := COALESCE(
        CASE WHEN _new_jsonb IS NOT NULL THEN
            CASE
                WHEN _new_jsonb ? 'name' THEN _new_jsonb->>'name'
                WHEN _new_jsonb ? 'full_name' THEN _new_jsonb->>'full_name'
                WHEN _new_jsonb ? 'invoice_number' THEN _new_jsonb->>'invoice_number'
                WHEN _new_jsonb ? 'order_number' THEN _new_jsonb->>'order_number'
                WHEN _new_jsonb ? 'quotation_number' THEN _new_jsonb->>'quotation_number'
                WHEN _new_jsonb ? 'payment_number' THEN _new_jsonb->>'payment_number'
                WHEN _new_jsonb ? 'expense_number' THEN _new_jsonb->>'expense_number'
                WHEN _new_jsonb ? 'transaction_number' THEN _new_jsonb->>'transaction_number'
                WHEN _new_jsonb ? 'journal_number' THEN _new_jsonb->>'journal_number'
                WHEN _new_jsonb ? 'title' THEN _new_jsonb->>'title'
                WHEN _new_jsonb ? 'slug' THEN _new_jsonb->>'slug'
                WHEN _new_jsonb ? 'endpoint' THEN _new_jsonb->>'endpoint'
                WHEN _new_jsonb ? 'entity_type' THEN _new_jsonb->>'entity_type'
                ELSE NULL
            END
        ELSE NULL
        END,
        CASE WHEN _old_jsonb IS NOT NULL THEN
            CASE
                WHEN _old_jsonb ? 'name' THEN _old_jsonb->>'name'
                WHEN _old_jsonb ? 'full_name' THEN _old_jsonb->>'full_name'
                WHEN _old_jsonb ? 'invoice_number' THEN _old_jsonb->>'invoice_number'
                WHEN _old_jsonb ? 'order_number' THEN _old_jsonb->>'order_number'
                WHEN _old_jsonb ? 'quotation_number' THEN _old_jsonb->>'quotation_number'
                WHEN _old_jsonb ? 'payment_number' THEN _old_jsonb->>'payment_number'
                WHEN _old_jsonb ? 'expense_number' THEN _old_jsonb->>'expense_number'
                WHEN _old_jsonb ? 'transaction_number' THEN _old_jsonb->>'transaction_number'
                WHEN _old_jsonb ? 'journal_number' THEN _old_jsonb->>'journal_number'
                WHEN _old_jsonb ? 'title' THEN _old_jsonb->>'title'
                WHEN _old_jsonb ? 'slug' THEN _old_jsonb->>'slug'
                WHEN _old_jsonb ? 'endpoint' THEN _old_jsonb->>'endpoint'
                WHEN _old_jsonb ? 'entity_type' THEN _old_jsonb->>'entity_type'
                ELSE 'N/A'
            END
        ELSE 'N/A'
        END
    );

    INSERT INTO activity_logs (
        user_id, action, entity_type, entity_id, entity_name,
        old_values, new_values, ip_address, tenant_id, correlation_id
    ) VALUES (
        COALESCE(_user_id, '00000000-0000-0000-0000-000000000000'::UUID),
        _action,
        TG_TABLE_NAME,
        COALESCE(
            CASE WHEN TG_OP = 'DELETE' THEN (_old_jsonb->>'id')::UUID
            ELSE (_new_jsonb->>'id')::UUID END,
            '00000000-0000-0000-0000-000000000000'::UUID
        )::TEXT,
        _entity_name,
        _old_values,
        _new_values,
        current_setting('request.headers', true)::json->>'x-forwarded-for',
        CASE WHEN TG_OP = 'DELETE' THEN (_old_jsonb->>'tenant_id')::UUID
        ELSE (_new_jsonb->>'tenant_id')::UUID END,
        _attempt
    );

    RETURN COALESCE(NEW, OLD);
END;
$$;

CREATE OR REPLACE FUNCTION public.track_changes()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  _before jsonb;
  _after jsonb;
  _changed text[] := '{}';
  _record_id uuid;
  _tenant uuid;
  _attempt uuid;
BEGIN
  BEGIN
    _attempt := NULLIF(current_setting('app.attempt_id', true), '')::uuid;
  EXCEPTION WHEN others THEN
    _attempt := NULL;
  END;

  IF TG_OP = 'DELETE' THEN
    _before := to_jsonb(OLD);
    _after := NULL;
    BEGIN
      _record_id := (to_jsonb(OLD)->>'id')::uuid;
    EXCEPTION WHEN others THEN
      _record_id := NULL;
    END;
    _tenant := COALESCE(NULLIF(to_jsonb(OLD)->>'tenant_id','')::uuid, get_current_tenant());
  ELSIF TG_OP = 'INSERT' THEN
    _before := NULL;
    _after := to_jsonb(NEW);
    BEGIN
      _record_id := (to_jsonb(NEW)->>'id')::uuid;
    EXCEPTION WHEN others THEN
      _record_id := NULL;
    END;
    _tenant := COALESCE(NULLIF(to_jsonb(NEW)->>'tenant_id','')::uuid, get_current_tenant());
  ELSE
    IF to_jsonb(NEW) IS NOT DISTINCT FROM to_jsonb(OLD) THEN
      RETURN NEW;
    END IF;

    _before := to_jsonb(OLD);
    _after := to_jsonb(NEW);
    BEGIN
      _record_id := (to_jsonb(NEW)->>'id')::uuid;
    EXCEPTION WHEN others THEN
      _record_id := NULL;
    END;
    _tenant := COALESCE(NULLIF(to_jsonb(NEW)->>'tenant_id','')::uuid, get_current_tenant());

    SELECT array_agg(e.key) INTO _changed
    FROM jsonb_each(_after) e
    WHERE _before -> e.key IS DISTINCT FROM e.value
      AND e.key NOT IN ('updated_at', 'last_activity_at', 'last_communication_at');

    IF _changed IS NULL OR array_length(_changed, 1) IS NULL THEN
      RETURN NEW;
    END IF;
  END IF;

  INSERT INTO public.audit_trail (
    tenant_id, user_id, table_name, record_id, operation,
    before_value, after_value, changed_fields, attempt_id
  ) VALUES (
    _tenant, private.audit_actor(), TG_TABLE_NAME, _record_id, TG_OP,
    _before, _after, _changed, _attempt
  );

  RETURN COALESCE(NEW, OLD);
END;
$$;

-- ---------------------------------------------------------------------------
-- 2. The guard: one path decides, and it publishes the attempt id to the audit writers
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
  v_path text;
BEGIN
  v_actor := private.audit_actor();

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
    NEW.decision_attempt_id := gen_random_uuid();
    NEW.original_decision_by := NULL;
    RETURN NEW;
  END IF;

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

  IF NOT v_is_decision THEN
    IF NEW.decision_by IS DISTINCT FROM OLD.decision_by
       OR NEW.decision_at IS DISTINCT FROM OLD.decision_at
       OR NEW.original_decision_by IS DISTINCT FROM OLD.original_decision_by
       OR NEW.decision_attempt_id IS DISTINCT FROM OLD.decision_attempt_id THEN
      RAISE EXCEPTION 'DECISION_FIELDS_READ_ONLY: حقول القرار مش بتتغيّر في تعديل مش قرار — القرار ليه مساره'
        USING ERRCODE = '42501';
    END IF;
    NEW.status := OLD.status;
    NEW.approved_by := OLD.approved_by;
    NEW.rejection_reason := OLD.rejection_reason;
    RETURN NEW;
  END IF;

  -- One path decides. A statement that is not decide_expense() cannot change a decision,
  -- however it reached the table.
  v_path := coalesce(current_setting('app.decision_path', true), '');
  IF v_path <> 'decide_expense' THEN
    RAISE EXCEPTION 'DECISION_PATH_REQUIRED: القرار بيتاخد من مسار القرار الرسمي بس — التعديل المباشر مايقررش'
      USING ERRCODE = '42501';
  END IF;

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
  NEW.decision_attempt_id := gen_random_uuid();
  IF OLD.status = 'pending' THEN
    NEW.original_decision_by := v_actor;
  ELSE
    NEW.original_decision_by := OLD.original_decision_by;
  END IF;

  -- The audit triggers run after this one, in the same transaction, and read this.
  PERFORM set_config('app.attempt_id', NEW.decision_attempt_id::text, true);

  -- One marker, one decision: consume it here so it cannot authorise a second statement
  -- later in the same transaction.
  PERFORM set_config('app.decision_path', '', true);

  RETURN NEW;
END;
$function$;

-- ---------------------------------------------------------------------------
-- 3. decide_expense(): publishes its path, and proves the audit rows by attempt id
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
  v_attempt uuid;
  v_balance numeric;
  v_expected numeric;
BEGIN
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

  PERFORM set_config('app.actor_id', p_actor::text, true);
  PERFORM set_config('app.decision_path', 'decide_expense', true);

  v_status := CASE WHEN p_action = 'approve' THEN 'approved' ELSE 'rejected' END;

  UPDATE public.expenses
     SET status = v_status,
         approved_by = p_actor,
         rejection_reason = CASE WHEN p_action = 'reject' THEN p_reason ELSE rejection_reason END
   WHERE id = p_expense_id;

  SELECT decision_attempt_id INTO v_attempt FROM public.expenses WHERE id = p_expense_id;
  IF v_attempt IS NULL THEN
    RAISE EXCEPTION 'AUDIT_WRITE_FAILED: القرار ما اتحفظش — المحاولة بلا معرّف' USING ERRCODE = 'P0001';
  END IF;

  -- Both audit tables, one row each, carrying THIS attempt's id.
  IF NOT EXISTS (
    SELECT 1 FROM public.activity_logs al
     WHERE al.entity_type = 'expenses' AND al.entity_id = v_exp.id::text
       AND al.action = 'update' AND al.user_id = p_actor AND al.correlation_id = v_attempt
  ) THEN
    RAISE EXCEPTION 'AUDIT_WRITE_FAILED: القرار ما اتحفظش — سجل النشاط ما اتضافش للمحاولة دي'
      USING ERRCODE = 'P0001';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_trail at
     WHERE at.table_name = 'expenses' AND at.record_id = v_exp.id
       AND at.operation = 'UPDATE' AND at.user_id = p_actor AND at.attempt_id = v_attempt
  ) THEN
    RAISE EXCEPTION 'AUDIT_WRITE_FAILED: القرار ما اتحفظش — سجل التدقيق ما اتضافش للمحاولة دي'
      USING ERRCODE = 'P0001';
  END IF;

  IF v_status = 'approved' AND v_exp.register_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.cash_transactions ct
       WHERE ct.attempt_id = v_attempt
         AND ct.reference_type = 'expense'
         AND ct.reference_id = v_exp.id
         AND ct.register_id = v_exp.register_id
         AND ct.transaction_type = 'expense'
         AND ct.amount = v_exp.amount
    ) THEN
      RAISE EXCEPTION 'CASH_MOVEMENT_MISMATCH: القرار ما اتحفظش — الحركة مش مطابقة للمحاولة أو للصندوق أو للمبلغ'
        USING ERRCODE = 'P0001';
    END IF;

    SELECT r.current_balance, ROUND(COALESCE(r.opening_balance,0) + COALESCE(SUM(CASE
             WHEN t.transaction_type IN ('income','transfer_in')  THEN  t.amount
             WHEN t.transaction_type IN ('expense','transfer_out') THEN -t.amount
             ELSE 0 END), 0), 2)
      INTO v_balance, v_expected
      FROM public.cash_registers r
      LEFT JOIN public.cash_transactions t ON t.register_id = r.id
     WHERE r.id = v_exp.register_id
     GROUP BY r.current_balance, r.opening_balance;

    IF v_balance IS DISTINCT FROM v_expected THEN
      RAISE EXCEPTION 'CASH_BALANCE_INCONSISTENT: القرار ما اتحفظش — رصيد الصندوق (%) مش مطابق لحركاته (%)', v_balance, v_expected
        USING ERRCODE = 'P0001';
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'expense_id', v_exp.id,
    'expense_number', v_exp.expense_number,
    'amount', v_exp.amount,
    'status', v_status,
    'actor', p_actor,
    'attempt_id', v_attempt,
    'original_decision_by', COALESCE(v_exp.original_decision_by, p_actor)
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.decide_expense(uuid, text, uuid, uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.decide_expense(uuid, text, uuid, uuid, text) FROM anon;
REVOKE ALL ON FUNCTION public.decide_expense(uuid, text, uuid, uuid, text) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.decide_expense(uuid, text, uuid, uuid, text) TO service_role;

-- ---------------------------------------------------------------------------
-- 4. approve_expense_posted(): the decision is decide_expense()
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.approve_expense_posted(p_expense_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_exp record;
  v_journal uuid;
  v_credit_key text;
BEGIN
  PERFORM set_config('app.writer', 'approve_expense_posted', true);

  SELECT e.id, e.tenant_id, e.expense_number, e.amount, e.status, e.payment_method, e.created_by, e.expense_date
    INTO v_exp
    FROM public.expenses e WHERE e.id = p_expense_id
    FOR UPDATE;

  IF v_exp.id IS NULL THEN
    RAISE EXCEPTION 'EXPENSE_NOT_FOUND: المصروف غير موجود' USING ERRCODE = 'check_violation';
  END IF;

  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'SERVICE_ROLE_ONLY: approve_expense_posted تحتاج هوية مستخدم — مفيش اعتماد بلا فاعل'
      USING ERRCODE = '42501';
  END IF;

  IF public.get_current_tenant() IS NULL THEN
    RAISE EXCEPTION 'NO_TENANT: الجلسة بلا مستأجر افتراضي — اختار شركة الأول'
      USING ERRCODE = 'check_violation';
  END IF;
  IF v_exp.tenant_id IS DISTINCT FROM public.get_current_tenant() THEN
    RAISE EXCEPTION 'NOT_FOUND: المصروف غير موجود في مستأجرك';
  END IF;

  IF v_exp.status = 'approved' THEN
    RAISE EXCEPTION 'ALREADY_APPROVED: المصروف معتمد بالفعل' USING ERRCODE = 'check_violation';
  END IF;
  IF private.has_posted_journal('expense', p_expense_id) THEN
    RAISE EXCEPTION 'ALREADY_POSTED: للمصروف قيد مرحّل بالفعل' USING ERRCODE = 'check_violation';
  END IF;

  -- The decision itself: one function, one set of rules, one cash match.
  PERFORM public.decide_expense(p_expense_id, 'approve', auth.uid(), v_exp.tenant_id, NULL);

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

COMMIT;
