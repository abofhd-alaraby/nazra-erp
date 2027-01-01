-- 20270101230000_expense_decision_paths_and_integrity.sql
--
-- Review round 4 on #106. This file adds no new rule; it makes the rules that already exist
-- measurable, and it writes down what they do not prove.
--
--   1  THE CATALOGUE CHECK SEES FOUR MORE SOURCES: inherited membership (already there),
--      PUBLIC (already there), DEFAULT PRIVILEGES (pg_default_acl — a grant that arrives with
--      the next table, not with this one), and OWNERSHIP (the owner holds every privilege
--      without an ACL entry at all).
--
--   2  DECIDED ROWS THAT PREDATE THE GUARD ARE MEASURED, NOT ASSUMED.
--      public.expense_decision_integrity_audit reports, per decided expense: does it have its
--      cash movement, does the amount and the drawer match, does it have its journal, was it
--      decided without an actor or without an attempt id, and does updated_at sit after the
--      decision (a hint that something changed afterwards, not proof of what).
--
--   3  A GATE, AND A REPORT THAT IS NOT A GATE. public.expense_decision_gate returns the rows
--      that must never exist: a privilege that lets the API roles write a decision. An empty
--      result is the pass condition, over the live catalogue, not a reading of a comment.
--      The integrity view is deliberately NOT in the gate: in this tree decide_expense() does
--      not write the journal — the edge function's repair step and expense_effect_sync do —
--      so a decided row with no journal is a state to report, not a security failure to fail
--      the gate on.
--
-- WHAT THIS DOES NOT PROVE, and the docs repeat it:
--   * Absence of a row in the privilege audit is not proof that a grant is absent. A superuser
--     bypasses every check, and the owner's rights are not an ACL entry.
--   * The RLS audit shows the policy definitions. It does not show that they are enforced
--     (a table can have RLS switched off, and the owner bypasses it).
--   * The integrity audit reports state. It cannot tell you that a legacy row was decided
--     correctly, only whether its effects are consistent now.
--   * Dropping this migration does not restore the previous state: the views and the audit
--     rows they read go away, and nothing about the rows they described changes.
--
-- Not applied to any database.

-- ---------------------------------------------------------------------------
-- 0. The loader leaves nothing behind in the transaction
-- ---------------------------------------------------------------------------
-- app.import is transaction-local, and the loader used to leave it set for the rest of the
-- transaction: any INSERT after a load passed the guard as if it were a load too. Test 42
-- caught it. The privilege is still the control (the API role cannot write status at all),
-- but a marker that outlives its statement is a trap for the next statement in the same
-- transaction, so it is cleared before returning.

