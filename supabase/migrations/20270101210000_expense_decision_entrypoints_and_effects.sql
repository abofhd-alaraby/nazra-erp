-- 20270101210000_expense_decision_entrypoints_and_effects.sql
--
-- Review round 3 on #106. Four things this file closes, and one it deliberately does not.
--
--   1  ONE DECISION PATH. public.approve_expense_posted(uuid) was a second writer of the
--      decision with no caller anywhere in the tree — the edge function calls
--      decide_expense(). Keeping it meant two copies of one rule, which is what this whole
--      change set exists to remove. It is dropped, together with its row in the writer
--      allowlist. If something outside the tree still calls it, it now fails loudly at the
--      missing function instead of quietly writing a decision under a different rule.
--
--   2  A DECIDED ROW IS FROZEN. Everything that changes what the decision means — amount,
--      payment_method, register_id, expense_date, supplier_id, category_id, tenant_id,
--      expense_number, and created_by (the self-decision rule is evaluated against it) —
--      is refused once the row is approved or rejected. Before this, register_id could be
--      moved on an approved expense: the cash movement stayed in the old drawer and nothing
--      followed it. That is a silent cash transfer, not a data correction. description and
--      receipt_url stay editable.
--
--   3  THE EFFECT HAS ONE FUNCTION. public.expense_effect_sync(uuid) makes the cash movement
--      and the journal match the row as it stands: it inserts the movement if it is missing,
--      corrects it if it drifted, and removes it when the row is no longer approved. It is
--      idempotent. The loader calls it, because a loaded approved row previously got no
--      movement at all: trg_sync_expense_cash_movement is AFTER UPDATE OF status, and an
--      INSERT never fires it.
--
--   4  THE CATALOGUE CHECK COVERS THE LEVELS IT CLAIMED. public.expense_privilege_audit
--      expands the real ACLs (relacl, attacl, proacl) with aclexplode, expands role
--      membership, and reports the grant's source: PUBLIC, object ACL, column ACL, or
--      inherited through a role. public.expense_decision_security_audit narrows it to the
--      decision columns and the decision functions.
--
-- NOT CLOSED, and not claimed: correcting a decided expense has no supported route. The row
-- is frozen and the refusal is loud; a reversal would have to be a third action inside
-- decide_expense() so that it goes through the same guard, and that is not in this file.
-- Reversing a posted journal is not automated anywhere either.
--
-- Not applied to any database.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. approve_expense_posted: gone
-- ---------------------------------------------------------------------------

DROP FUNCTION IF EXISTS public.approve_expense_posted(uuid);

DO $$
BEGIN
  IF to_regclass('private.writer_allowlist') IS NOT NULL THEN
    DELETE FROM private.writer_allowlist WHERE fn = 'approve_expense_posted';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 2. A decided row is frozen
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.assert_decided_expense_immutable()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_field text;
BEGIN
  IF OLD.status IS NULL OR OLD.status = 'pending' THEN
    RETURN NEW;
  END IF;

  v_field := CASE
    WHEN NEW.amount         IS DISTINCT FROM OLD.amount         THEN 'amount'
    WHEN NEW.payment_method IS DISTINCT FROM OLD.payment_method THEN 'payment_method'
    WHEN NEW.register_id    IS DISTINCT FROM OLD.register_id    THEN 'register_id'
    WHEN NEW.expense_date   IS DISTINCT FROM OLD.expense_date   THEN 'expense_date'
    WHEN NEW.supplier_id    IS DISTINCT FROM OLD.supplier_id    THEN 'supplier_id'
    WHEN NEW.category_id    IS DISTINCT FROM OLD.category_id    THEN 'category_id'
    WHEN NEW.tenant_id      IS DISTINCT FROM OLD.tenant_id      THEN 'tenant_id'
    WHEN NEW.expense_number IS DISTINCT FROM OLD.expense_number THEN 'expense_number'
    WHEN NEW.created_by     IS DISTINCT FROM OLD.created_by     THEN 'created_by'
  END;

  IF v_field IS NOT NULL THEN
    RAISE EXCEPTION 'DECIDED_EXPENSE_FROZEN: المصروف % متخذ فيه قرار (%) — تغيير % مرفوض. التصحيح محتاج عكس القرار الأول', OLD.expense_number, OLD.status, v_field
      USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END;
$function$;

COMMENT ON FUNCTION public.assert_decided_expense_immutable() IS
  'Freezes every field that changes what a decision means, once the row is approved or rejected. description and receipt_url stay editable.';

