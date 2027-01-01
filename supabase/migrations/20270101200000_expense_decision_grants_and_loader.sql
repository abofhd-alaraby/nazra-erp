-- 20270101200000_expense_decision_grants_and_loader.sql
--
-- The column REVOKE in 20270101190000 does not do what it says. In PostgreSQL a table-level
-- UPDATE grant covers every column, and a column-level REVOKE does not remove it: the
-- privilege test passes if the role holds UPDATE on the table, which Supabase's default
-- grants give to authenticated. So the decision columns were still writable by the API role
-- wherever that grant exists — the fix has to bound the grant, not the revoke.
--
--   1  TABLE UPDATE IS REVOKED, THEN GRANTED BACK COLUMN BY COLUMN, on the columns the
--      application actually writes. The order matters: REVOKE at table level also drops any
--      column-level grants for that privilege, so the column grants have to come after it.
--      The list is computed from the catalogue minus the decision columns, so a column added
--      later is not silently writable.
--   2  A LOADER EXISTS. 20270101190000 allowed a decided INSERT from a service-role claim,
--      but that claim is a value the connection states about itself, and nothing in the
--      repository ever loaded a decided row — a dead condition replacing a dead marker.
--      public.import_decided_expense() is the entry point: EXECUTE is granted to service_role
--      only, which is a privilege a client cannot grant itself, and it records the actor it
--      is given as the decision's actor. There is no claim check anywhere: one real control
--      beats two where one of them is decorative.
--   3  INSERT IS BOUNDED THE SAME WAY. The guard in 20270101180000 lets a decided INSERT
--      through when app.import = 'true', and any role may set that GUC, so on its own it is
--      not a control. With INSERT granted only on business columns, a client cannot put a
--      value into status at all, and the loader runs as the migration owner.
--
-- Not applied to any database.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. UPDATE on expenses: the business columns only
-- ---------------------------------------------------------------------------

DO $$
DECLARE
  v_cols text;
BEGIN
  SELECT string_agg(quote_ident(c.column_name), ', ' ORDER BY c.ordinal_position)
    INTO v_cols
    FROM information_schema.columns c
   WHERE c.table_schema = 'public'
     AND c.table_name = 'expenses'
     AND c.column_name NOT IN (
       'status', 'approved_by', 'rejection_reason',
       'decision_by', 'decision_at', 'original_decision_by', 'decision_attempt_id'
     );

  EXECUTE 'REVOKE UPDATE ON public.expenses FROM anon, authenticated';
  IF v_cols IS NOT NULL THEN
    EXECUTE format('GRANT UPDATE (%s) ON public.expenses TO authenticated', v_cols);
  END IF;
END $$;

COMMENT ON TABLE public.expenses IS
  'UPDATE and INSERT are granted column by column: the decision columns are not in the grant. The decision is public.decide_expense(); loading is public.import_decided_expense().';

-- ---------------------------------------------------------------------------
-- 1b. INSERT on expenses: the business columns only
-- ---------------------------------------------------------------------------

DO $$
DECLARE
  v_cols text;
BEGIN
  SELECT string_agg(quote_ident(c.column_name), ', ' ORDER BY c.ordinal_position)
    INTO v_cols
    FROM information_schema.columns c
   WHERE c.table_schema = 'public'
     AND c.table_name = 'expenses'
     AND c.column_name NOT IN (
       'status', 'approved_by', 'rejection_reason',
       'decision_by', 'decision_at', 'original_decision_by', 'decision_attempt_id'
     );

  EXECUTE 'REVOKE INSERT ON public.expenses FROM anon, authenticated';
  IF v_cols IS NOT NULL THEN
    EXECUTE format('GRANT INSERT (%s) ON public.expenses TO authenticated', v_cols);
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 2. The loader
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

  RETURN v_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.import_decided_expense(uuid, text, numeric, text, text, uuid, uuid, uuid, date, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.import_decided_expense(uuid, text, numeric, text, text, uuid, uuid, uuid, date, text) FROM anon;
REVOKE ALL ON FUNCTION public.import_decided_expense(uuid, text, numeric, text, text, uuid, uuid, uuid, date, text) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.import_decided_expense(uuid, text, numeric, text, text, uuid, uuid, uuid, date, text) TO service_role;

COMMENT ON FUNCTION public.import_decided_expense(uuid, text, numeric, text, text, uuid, uuid, uuid, date, text) IS
  'The one entry point for loading an already-decided expense. Service-role only; records the actor it is given as the decision actor.';

-- ---------------------------------------------------------------------------
-- 3. The check to run after applying
-- ---------------------------------------------------------------------------

CREATE OR REPLACE VIEW public.expense_decision_grant_audit AS
SELECT
  c.column_name,
  has_column_privilege('authenticated', 'public.expenses', c.column_name, 'UPDATE') AS api_can_update,
  has_column_privilege('authenticated', 'public.expenses', c.column_name, 'INSERT') AS api_can_insert
FROM information_schema.columns c
WHERE c.table_schema = 'public' AND c.table_name = 'expenses';

COMMENT ON VIEW public.expense_decision_grant_audit IS
  'Post-apply check: every decision column must show api_can_update = false and api_can_insert = false.';

REVOKE ALL ON public.expense_decision_grant_audit FROM anon;
GRANT SELECT ON public.expense_decision_grant_audit TO authenticated, service_role;

COMMIT;