CREATE OR REPLACE FUNCTION public.import_decided_expense(
  p_tenant_id      uuid,
  p_expense_number text,
  p_amount         numeric,
  p_payment_method text,
  p_status         text,
  p_actor          uuid,
  p_created_by     uuid DEFAULT NULL,
  p_register_id    uuid DEFAULT NULL,
  p_expense_date   date DEFAULT NULL,
  p_description    text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_id uuid;
BEGIN
  IF p_actor IS NULL THEN
    RAISE EXCEPTION 'NO_ACTOR: تحميل صف معتمد بلا فاعل موثّق' USING ERRCODE = '42501';
  END IF;
  IF p_tenant_id IS NULL THEN
    RAISE EXCEPTION 'NO_TENANT: التحميل محتاج شركة' USING ERRCODE = '42501';
  END IF;
  IF p_status NOT IN ('approved', 'rejected') THEN
    RAISE EXCEPTION 'INVALID_STATUS: التحميل بيخص الصفوف المتخذ فيها قرار — % مش منها', p_status
      USING ERRCODE = '23514';
  END IF;

  PERFORM set_config('app.actor_id', p_actor::text, true);
  PERFORM set_config('app.import', 'true', true);

  INSERT INTO public.expenses (
    tenant_id, expense_number, amount, payment_method, status,
    created_by, register_id, expense_date, description
  ) VALUES (
    p_tenant_id, p_expense_number, p_amount, p_payment_method, p_status,
    p_created_by, p_register_id, COALESCE(p_expense_date, CURRENT_DATE), p_description
  )
  RETURNING id INTO v_id;

  PERFORM public.expense_effect_sync(v_id);

  -- Clear both markers: they were for this statement, not for the rest of the transaction.
  PERFORM set_config('app.import', '', true);
  PERFORM set_config('app.actor_id', '', true);

  RETURN v_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.import_decided_expense(uuid, text, numeric, text, text, uuid, uuid, uuid, date, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.import_decided_expense(uuid, text, numeric, text, text, uuid, uuid, uuid, date, text) FROM anon;
REVOKE ALL ON FUNCTION public.import_decided_expense(uuid, text, numeric, text, text, uuid, uuid, uuid, date, text) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.import_decided_expense(uuid, text, numeric, text, text, uuid, uuid, uuid, date, text) TO service_role;

-- ---------------------------------------------------------------------------
-- 0b. The guard stops reading the claim too
-- ---------------------------------------------------------------------------
-- 20270101190000 replaced the guard and brought the service-role claim back into its INSERT
-- branch, so the claim the loader dropped was still deciding whether a decided INSERT was a
-- load. It is gone here: what is left is the load marker (set only by the loader, cleared
-- before it returns) and the requirement that a decided row names an actor. A client cannot reach this branch with a value in status at all (the
-- column grant), and for the roles that can, the rule that survives is the one a privilege
-- cannot express: a decided row must name an actor.

CREATE OR REPLACE FUNCTION public.expense_decision_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_actor uuid;
  v_is_decision boolean;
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

    -- No claim and no session_user guess. Two things are left: the load marker, which only
    -- public.import_decided_expense() sets and which it clears before it returns, and the
    -- actor. The privilege is the outer control (anon and authenticated cannot put a value
    -- into status at all); this branch is what a role that CAN write status still has to pass.
    IF coalesce(current_setting('app.import', true), '') <> 'true' THEN
      RAISE EXCEPTION 'INVALID_STATUS: المصروف بيتنشأ pending وبلا قرار — القرار من مسار القرار، وتحميل صفوف معتمدة عبر import_decided_expense بس'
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

  PERFORM set_config('app.attempt_id', NEW.decision_attempt_id::text, true);
  PERFORM set_config('app.decision_path', '', true);

  RETURN NEW;
END;
$function$;

-- ---------------------------------------------------------------------------
-- 1c. The repair step is idempotent, on the same guard
-- ---------------------------------------------------------------------------
-- With the unique index in place, a second repair of an already-posted expense would fail.
-- A repair is supposed to be repeatable, so it returns the journal that exists. The index is
-- still the guard: two callers racing end with one journal, and the loser returns it.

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

  -- Idempotent: a repair on an expense that already has its journal returns that journal
  -- instead of writing a second one. The unique index below is what makes this safe when two
  -- callers race: the loser catches the violation and returns the winner's row.
  SELECT id INTO v_journal
    FROM public.journals
   WHERE source_type = 'expense' AND source_id = p_expense_id
   LIMIT 1;
  IF v_journal IS NOT NULL THEN
    RETURN v_journal;
  END IF;

  BEGIN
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
  EXCEPTION WHEN unique_violation THEN
    SELECT id INTO v_journal
      FROM public.journals
     WHERE source_type = 'expense' AND source_id = p_expense_id
     LIMIT 1;
  END;

  RETURN v_journal;
END;
$function$;

REVOKE ALL ON FUNCTION public.repair_expense_posting(uuid, uuid, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.repair_expense_posting(uuid, uuid, uuid) FROM anon;
REVOKE ALL ON FUNCTION public.repair_expense_posting(uuid, uuid, uuid) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.repair_expense_posting(uuid, uuid, uuid) TO service_role;

-- ---------------------------------------------------------------------------
-- 1d. The effect function verifies a journal it did not write
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.expense_effect_sync(p_expense_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_exp    public.expenses%ROWTYPE;
  v_moved  integer := 0;
  v_journal jsonb := NULL;
  v_journal_total numeric;
BEGIN
  SELECT * INTO v_exp FROM public.expenses WHERE id = p_expense_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'NOT_FOUND: المصروف غير موجود' USING ERRCODE = 'P0002';
  END IF;

  IF v_exp.status = 'approved' THEN
    IF v_exp.payment_method = 'cash' AND v_exp.register_id IS NULL THEN
      RAISE EXCEPTION 'CASH_MOVEMENT_REQUIRED: اعتماد مصروف نقدي لازم يكون له صندوق — اختار الصندوق الأول'
        USING ERRCODE = '23514';
    END IF;

    IF v_exp.register_id IS NOT NULL THEN
      UPDATE public.cash_transactions t
         SET amount = v_exp.amount,
             tenant_id = v_exp.tenant_id,
             register_id = v_exp.register_id
       WHERE t.reference_type = 'expense' AND t.reference_id = v_exp.id;
      GET DIAGNOSTICS v_moved = ROW_COUNT;

      IF v_moved = 0 THEN
        INSERT INTO public.cash_transactions (
          tenant_id, register_id, transaction_type, amount, balance_after,
          reference_type, reference_id, description, created_by, transaction_number
        ) VALUES (
          v_exp.tenant_id, v_exp.register_id, 'expense', v_exp.amount, 0,
          'expense', v_exp.id,
          'مصروف: ' || COALESCE(v_exp.description, v_exp.expense_number), v_exp.approved_by,
          'TXN-' || to_char(clock_timestamp(),'YYYYMMDDHH24MISSMS') || '-' || substr(replace(gen_random_uuid()::text,'-',''),1,6)
        );
        v_moved := 1;
      END IF;
    END IF;

    v_journal := public.create_journal_for_expense(v_exp.id);

    -- A journal that already exists is verified, not trusted. The two writers pick accounts
    -- differently — create_journal_for_expense goes through posting_account_map, the repair path
    -- posts account codes through post_document_atomic — so "a journal exists" is not "the
    -- journal is right". If its total disagrees with the row, this fails instead of returning a
    -- journal that describes a different amount. The column is read through to_jsonb because
    -- the total column is named differently across schemas.
    IF v_journal IS NOT NULL AND (v_journal->>'journal_id') IS NOT NULL THEN
      SELECT coalesce((to_jsonb(j)->>'total_debit')::numeric, (to_jsonb(j)->>'total_amount')::numeric)
        INTO v_journal_total
        FROM public.journals j
       WHERE j.id = (v_journal->>'journal_id')::uuid;

      IF v_journal_total IS NOT NULL AND v_journal_total IS DISTINCT FROM v_exp.amount THEN
        RAISE EXCEPTION 'JOURNAL_MISMATCH: القيد الموجود لمصروف % إجماليه % والمبلغ % — مش هيتقبل كأثر صحيح',
          v_exp.expense_number, v_journal_total, v_exp.amount
          USING ERRCODE = '23514';
      END IF;
    END IF;
  ELSE
    DELETE FROM public.cash_transactions t
     WHERE t.reference_type = 'expense' AND t.reference_id = v_exp.id;
    GET DIAGNOSTICS v_moved = ROW_COUNT;
  END IF;

  RETURN jsonb_build_object(
    'expense_id', v_exp.id,
    'status', v_exp.status,
    'cash_rows', v_moved,
    'journal', v_journal
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.expense_effect_sync(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.expense_effect_sync(uuid) FROM anon;
REVOKE ALL ON FUNCTION public.expense_effect_sync(uuid) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.expense_effect_sync(uuid) TO service_role;

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. The privilege audit, with default ACLs and ownership
-- ---------------------------------------------------------------------------

DROP VIEW IF EXISTS public.expense_decision_security_audit;
DROP VIEW IF EXISTS public.expense_privilege_audit;

CREATE VIEW public.expense_privilege_audit AS
WITH RECURSIVE objects AS (
  SELECT c.oid, c.relname AS object_name,
         CASE WHEN c.relkind = 'r' THEN 'table' WHEN c.relkind = 'v' THEN 'view' ELSE c.relkind::text END AS object_kind,
         'relation'::text AS object_class, c.relowner AS owner_oid
    FROM pg_class c
   WHERE c.relnamespace = 'public'::regnamespace
     AND c.relname IN ('expenses','cash_transactions','journals','journal_entries','activity_logs','audit_trail')
  UNION ALL
  SELECT p.oid, p.proname, 'function', 'function', p.proowner
    FROM pg_proc p
   WHERE p.pronamespace = 'public'::regnamespace
     AND p.proname IN ('decide_expense','import_decided_expense','expense_effect_sync',
                       'repair_expense_posting','create_journal_for_expense')
),
grants AS (
  SELECT o.object_name, o.object_kind, g.grantee, g.privilege_type,
         NULL::text AS column_name, 'object ACL'::text AS grant_source
    FROM objects o
    CROSS JOIN LATERAL aclexplode((SELECT c.relacl FROM pg_class c WHERE c.oid = o.oid)) g
   WHERE o.object_class = 'relation'
  UNION ALL
  SELECT o.object_name, o.object_kind, g.grantee, g.privilege_type, a.attname, 'column ACL'
    FROM objects o
    JOIN pg_attribute a ON a.attrelid = o.oid AND a.attnum > 0 AND NOT a.attisdropped
    CROSS JOIN LATERAL aclexplode(a.attacl) g
   WHERE o.object_class = 'relation'
  UNION ALL
  SELECT o.object_name, 'function', g.grantee, g.privilege_type, NULL, 'function ACL'
    FROM objects o
    CROSS JOIN LATERAL aclexplode((SELECT p.proacl FROM pg_proc p WHERE p.oid = o.oid)) g
   WHERE o.object_class = 'function'
  UNION ALL
  -- Ownership: the owner holds every privilege without any ACL entry.
  SELECT o.object_name, o.object_kind, o.owner_oid, 'OWNER', NULL, 'ownership'
    FROM objects o
  UNION ALL
  -- Default privileges: what a role will hold on the next table created in public, whether or
  -- not this table's ACL says anything about it.
  SELECT d.obj, 'table', g.grantee, g.privilege_type, NULL, 'default ACL'
    FROM (
      SELECT 'default privileges for new tables in public'::text AS obj, defaclacl
        FROM pg_default_acl
       WHERE defaclnamespace = 'public'::regnamespace AND defaclobjtype = 'r'
    ) d
    CROSS JOIN LATERAL aclexplode(d.defaclacl) g
),
reach AS (
  SELECT m.member AS role_oid, m.roleid AS via_oid FROM pg_auth_members m
  UNION
  SELECT r.role_oid, m.roleid FROM reach r JOIN pg_auth_members m ON m.member = r.via_oid
)
SELECT
  rl.rolname AS role_name,
  g.object_name,
  g.object_kind,
  g.privilege_type AS privilege,
  g.column_name,
  CASE WHEN g.grantee = 0 THEN 'PUBLIC' ELSE g.grant_source END AS grant_source,
  CASE WHEN g.grantee = 0 THEN 'PUBLIC'
       WHEN g.grantee = rl.oid THEN rl.rolname
       ELSE (SELECT r2.rolname FROM pg_roles r2 WHERE r2.oid = g.grantee) END AS granted_to,
  (g.grantee = 0
   OR g.grantee = rl.oid
   OR EXISTS (SELECT 1 FROM reach r WHERE r.role_oid = rl.oid AND r.via_oid = g.grantee)) AS effective
FROM grants g
CROSS JOIN pg_roles rl
WHERE rl.rolname !~ '^pg_';

COMMENT ON VIEW public.expense_privilege_audit IS
  'Every source of privilege on the expense objects and decision functions: object ACL, column ACL, function ACL, PUBLIC, ownership, and default privileges for future tables — expanded across roles and role membership. Absence of a row is not proof that no grant exists (superusers bypass this, and ownership is listed, not exhaustive).';

CREATE VIEW public.expense_decision_security_audit AS
SELECT role_name, object_name, object_kind, privilege, column_name, grant_source, granted_to
FROM public.expense_privilege_audit
WHERE effective
  AND (
    (object_name = 'expenses'
     AND privilege IN ('INSERT','UPDATE','OWNER')
     AND (column_name IS NULL
          OR column_name IN ('status','approved_by','rejection_reason','decision_by',
                             'decision_at','original_decision_by','decision_attempt_id')))
    OR (object_kind = 'function'
        AND object_name IN ('decide_expense','import_decided_expense','expense_effect_sync','repair_expense_posting')
        AND privilege IN ('EXECUTE','OWNER'))
  );

COMMENT ON VIEW public.expense_decision_security_audit IS
  'Rows that must never reach anon or authenticated: a decision column they can write, a table-level write grant on expenses, or a decision function they can execute.';


-- ---------------------------------------------------------------------------
-- 1b. The two journal writers share one guard: the database refuses a duplicate
-- ---------------------------------------------------------------------------
-- The journal for a decision is written by the edge function's repair step and by
-- expense_effect_sync. Two writers with two opinions is how a decision ends up with two
-- journals and two movements. The guard is an index, not a convention: the second write
-- fails, whichever one it is.

CREATE UNIQUE INDEX IF NOT EXISTS ux_journals_expense_source
  ON public.journals (source_type, source_id)
  WHERE source_type = 'expense' AND source_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS ux_cash_transactions_expense_reference
  ON public.cash_transactions (reference_type, reference_id)
  WHERE reference_type = 'expense' AND reference_id IS NOT NULL;

COMMENT ON INDEX public.ux_journals_expense_source IS
  'One journal per expense, whichever writer gets there first.';
COMMENT ON INDEX public.ux_cash_transactions_expense_reference IS
  'One cash movement per expense, whichever writer gets there first.';

-- Before applying, a duplicate would make this migration fail (loudly, on purpose). This is
-- the query that shows what would fail:
--   select source_id, count(*) from public.journals
--    where source_type='expense' group by 1 having count(*) > 1;
--   select reference_id, count(*) from public.cash_transactions
--    where reference_type='expense' group by 1 having count(*) > 1;

-- ---------------------------------------------------------------------------
-- 2. Decided rows: measured, not assumed
-- ---------------------------------------------------------------------------

CREATE OR REPLACE VIEW public.expense_decision_integrity_audit AS
SELECT f.*,
       CASE
         -- Something contradicts the row: the effect exists and disagrees, or an approved cash
         -- expense has no movement at all.
         WHEN f.cash_amount_mismatch OR f.cash_register_mismatch OR f.cash_missing THEN 'violation'
         -- Missing evidence about the decision itself: UNKNOWN, not healthy.
         WHEN f.decided_without_actor OR f.decided_without_attempt THEN 'unknown'
         -- Legitimate non-applicability, kept apart from missing evidence: a rejection is not
         -- expected to have a journal or a movement.
         WHEN f.status = 'rejected' THEN 'not_applicable'
         -- Approved with no journal: evidence missing.
         WHEN f.journal_rows = 0 THEN 'unknown'
         ELSE 'ok'
       END AS integrity_status
FROM (
  SELECT
    e.id AS expense_id,
    e.expense_number,
    e.status,
    e.decision_by,
    e.decision_at,
    e.decision_attempt_id,
    e.original_decision_by,
    COALESCE(c.cash_rows, 0)      AS cash_rows,
    COALESCE(j.journal_rows, 0)   AS journal_rows,
    (e.status <> 'pending' AND e.decision_by IS NULL)            AS decided_without_actor,
    (e.status <> 'pending' AND e.decision_attempt_id IS NULL)    AS decided_without_attempt,
    (e.status <> 'pending' AND e.original_decision_by IS NULL)   AS decided_without_original,
    (e.status = 'approved' AND e.register_id IS NOT NULL AND COALESCE(c.cash_rows,0) = 0) AS cash_missing,
    (e.status = 'approved' AND COALESCE(j.journal_rows,0) = 0)   AS journal_missing,
    (e.status = 'approved' AND COALESCE(c.amount_mismatch, false)) AS cash_amount_mismatch,
    (e.status = 'approved' AND COALESCE(c.register_mismatch, false)) AS cash_register_mismatch,
    (e.decision_at IS NOT NULL AND e.updated_at > e.decision_at) AS touched_after_decision
  FROM public.expenses e
  LEFT JOIN (
    SELECT t.reference_id,
           count(*) AS cash_rows,
           bool_or(t.amount IS DISTINCT FROM e2.amount) AS amount_mismatch,
           bool_or(t.register_id IS DISTINCT FROM e2.register_id) AS register_mismatch
      FROM public.cash_transactions t
      JOIN public.expenses e2 ON e2.id = t.reference_id
     WHERE t.reference_type = 'expense'
     GROUP BY t.reference_id
  ) c ON c.reference_id = e.id
  LEFT JOIN (
    SELECT j.source_id, count(*) AS journal_rows
      FROM public.journals j
     WHERE j.source_type = 'expense'
     GROUP BY j.source_id
  ) j ON j.source_id = e.id
  WHERE e.status <> 'pending'
) f;

COMMENT ON VIEW public.expense_decision_integrity_audit IS
  'Per decided expense: violation (an effect exists and disagrees, or an approved cash expense has none), unknown (evidence is missing: no recorded decider, no attempt id, or an approved row with no journal), not_applicable (a rejection, not expected to have a journal or movement), or ok. ok means nothing contradicts the row; it does NOT prove the journal content, its lines or the drawer balance. touched_after_decision is a hint, not proof of what changed.';

-- ---------------------------------------------------------------------------
-- 3. The gate
-- ---------------------------------------------------------------------------

CREATE OR REPLACE VIEW public.expense_decision_gate AS
SELECT 'privilege'::text AS check_name,
       jsonb_build_object(
         'role', role_name, 'object', object_name, 'object_kind', object_kind,
         'privilege', privilege, 'column', column_name,
         'source', grant_source, 'granted_to', granted_to
       ) AS detail
  FROM public.expense_decision_security_audit
 WHERE role_name IN ('anon','authenticated');

COMMENT ON VIEW public.expense_decision_gate IS
  'Must return zero rows: a privilege that lets anon or authenticated write a decision or execute a decision function. It reads the live catalogue, not a comment. It is NOT a statement that every decided expense has a journal — see expense_decision_integrity_audit, which reports that and is expected to have rows: in this tree the journal for a decision is written by the edge function''s repair step and by expense_effect_sync, not by decide_expense() itself.';

REVOKE ALL ON public.expense_privilege_audit FROM anon;
REVOKE ALL ON public.expense_decision_security_audit FROM anon;
REVOKE ALL ON public.expense_decision_integrity_audit FROM anon;
REVOKE ALL ON public.expense_decision_gate FROM anon;
GRANT SELECT ON public.expense_privilege_audit TO authenticated, service_role;
GRANT SELECT ON public.expense_decision_security_audit TO authenticated, service_role;
GRANT SELECT ON public.expense_decision_integrity_audit TO authenticated, service_role;
GRANT SELECT ON public.expense_decision_gate TO authenticated, service_role;

COMMIT;