DROP TRIGGER IF EXISTS trg_expense_decided_freeze ON public.expenses;
CREATE TRIGGER trg_expense_decided_freeze
  BEFORE UPDATE ON public.expenses
  FOR EACH ROW
  EXECUTE FUNCTION public.assert_decided_expense_immutable();

-- ---------------------------------------------------------------------------
-- 3. The effect has one function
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

COMMENT ON FUNCTION public.expense_effect_sync(uuid) IS
  'Makes the cash movement and the journal match the row: idempotent, used by the loader and by the repair path. Service-role only.';

-- ---------------------------------------------------------------------------
-- 4. The loader drives the same effect
-- ---------------------------------------------------------------------------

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

  -- The actor the row will be attributed to. Recorded here, read by the guard, which is what
  -- writes approved_by / decision_by. The proof that this is a trusted load is the EXECUTE
  -- grant on this function: service_role only, a privilege a client cannot grant itself.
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

  -- An INSERT never fires trg_sync_expense_cash_movement (AFTER UPDATE OF status), so the
  -- loaded row would have had no movement and no journal. Same effect function as everything else.
  PERFORM public.expense_effect_sync(v_id);

  RETURN v_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.import_decided_expense(uuid, text, numeric, text, text, uuid, uuid, uuid, date, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.import_decided_expense(uuid, text, numeric, text, text, uuid, uuid, uuid, date, text) FROM anon;
REVOKE ALL ON FUNCTION public.import_decided_expense(uuid, text, numeric, text, text, uuid, uuid, uuid, date, text) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.import_decided_expense(uuid, text, numeric, text, text, uuid, uuid, uuid, date, text) TO service_role;

-- ---------------------------------------------------------------------------
-- 5. The catalogue check: every level, with the grant's source
-- ---------------------------------------------------------------------------

CREATE OR REPLACE VIEW public.expense_privilege_audit AS
WITH RECURSIVE objects AS (
  SELECT c.oid, c.relname AS object_name,
         CASE WHEN c.relkind = 'r' THEN 'table' WHEN c.relkind = 'v' THEN 'view' ELSE c.relkind::text END AS object_kind,
         'relation'::text AS object_class
    FROM pg_class c
   WHERE c.relnamespace = 'public'::regnamespace
     AND c.relname IN ('expenses','cash_transactions','journals','journal_entries','activity_logs','audit_trail')
  UNION ALL
  SELECT p.oid, p.proname, 'function', 'function'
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
  'Every ACL entry on the expense objects and the decision functions, expanded across roles and role membership, with the grant source (PUBLIC, object ACL, column ACL, function ACL). effective = the role holds it, directly or through membership.';

CREATE OR REPLACE VIEW public.expense_decision_security_audit AS
SELECT role_name, object_name, object_kind, privilege, column_name, grant_source, granted_to
FROM public.expense_privilege_audit
WHERE effective
  AND (
    (object_name = 'expenses'
     AND privilege IN ('INSERT','UPDATE')
     -- A table-level grant covers every column, decision columns included, so it is a leak
     -- in its own right: column_name IS NULL is the table-level entry.
     AND (column_name IS NULL
          OR column_name IN ('status','approved_by','rejection_reason','decision_by',
                             'decision_at','original_decision_by','decision_attempt_id')))
    OR (object_kind = 'function'
        AND object_name IN ('decide_expense','import_decided_expense','expense_effect_sync','repair_expense_posting')
        AND privilege = 'EXECUTE')
  );

COMMENT ON VIEW public.expense_decision_security_audit IS
  'The rows that must never show anon or authenticated: a decision column they can write, a table-level write grant on expenses (column_name IS NULL), or a decision function they can execute.';

CREATE OR REPLACE VIEW public.expense_rls_audit AS
SELECT policyname, permissive, roles, cmd, qual, with_check
  FROM pg_policies
 WHERE schemaname = 'public' AND tablename = 'expenses';

COMMENT ON VIEW public.expense_rls_audit IS
  'Row-level policies on expenses: RLS grants rows, never columns.';

REVOKE ALL ON public.expense_privilege_audit FROM anon;
REVOKE ALL ON public.expense_decision_security_audit FROM anon;
REVOKE ALL ON public.expense_rls_audit FROM anon;
GRANT SELECT ON public.expense_privilege_audit TO authenticated, service_role;
GRANT SELECT ON public.expense_decision_security_audit TO authenticated, service_role;
GRANT SELECT ON public.expense_rls_audit TO authenticated, service_role;

COMMIT;
