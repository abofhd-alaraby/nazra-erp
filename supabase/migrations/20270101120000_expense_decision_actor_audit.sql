-- 20270101120000_expense_decision_actor_audit.sql
--
-- Partner review on 968946d1, expense approve/reject path. Two findings and one defect.
--
-- 1  THE DEFECT — the activity log did not name the user who made the decision.
--    The screen's reject path (and the approve path beside it) wrote the decision to
--    public.expenses with approved_by = the caller, and the audit row that the same UPDATE
--    produced landed in public.activity_logs with user_id = 00000000-0000-0000-0000-000000000000.
--    Cause: log_activity() takes the actor from auth.uid(), and every write the
--    approve-expense edge function makes runs on the service-role key, which carries no
--    user. track_changes() has the same hole on the same row (audit_trail.user_id NULL).
--
-- 2  THE DECISION — the creator of an expense may not decide it, and that ban covers
--    rejection as well as approval: rejecting is not a safe alternative to approving, it
--    is a way to leave the approval path without a trace. The admin exception is the same
--    on every path. Before this file the rule existed twice and disagreed: the edge
--    function allowed an admin to decide their own expense, while
--    public.approve_expense_posted() refused it for everyone, admin included. Nothing in
--    the tree calls approve_expense_posted; it is the standalone SQL definition the review
--    found.
--
-- WHAT THIS FILE DOES
--   1  private.audit_actor() — the one place that answers "who is the actor of this write":
--      the verified JWT subject when the statement runs on a user session, otherwise the
--      actor a service-role function has already recorded for this transaction with
--      set_config('app.actor_id', ..., true). A browser client cannot set app.* GUCs
--      through PostgREST, and the only function here that sets it is revoked from anon and
--      authenticated, so no client-supplied value reaches the audit tables.
--   2  public.log_activity() and public.track_changes() both read that one function, so the
--      two audit tables name the same actor for the same decision.
--   3  public.expense_self_decision_allowed(_actor, _created_by, _tenant) — the single
--      definition of "the creator may not decide their own expense; an admin of that
--      company may". Every path calls it; no path carries its own copy.
--   4  public.decide_expense(...) — approve/reject as ONE database transaction. The status
--      change, the cash movement the existing trigger derives from it, and the audit rows
--      land together or not at all. The actor is an argument the edge function fills from
--      the verified token (never from the request body) and is recorded for the audit
--      triggers before the UPDATE runs. Service-role only.
--   5  public.approve_expense_posted() — behaviour unchanged except that its self-decision
--      check now calls the shared rule instead of carrying its own copy of it.
--
-- AUDIT WRITE FAILURE — the choice, and why: THE DECISION FAILS.
--   Not "write it somewhere else and carry on". An approval that cannot be evidenced must
--   not stand, because the audit row is the only record of who decided. It also costs no
--   second storage, no second writer and no reconciliation job, and the database already
--   gives the atomicity for free: the status UPDATE and the audit INSERT are one
--   transaction, so a failed audit insert rolls the decision back by itself. On top of that
--   decide_expense() does not assume the trigger ran — it counts the activity_logs row for
--   this decision before and after the UPDATE and raises if it is missing or if it names a
--   different actor, so a silently dropped audit row is a failed decision, not a silent one.
--   The edge function answers AUDIT_WRITE_FAILED instead of a generic update failure, so
--   the two are distinguishable to the caller and in the logs.
--
-- NOT DONE HERE: nothing is written to the published database, and no edge function is
-- deployed by this file.

BEGIN;

-- The `private` schema is not created anywhere in this repository's migrations (the
-- functions that live in it are only ever referenced from other function bodies), so the
-- build from scratch failed here with "schema private does not exist". Create it.
CREATE SCHEMA IF NOT EXISTS private;

-- ---------------------------------------------------------------------------
-- 1. One actor resolver for both audit triggers
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION private.audit_actor()
RETURNS uuid
LANGUAGE plpgsql
STABLE
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_actor uuid;
BEGIN
  -- A user session: the verified token is the answer.
  v_actor := auth.uid();
  IF v_actor IS NOT NULL THEN
    RETURN v_actor;
  END IF;

  -- A service-role function that has already verified the caller: the actor it recorded
  -- for this transaction. Absent or malformed means "no actor", never a guessed one.
  BEGIN
    v_actor := NULLIF(current_setting('app.actor_id', true), '')::uuid;
  EXCEPTION WHEN others THEN
    v_actor := NULL;
  END;
  RETURN v_actor;
END;
$function$;

REVOKE ALL ON FUNCTION private.audit_actor() FROM PUBLIC;

