-- expense_decision_gate.sql
--
-- The check that has to be run, not read. It reads the live catalogue through
-- public.expense_decision_gate and fails if anything lets anon or authenticated write a
-- decision, or execute a decision function.
--
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/expense_decision_gate.sql
--
-- What a pass means: at the moment it ran, no grant reachable by those two roles — direct,
-- column, table, function, PUBLIC, inherited, or default privilege — allowed that write.
-- What it does not mean: that the database has no other way in. A superuser and the table
-- owner bypass every check, and this view lists ownership rather than proving it harmless.

BEGIN;

DO $$
DECLARE
  v_rows   integer;
  v_detail text;
BEGIN
  SELECT count(*) INTO v_rows FROM public.expense_decision_gate;
  IF v_rows > 0 THEN
    SELECT string_agg(check_name || ': ' || detail::text, E'\n') INTO v_detail
      FROM public.expense_decision_gate;
    RAISE EXCEPTION 'GATE FAILED: % row(s)%', v_rows, E'\n' || v_detail;
  END IF;
  RAISE NOTICE 'GATE PASSED: no privilege lets anon or authenticated write a decision';
END $$;

ROLLBACK;