COMMENT ON FUNCTION private.audit_actor() IS
  'The actor of the current write: the verified JWT subject, else app.actor_id as recorded by a service-role function in this transaction.';

-- ---------------------------------------------------------------------------
-- 2. log_activity() — same body as 20260204082733, actor from the shared resolver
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
BEGIN
    -- The actor, from the verified identity — never from a value a caller supplied.
    _user_id := private.audit_actor();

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

    -- Try to get entity name from JSONB representation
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
        user_id,
        action,
        entity_type,
        entity_id,
        entity_name,
        old_values,
        new_values,
        ip_address,
        tenant_id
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
        ELSE (_new_jsonb->>'tenant_id')::UUID END
    );

    RETURN COALESCE(NEW, OLD);
END;
$$;

-- ---------------------------------------------------------------------------
-- 3. track_changes() — same body as 20260424173929, actor from the shared resolver
-- ---------------------------------------------------------------------------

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
BEGIN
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
    -- Early-exit: identical rows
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

    -- Diff via jsonb_each, excluding noisy housekeeping columns
    SELECT array_agg(e.key) INTO _changed
    FROM jsonb_each(_after) e
    WHERE _before -> e.key IS DISTINCT FROM e.value
      AND e.key NOT IN ('updated_at', 'last_activity_at', 'last_communication_at');

    -- Skip if only noisy columns changed
    IF _changed IS NULL OR array_length(_changed, 1) IS NULL THEN
      RETURN NEW;
    END IF;
  END IF;

  INSERT INTO public.audit_trail (
    tenant_id, user_id, table_name, record_id, operation,
    before_value, after_value, changed_fields
  ) VALUES (
    _tenant, private.audit_actor(), TG_TABLE_NAME, _record_id, TG_OP,
    _before, _after, _changed
  );

  RETURN COALESCE(NEW, OLD);
END;
$$;

-- ---------------------------------------------------------------------------
-- 4. The one definition of the self-decision rule
-- ---------------------------------------------------------------------------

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
  -- Who created the expense may not approve it and may not reject it: a rejection is not a
  -- safe alternative to an approval, it skips the approval path and leaves a misleading
  -- trace. The exception is an admin of the company the expense belongs to, and it is the
  -- same exception on every path.
  --
  -- The admin lookup names the tenant explicitly instead of going through has_role(): the
  -- approve-expense edge function decides on the service-role key, where auth.uid() — and
  -- therefore get_current_tenant(), and therefore has_role() — is empty.
  SELECT _actor IS NOT NULL
     AND (
       _created_by IS NULL
       OR _created_by <> _actor
       OR EXISTS (
            SELECT 1
              FROM public.user_roles ur
             WHERE ur.user_id = _actor
               AND ur.role = 'admin'::public.app_role
               AND (_tenant IS NULL OR ur.tenant_id = _tenant)
          )
     );
$function$;

REVOKE ALL ON FUNCTION public.expense_self_decision_allowed(uuid, uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.expense_self_decision_allowed(uuid, uuid, uuid) TO authenticated, service_role;

COMMENT ON FUNCTION public.expense_self_decision_allowed(uuid, uuid, uuid) IS
  'The creator may not approve or reject their own expense; an admin of that company may. One definition, every path.';

-- ---------------------------------------------------------------------------
-- 5. The decision, as one transaction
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
  v_audit_before bigint;
  v_audit_after bigint;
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

  -- Same rule as before this file (admin or accountant); it lives here now so the edge
  -- function and the database cannot drift apart. Named tenant, not has_role(), for the
  -- same service-role reason as the rule below.
  IF NOT EXISTS (
    SELECT 1
      FROM public.user_roles ur
     WHERE ur.user_id = p_actor
       AND ur.role IN ('admin'::public.app_role, 'accountant'::public.app_role)
       AND ur.tenant_id = v_exp.tenant_id
  ) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: اعتماد المصروف أو رفضه يحتاج صلاحية مدير أو محاسب'
      USING ERRCODE = '42501';
  END IF;

  IF NOT public.expense_self_decision_allowed(p_actor, v_exp.created_by, v_exp.tenant_id) THEN
    RAISE EXCEPTION 'SELF_DECISION: مينفعش تقرر مصروف أنت اللي أنشأته — اعتماده أو رفضه لازم يكون من حد تاني'
      USING ERRCODE = '42501';
  END IF;

  IF v_exp.status IS DISTINCT FROM 'pending' THEN
    RAISE EXCEPTION 'INVALID_STATUS: لا يمكن البتّ في مصروف حالته % — المسموح pending فقط', coalesce(v_exp.status, '<NULL>')
      USING ERRCODE = '23514';
  END IF;

  IF p_action = 'reject' AND (p_reason IS NULL OR btrim(p_reason) = '') THEN
    RAISE EXCEPTION 'MISSING_REASON: لازم سبب للرفض' USING ERRCODE = '22023';
  END IF;

  SELECT count(*) INTO v_audit_before
    FROM public.activity_logs
   WHERE entity_type = 'expenses' AND entity_id = v_exp.id::text;

  -- The audit triggers read this, so the row they write names the verified caller.
  PERFORM set_config('app.actor_id', p_actor::text, true);

  v_status := CASE WHEN p_action = 'approve' THEN 'approved' ELSE 'rejected' END;

  UPDATE public.expenses
     SET status = v_status,
         approved_by = p_actor,
         rejection_reason = CASE WHEN p_action = 'reject' THEN p_reason ELSE rejection_reason END
   WHERE id = p_expense_id;

  -- Not an assumption: the decision is only complete if the audit row for it exists and
  -- names the actor. A missing row, or one naming somebody else, rolls the whole thing back.
  SELECT count(*) INTO v_audit_after
    FROM public.activity_logs
   WHERE entity_type = 'expenses' AND entity_id = v_exp.id::text;

  IF v_audit_after <= v_audit_before THEN
    RAISE EXCEPTION 'AUDIT_WRITE_FAILED: القرار ما اتحفظش — سجل النشاط ما اتكتبش للعملية دي'
      USING ERRCODE = 'P0001';
  END IF;

  IF NOT EXISTS (
    SELECT 1
      FROM public.activity_logs al
     WHERE al.entity_type = 'expenses'
       AND al.entity_id = v_exp.id::text
       AND al.user_id = p_actor
       AND al.action = 'update'
  ) THEN
    RAISE EXCEPTION 'AUDIT_ACTOR_MISMATCH: القرار ما اتحفظش — سجل النشاط مش منسوب للفاعل الموثّق'
      USING ERRCODE = 'P0001';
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

COMMENT ON FUNCTION public.decide_expense(uuid, text, uuid, uuid, text) IS
  'Approve or reject an expense in one transaction. The actor is the verified caller, passed by the edge function, and is what the audit triggers record. Service-role only.';

-- ---------------------------------------------------------------------------
-- 6. approve_expense_posted() — its own copy of the rule is gone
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
  -- نفس شرط الـEdge: admin أو accountant أو مفتاح expenses.approve (توسيع مش استبدال)
  IF NOT (
       public.has_role(auth.uid(), 'admin'::public.app_role)
    OR public.has_role(auth.uid(), 'accountant'::public.app_role)
    OR public.check_permission_item('expenses.approve')
  ) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: اعتماد المصروف يحتاج صلاحية «اعتماد المصروفات»'
      USING ERRCODE = '42501';
  END IF;

  -- مفيش اعتماد ذاتي: اللي أنشأ المصروف مايعتمدوش — نفس القاعدة المشتركة، بنفس استثناء المدير.
  -- (before 20270101120000 this block carried its own copy of the rule, and that copy had
  --  no admin exception while the edge function had one)
  IF NOT public.expense_self_decision_allowed(auth.uid(), v_exp.created_by, v_exp.tenant_id) THEN
    RAISE EXCEPTION 'SELF_APPROVAL: مينفعش تعتمد مصروف أنت اللي أنشأته — اعتماده لازم يكون من حد تاني'
      USING ERRCODE = '42501';
  END IF;

  IF v_exp.status = 'approved' THEN
    RAISE EXCEPTION 'ALREADY_APPROVED: المصروف معتمد بالفعل' USING ERRCODE = 'check_violation';
  END IF;
  IF v_exp.status IS DISTINCT FROM 'pending' THEN
    RAISE EXCEPTION 'INVALID_STATUS: لا يمكن اعتماد مصروف في حالة % — المسموح pending فقط', coalesce(v_exp.status,'<NULL>')
      USING ERRCODE = 'check_violation';
  END IF;
  IF private.has_posted_journal('expense', p_expense_id) THEN
    RAISE EXCEPTION 'ALREADY_POSTED: للمصروف قيد مرحّل بالفعل' USING ERRCODE = 'check_violation';
  END IF;

  UPDATE public.expenses
     SET status = 'approved',
         approved_by = auth.uid()
   WHERE id = p_expense_id;

  v_credit_key := CASE WHEN v_exp.payment_method = 'cash' THEN 'CASH' ELSE 'BANK' END;

  v_journal := public.post_document_atomic(
    'expense.approved',
    'expense',
    p_expense_id,
    jsonb_build_object(
      'tenant_id', v_exp.tenant_id,
      -- تاريخ المصروف مش تاريخ الاعتماد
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
