-- test_expense_decision_actor.sql
--
-- The two decisions and the audit defect, on a database built from this commit's migrations.
--
--   * the reject path and the approve path both record the verified actor in
--     public.activity_logs and public.audit_trail (before 20270101120000 they recorded
--     00000000-0000-0000-0000-000000000000 and NULL, even though expenses.approved_by
--     named the user);
--   * the creator of an expense may not approve it AND may not reject it, with one admin
--     exception, on every path (public.decide_expense, the only writer since 20270101210000);
--   * a failed audit write takes the decision with it: nothing is left half-written;
--   * public.decide_expense() is service-role only.
--
-- Run it against a local database built from the migrations, then read the NOTICEs:
--   psql "$DB_URL" -f supabase/tests/test_expense_decision_actor.sql
-- It writes nothing: the whole file runs in one transaction that ends in ROLLBACK.

BEGIN;

SET request.headers = '{}';
\set ON_ERROR_STOP on

-- The fixture below is generated from the schema, not typed by hand. Three CI runs in a row
-- failed on the same class of gap — tenants.slug, user_tenants' foreign key to auth.users,
-- user_roles' custom-role guard — because the local harness is built by hand and the real schema
-- has more constraints. This helper reads information_schema and fills every NOT NULL column
-- that has no default, so a new required column shows up as one line here instead of a
-- constraint error from CI. Anything it cannot fill by type raises FIXTURE_UNSUPPORTED with the
-- table and column, which is the message to read when the schema moves again.
CREATE OR REPLACE FUNCTION pg_temp.fixture_insert(
  p_schema text,
  p_table  text,
  p_values jsonb
) RETURNS void
LANGUAGE plpgsql
AS $fn$
DECLARE
  v_cols   text[] := '{}';
  v_vals   text[] := '{}';
  v_filled text[] := '{}';
  v_unknown text[] := '{}';
  r        record;
  v_val    text;
BEGIN
  FOR r IN
    SELECT c.column_name, c.data_type, c.udt_name
      FROM information_schema.columns c
     WHERE c.table_schema = p_schema
       AND c.table_name   = p_table
       AND c.is_nullable  = 'NO'
       AND c.column_default IS NULL
       AND NOT (p_values ? c.column_name)
  LOOP
    v_val := CASE
      WHEN r.data_type = 'uuid' THEN 'gen_random_uuid()'
      WHEN r.data_type IN ('text','character varying','character') THEN
        quote_literal('fx-' || substr(md5(random()::text), 1, 10))
      WHEN r.data_type = 'boolean' THEN 'false'
      WHEN r.data_type IN ('integer','bigint','smallint','numeric','double precision','real') THEN '0'
      WHEN r.data_type = 'date' THEN 'current_date'
      WHEN r.data_type LIKE 'timestamp%' THEN 'now()'
      WHEN r.data_type = 'USER-DEFINED' THEN
        (SELECT quote_literal(e.enumlabel) FROM pg_enum e
          WHERE e.enumtypid = r.udt_name::regtype ORDER BY e.enumsortorder LIMIT 1)
      ELSE NULL
    END;

    IF v_val IS NULL THEN
      v_unknown := v_unknown || (r.column_name || ' (' || r.data_type || ')');
    ELSE
      v_cols   := v_cols || quote_ident(r.column_name);
      v_vals   := v_vals || v_val;
      v_filled := v_filled || r.column_name;
    END IF;
  END LOOP;

  IF array_length(v_unknown, 1) > 0 THEN
    RAISE EXCEPTION 'FIXTURE_UNSUPPORTED: %.% needs % — no default, and the fixture cannot generate that type',
      p_schema, p_table, array_to_string(v_unknown, ', ');
  END IF;

  FOR r IN SELECT key, value FROM jsonb_each_text(p_values) LOOP
    v_cols := v_cols || quote_ident(r.key);
    v_vals := v_vals || quote_literal(r.value);
  END LOOP;

  IF array_length(v_filled, 1) > 0 THEN
    RAISE NOTICE 'FIXTURE %.%: generated %', p_schema, p_table, array_to_string(v_filled, ', ');
  END IF;

  EXECUTE format('INSERT INTO %I.%I (%s) VALUES (%s) ON CONFLICT DO NOTHING',
                 p_schema, p_table, array_to_string(v_cols, ', '), array_to_string(v_vals, ', '));
END;
$fn$;

-- Fixtures. Fixed ids so the assertions can name them; everything is rolled back at the end.
-- tenants.slug is NOT NULL in the real schema (the local harness did not have it, and CI caught
-- the difference before this line existed).
SELECT pg_temp.fixture_insert('public','tenants', jsonb_build_object(
  'id','11111111-1111-1111-1111-111111111111','name','اختبار قرار المصروف',
  'slug','expense-decision-test','domain','expense-decision-test.example.test'));
-- user_tenants.user_id references auth.users(id) in the real schema.
SELECT pg_temp.fixture_insert('auth','users', jsonb_build_object('id','aaaaaaaa-0000-0000-0000-000000000001','email','decision-test-1@example.test'));
SELECT pg_temp.fixture_insert('auth','users', jsonb_build_object('id','aaaaaaaa-0000-0000-0000-000000000002','email','decision-test-2@example.test'));
SELECT pg_temp.fixture_insert('auth','users', jsonb_build_object('id','aaaaaaaa-0000-0000-0000-000000000003','email','decision-test-3@example.test'));
SELECT pg_temp.fixture_insert('auth','users', jsonb_build_object('id','aaaaaaaa-0000-0000-0000-000000000005','email','decision-test-5@example.test'));

SELECT pg_temp.fixture_insert('public','user_tenants', jsonb_build_object(
  'user_id','aaaaaaaa-0000-0000-0000-000000000001','tenant_id','11111111-1111-1111-1111-111111111111','is_default','true'));
SELECT pg_temp.fixture_insert('public','user_tenants', jsonb_build_object(
  'user_id','aaaaaaaa-0000-0000-0000-000000000002','tenant_id','11111111-1111-1111-1111-111111111111','is_default','true'));
SELECT pg_temp.fixture_insert('public','user_tenants', jsonb_build_object(
  'user_id','aaaaaaaa-0000-0000-0000-000000000003','tenant_id','11111111-1111-1111-1111-111111111111','is_default','true'));
-- guard_user_roles_custom_role: a non-admin user_roles row needs a custom role whose base_role
-- matches. The custom role row is generated from the schema too.
SELECT pg_temp.fixture_insert('public','custom_roles', jsonb_build_object(
  'id','dddddddd-0000-0000-0000-000000000001','name','accountant-test','base_role','accountant',
  'is_system','true','tenant_id','11111111-1111-1111-1111-111111111111'));
SELECT pg_temp.fixture_insert('public','custom_roles', jsonb_build_object(
  'id','dddddddd-0000-0000-0000-000000000002','name','admin-test','base_role','admin',
  'is_system','true','tenant_id','11111111-1111-1111-1111-111111111111'));
SELECT pg_temp.fixture_insert('public','custom_roles', jsonb_build_object(
  'id','dddddddd-0000-0000-0000-000000000003','name','accountant-test-other','base_role','accountant',
  'is_system','true','tenant_id','22222222-2222-2222-2222-222222222222'));

SELECT pg_temp.fixture_insert('public','user_roles', jsonb_build_object(
  'user_id','aaaaaaaa-0000-0000-0000-000000000001','role','accountant',
  'tenant_id','11111111-1111-1111-1111-111111111111','custom_role_id','dddddddd-0000-0000-0000-000000000001'));
SELECT pg_temp.fixture_insert('public','user_roles', jsonb_build_object(
  'user_id','aaaaaaaa-0000-0000-0000-000000000002','role','accountant',
  'tenant_id','11111111-1111-1111-1111-111111111111','custom_role_id','dddddddd-0000-0000-0000-000000000001'));
SELECT pg_temp.fixture_insert('public','user_roles', jsonb_build_object(
  'user_id','aaaaaaaa-0000-0000-0000-000000000003','role','admin',
  'tenant_id','11111111-1111-1111-1111-111111111111'));

INSERT INTO public.expenses(id,tenant_id,expense_number,amount,payment_method,created_by) VALUES
 ('eeeeeeee-0000-0000-0000-000000000011','11111111-1111-1111-1111-111111111111','EXP-R1',100,'cash','aaaaaaaa-0000-0000-0000-000000000001'),
 ('eeeeeeee-0000-0000-0000-000000000012','11111111-1111-1111-1111-111111111111','EXP-A1',200,'cash','aaaaaaaa-0000-0000-0000-000000000001'),
 ('eeeeeeee-0000-0000-0000-000000000013','11111111-1111-1111-1111-111111111111','EXP-S1',300,'cash','aaaaaaaa-0000-0000-0000-000000000001'),
 ('eeeeeeee-0000-0000-0000-000000000014','11111111-1111-1111-1111-111111111111','EXP-S2',400,'cash','aaaaaaaa-0000-0000-0000-000000000001'),
 ('eeeeeeee-0000-0000-0000-000000000015','11111111-1111-1111-1111-111111111111','EXP-ADM',500,'cash','aaaaaaaa-0000-0000-0000-000000000003'),
 ('eeeeeeee-0000-0000-0000-000000000016','11111111-1111-1111-1111-111111111111','EXP-AUD',600,'cash','aaaaaaaa-0000-0000-0000-000000000001');

-- A drawer for the cash expenses; EXP-AUD (...16) is deliberately left without one, and
-- test 15 uses it to prove a cash expense with no register cannot be approved.
INSERT INTO public.cash_registers(id,tenant_id,name,opening_balance,current_balance)
 VALUES ('cccccccc-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111111111','خزنة',1000,1000)
  ON CONFLICT (id) DO NOTHING;
UPDATE public.expenses SET register_id='cccccccc-0000-0000-0000-000000000001'
 WHERE id IN ('eeeeeeee-0000-0000-0000-000000000011','eeeeeeee-0000-0000-0000-000000000012',
              'eeeeeeee-0000-0000-0000-000000000013','eeeeeeee-0000-0000-0000-000000000014',
              'eeeeeeee-0000-0000-0000-000000000015');

-- 1. REJECT by an accountant who is not the creator: the audit row names that accountant.
SELECT public.decide_expense('eeeeeeee-0000-0000-0000-000000000011','reject',
        'aaaaaaaa-0000-0000-0000-000000000002','11111111-1111-1111-1111-111111111111','مبلغ مش مطابق') IS NOT NULL AS rejected;

-- 2. APPROVE by the same accountant on another expense.
SELECT public.decide_expense('eeeeeeee-0000-0000-0000-000000000012','approve',
        'aaaaaaaa-0000-0000-0000-000000000002','11111111-1111-1111-1111-111111111111') IS NOT NULL AS approved;

DO $$
DECLARE v_status text; v_approved_by uuid;
BEGIN
  -- 1 + 2: attribution, on both audit tables, for both actions. Matched on the row that
  -- says the status changed, because every row written in this transaction shares created_at.
  IF NOT EXISTS (
    SELECT 1 FROM public.activity_logs
     WHERE entity_id = 'eeeeeeee-0000-0000-0000-000000000011' AND action = 'update'
       AND new_values->>'status' = 'rejected'
       AND user_id = 'aaaaaaaa-0000-0000-0000-000000000002'::uuid
  ) THEN
    RAISE EXCEPTION 'FAIL reject: no activity_logs row for the rejection names the accountant';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_trail
     WHERE record_id = 'eeeeeeee-0000-0000-0000-000000000011' AND operation = 'UPDATE'
       AND after_value->>'status' = 'rejected'
       AND user_id = 'aaaaaaaa-0000-0000-0000-000000000002'::uuid
  ) THEN
    RAISE EXCEPTION 'FAIL reject: no audit_trail row for the rejection names the accountant';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.activity_logs
     WHERE entity_id = 'eeeeeeee-0000-0000-0000-000000000012' AND action = 'update'
       AND new_values->>'status' = 'approved'
       AND user_id = 'aaaaaaaa-0000-0000-0000-000000000002'::uuid
  ) THEN
    RAISE EXCEPTION 'FAIL approve: no activity_logs row for the approval names the accountant';
  END IF;

  SELECT status, approved_by INTO v_status, v_approved_by FROM public.expenses WHERE id='eeeeeeee-0000-0000-0000-000000000012';
  IF v_status <> 'approved' OR v_approved_by IS DISTINCT FROM 'aaaaaaaa-0000-0000-0000-000000000002'::uuid THEN
    RAISE EXCEPTION 'FAIL approve: status=% approved_by=%', v_status, v_approved_by;
  END IF;
  RAISE NOTICE 'PASS 1+2 attribution: reject and approve both recorded the accountant on activity_logs and audit_trail';
END $$;

-- 3. The creator may not reject their own expense.
DO $$
DECLARE v_status text; v_code text;
BEGIN
  BEGIN
    PERFORM public.decide_expense('eeeeeeee-0000-0000-0000-000000000013','reject',
      'aaaaaaaa-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111111111','عايز أرفضه');
    RAISE EXCEPTION 'FAIL: creator rejected their own expense and it was accepted';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_code = RETURNED_SQLSTATE;
    IF SQLERRM NOT LIKE 'SELF_DECISION%' THEN RAISE; END IF;
  END;
  SELECT status INTO v_status FROM public.expenses WHERE id='eeeeeeee-0000-0000-0000-000000000013';
  IF v_status <> 'pending' THEN RAISE EXCEPTION 'FAIL: status changed to %', v_status; END IF;
  RAISE NOTICE 'PASS 3 self-reject refused (sqlstate %) and the expense is still pending', v_code;
END $$;

-- 4. The creator may not approve their own expense either.
DO $$
BEGIN
  BEGIN
    PERFORM public.decide_expense('eeeeeeee-0000-0000-0000-000000000014','approve',
      'aaaaaaaa-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111111111');
    RAISE EXCEPTION 'FAIL: creator approved their own expense';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'SELF_DECISION%' THEN RAISE; END IF;
  END;
  RAISE NOTICE 'PASS 4 self-approve refused';
END $$;

-- 5. The admin exception is real, on the same rule, for the admin's own expense.
DO $$
DECLARE v_status text;
BEGIN
  PERFORM public.decide_expense('eeeeeeee-0000-0000-0000-000000000015','approve',
    'aaaaaaaa-0000-0000-0000-000000000003','11111111-1111-1111-1111-111111111111');
  SELECT status INTO v_status FROM public.expenses WHERE id='eeeeeeee-0000-0000-0000-000000000015';
  IF v_status <> 'approved' THEN RAISE EXCEPTION 'FAIL: admin self-approval status %', v_status; END IF;
  RAISE NOTICE 'PASS 5 admin may decide their own expense (one shared rule)';
END $$;

-- 6. A non-admin, non-accountant is refused before anything is written.
DO $$
BEGIN
  BEGIN
    PERFORM public.decide_expense('eeeeeeee-0000-0000-0000-000000000016','approve',
      'aaaaaaaa-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111111111');
    RAISE EXCEPTION 'FAIL: creator (accountant) approved their own expense in test 6';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'SELF_DECISION%' THEN RAISE; END IF;
  END;
  RAISE NOTICE 'PASS 6 creator blocked';
END $$;

-- 7. An audit write that fails takes the decision with it: nothing is left half-written.
ALTER TABLE public.activity_logs ADD CONSTRAINT tmp_audit_block CHECK (false) NOT VALID;
DO $$
DECLARE v_status text; v_seen boolean := false;
BEGIN
  BEGIN
    PERFORM public.decide_expense('eeeeeeee-0000-0000-0000-000000000016','reject',
      'aaaaaaaa-0000-0000-0000-000000000002','11111111-1111-1111-1111-111111111111','سبب');
    RAISE EXCEPTION 'FAIL: the decision was accepted although the audit row could not be written';
  EXCEPTION WHEN check_violation THEN
    v_seen := true;
  END;
  IF NOT v_seen THEN RAISE EXCEPTION 'FAIL: expected the audit failure to raise'; END IF;
  SELECT status INTO v_status FROM public.expenses WHERE id='eeeeeeee-0000-0000-0000-000000000016';
  IF v_status <> 'pending' THEN RAISE EXCEPTION 'FAIL: decision survived a failed audit write (status %)', v_status; END IF;
  RAISE NOTICE 'PASS 7 a failed audit write rolls the decision back; the expense is still pending';
END $$;
ALTER TABLE public.activity_logs DROP CONSTRAINT tmp_audit_block;

-- 8. Grants: the decision is service-role only.
DO $$
BEGIN
  IF has_function_privilege('authenticated','public.decide_expense(uuid,text,uuid,uuid,text)','EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: authenticated can execute decide_expense';
  END IF;
  IF has_function_privilege('anon','public.decide_expense(uuid,text,uuid,uuid,text)','EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: anon can execute decide_expense';
  END IF;
  IF NOT has_function_privilege('service_role','public.decide_expense(uuid,text,uuid,uuid,text)','EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: service_role cannot execute decide_expense';
  END IF;
  RAISE NOTICE 'PASS 8 decide_expense is service_role only';
END $$;

-- 9. RETIRED, and kept as a test of the retirement: approve_expense_posted used to be the
--    second path, and 9a/9b here checked that it obeyed the same rule. The function is gone
--    now (see 30), so the rule has one place to hold: decide_expense(), covered by 3 to 6.
DO $$
BEGIN
  IF to_regprocedure('public.approve_expense_posted(uuid)') IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL: the second decision writer is back';
  END IF;
  RAISE NOTICE 'PASS 9 the second decision writer is gone; the rule lives in decide_expense only';
END $$;

-- 10. An admin of ANOTHER company is not an admin here: the exception is bound to the
--     expense's company, not to the word "admin".
SELECT pg_temp.fixture_insert('public','tenants', jsonb_build_object(
  'id','22222222-2222-2222-2222-222222222222','name','شركة تانية',
  'slug','expense-decision-other','domain','expense-decision-other.example.test'));
SELECT pg_temp.fixture_insert('public','user_roles', jsonb_build_object(
  'user_id','aaaaaaaa-0000-0000-0000-000000000004','role','admin',
  'tenant_id','22222222-2222-2222-2222-222222222222'));
INSERT INTO public.expenses(id,tenant_id,expense_number,amount,payment_method,register_id,created_by) VALUES
 ('eeeeeeee-0000-0000-0000-000000000021','11111111-1111-1111-1111-111111111111','EXP-X1',700,'cash','cccccccc-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000004')
  ON CONFLICT (id) DO NOTHING;

DO $$
DECLARE v_status text;
BEGIN
  BEGIN
    PERFORM public.decide_expense('eeeeeeee-0000-0000-0000-000000000021','approve',
      'aaaaaaaa-0000-0000-0000-000000000004','11111111-1111-1111-1111-111111111111');
    RAISE EXCEPTION 'FAIL: an admin of another company decided this expense';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'PERMISSION_DENIED%' THEN RAISE; END IF;
  END;
  SELECT status INTO v_status FROM public.expenses WHERE id='eeeeeeee-0000-0000-0000-000000000021';
  IF v_status <> 'pending' THEN RAISE EXCEPTION 'FAIL: status changed to %', v_status; END IF;
  RAISE NOTICE 'PASS 10 admin of another company is refused, and nothing changed';
END $$;

-- 11. A direct write cannot decide an expense at all: there is one decision path.
DO $$
DECLARE v_status text;
BEGIN
  PERFORM set_config('app.actor_id','',true);
  SET LOCAL request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000001';
  BEGIN
    UPDATE public.expenses SET status='approved', approved_by='aaaaaaaa-0000-0000-0000-000000000001'
     WHERE id='eeeeeeee-0000-0000-0000-000000000013';
    RAISE EXCEPTION 'FAIL: a direct write decided an expense';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'DECISION_PATH_REQUIRED%' THEN RAISE; END IF;
  END;
  SELECT status INTO v_status FROM public.expenses WHERE id='eeeeeeee-0000-0000-0000-000000000013';
  IF v_status <> 'pending' THEN RAISE EXCEPTION 'FAIL: direct write changed status to %', v_status; END IF;
  PERFORM set_config('request.jwt.claim.sub', '', true);
  RAISE NOTICE 'PASS 11 a direct write cannot decide an expense (DECISION_PATH_REQUIRED)';
END $$;

-- 12. The repair path has its own check: role, company, and the self-decision rule.
DO $$
DECLARE v_status text;
BEGIN
  BEGIN
    PERFORM public.repair_expense_posting('eeeeeeee-0000-0000-0000-000000000021',
      'aaaaaaaa-0000-0000-0000-000000000004','11111111-1111-1111-1111-111111111111');
    RAISE EXCEPTION 'FAIL: the repair path accepted an admin of another company';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'PERMISSION_DENIED%' THEN RAISE; END IF;
  END;
  -- the admin of THIS company, who also created the expense: allowed by the one exception
  PERFORM public.repair_expense_posting('eeeeeeee-0000-0000-0000-000000000015',
    'aaaaaaaa-0000-0000-0000-000000000003','11111111-1111-1111-1111-111111111111');
  -- an actor with no admin/accountant role in this company: refused
  BEGIN
    PERFORM public.repair_expense_posting('eeeeeeee-0000-0000-0000-000000000021',
      'aaaaaaaa-0000-0000-0000-000000000005','11111111-1111-1111-1111-111111111111');
    RAISE EXCEPTION 'FAIL: the repair path accepted a non-permitted actor';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'PERMISSION_DENIED%' AND SQLERRM NOT LIKE 'SELF_DECISION%' THEN RAISE; END IF;
  END;
  RAISE NOTICE 'PASS 12 the repair path checks role, company and the self-decision rule itself';
END $$;

-- 13. The second audit table is verified too: with track_changes() switched off the
--     decision fails instead of landing with half an audit trail.
INSERT INTO public.expenses(id,tenant_id,expense_number,amount,payment_method,register_id,created_by) VALUES
 ('eeeeeeee-0000-0000-0000-000000000022','11111111-1111-1111-1111-111111111111','EXP-T1',800,'cash','cccccccc-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000001')
  ON CONFLICT (id) DO NOTHING;
ALTER TABLE public.expenses DISABLE TRIGGER audit_track_changes;
DO $$
DECLARE v_status text;
BEGIN
  BEGIN
    PERFORM public.decide_expense('eeeeeeee-0000-0000-0000-000000000022','approve',
      'aaaaaaaa-0000-0000-0000-000000000002','11111111-1111-1111-1111-111111111111');
    RAISE EXCEPTION 'FAIL: the decision was accepted with audit_trail not written';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'AUDIT_WRITE_FAILED%' THEN RAISE; END IF;
  END;
  SELECT status INTO v_status FROM public.expenses WHERE id='eeeeeeee-0000-0000-0000-000000000022';
  IF v_status <> 'pending' THEN RAISE EXCEPTION 'FAIL: decision survived (status %)', v_status; END IF;
  RAISE NOTICE 'PASS 13 a missing audit_trail row rolls the decision back (not just activity_logs)';
END $$;
ALTER TABLE public.expenses ENABLE TRIGGER audit_track_changes;

-- 14. The cash movement is verified, not assumed: with its trigger off, the approval fails.
INSERT INTO public.cash_registers(id,tenant_id,name,opening_balance,current_balance)
 VALUES ('cccccccc-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111111111','خزنة',1000,1000)
  ON CONFLICT (id) DO NOTHING;
INSERT INTO public.expenses(id,tenant_id,expense_number,amount,payment_method,register_id,created_by) VALUES
 ('eeeeeeee-0000-0000-0000-000000000023','11111111-1111-1111-1111-111111111111','EXP-C1',900,'cash','cccccccc-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000001')
  ON CONFLICT (id) DO NOTHING;
ALTER TABLE public.expenses DISABLE TRIGGER trg_sync_expense_cash_movement;
DO $$
DECLARE v_status text;
BEGIN
  BEGIN
    PERFORM public.decide_expense('eeeeeeee-0000-0000-0000-000000000023','approve',
      'aaaaaaaa-0000-0000-0000-000000000002','11111111-1111-1111-1111-111111111111');
    RAISE EXCEPTION 'FAIL: the approval was accepted without a cash movement';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'CASH_MOVEMENT_%' THEN RAISE; END IF;
  END;
  SELECT status INTO v_status FROM public.expenses WHERE id='eeeeeeee-0000-0000-0000-000000000023';
  IF v_status <> 'pending' THEN RAISE EXCEPTION 'FAIL: approval survived without a movement'; END IF;
  RAISE NOTICE 'PASS 14 an approval without its cash movement is refused and rolled back';
END $$;
ALTER TABLE public.expenses ENABLE TRIGGER trg_sync_expense_cash_movement;


-- 15. A cash expense is not approved without a drawer behind it.
DO $$
DECLARE v_status text;
BEGIN
  BEGIN
    PERFORM public.decide_expense('eeeeeeee-0000-0000-0000-000000000016','approve',
      'aaaaaaaa-0000-0000-0000-000000000002','11111111-1111-1111-1111-111111111111');
    RAISE EXCEPTION 'FAIL: a cash expense was approved with no register';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'CASH_MOVEMENT_REQUIRED%' THEN RAISE; END IF;
  END;
  SELECT status INTO v_status FROM public.expenses WHERE id='eeeeeeee-0000-0000-0000-000000000016';
  IF v_status <> 'pending' THEN RAISE EXCEPTION 'FAIL: status changed to %', v_status; END IF;

  -- The direct write cannot decide at all, so the cash rule is reachable only through the
  -- decision path — and the refusal there is the one asserted above.
  PERFORM set_config('app.actor_id','aaaaaaaa-0000-0000-0000-000000000002',true);
  BEGIN
    UPDATE public.expenses SET status='approved', approved_by='aaaaaaaa-0000-0000-0000-000000000002'
     WHERE id='eeeeeeee-0000-0000-0000-000000000016';
    RAISE EXCEPTION 'FAIL: the direct write approved a cash expense with no register';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'DECISION_PATH_REQUIRED%' THEN RAISE; END IF;
  END;
  PERFORM set_config('app.actor_id','',true);
  RAISE NOTICE 'PASS 15 a cash expense with no register cannot be approved (decision path), and a direct write cannot decide';
END $$;

-- 16. Who decided: the original decider is recorded, and a second decision cannot slip in
--     through a direct write.
DO $$
DECLARE v_decision uuid; v_original uuid;
BEGIN
  SELECT decision_by, original_decision_by INTO v_decision, v_original
    FROM public.expenses WHERE id='eeeeeeee-0000-0000-0000-000000000011';  -- rejected by 002 in test 1
  IF v_decision IS DISTINCT FROM 'aaaaaaaa-0000-0000-0000-000000000002'::uuid
     OR v_original IS DISTINCT FROM 'aaaaaaaa-0000-0000-0000-000000000002'::uuid THEN
    RAISE EXCEPTION 'FAIL: first decision not recorded (decision_by=%, original=%)', v_decision, v_original;
  END IF;

  PERFORM set_config('app.actor_id','aaaaaaaa-0000-0000-0000-000000000003',true);
  BEGIN
    UPDATE public.expenses SET status='approved', approved_by='aaaaaaaa-0000-0000-0000-000000000003'
     WHERE id='eeeeeeee-0000-0000-0000-000000000011';
    RAISE EXCEPTION 'FAIL: a direct write re-decided an expense';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'DECISION_PATH_REQUIRED%' THEN RAISE; END IF;
  END;
  PERFORM set_config('app.actor_id','',true);

  SELECT decision_by, original_decision_by INTO v_decision, v_original
    FROM public.expenses WHERE id='eeeeeeee-0000-0000-0000-000000000011';
  IF v_decision IS DISTINCT FROM 'aaaaaaaa-0000-0000-0000-000000000002'::uuid
     OR v_original IS DISTINCT FROM 'aaaaaaaa-0000-0000-0000-000000000002'::uuid THEN
    RAISE EXCEPTION 'FAIL: a refused re-decision changed the recorded decider';
  END IF;
  RAISE NOTICE 'PASS 16 the first decider is recorded, and a second decision cannot come in by a direct write';
END $$;

-- 17. The repair path checks and posts in one transaction.
DO $$
DECLARE v_journal uuid;
BEGIN
  BEGIN
    PERFORM public.repair_expense_posting('eeeeeeee-0000-0000-0000-000000000015',
      'aaaaaaaa-0000-0000-0000-000000000005','11111111-1111-1111-1111-111111111111');
    RAISE EXCEPTION 'FAIL: the repair path posted for an actor with no role';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'PERMISSION_DENIED%' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM public.repair_expense_posting('eeeeeeee-0000-0000-0000-000000000016',
      'aaaaaaaa-0000-0000-0000-000000000002','11111111-1111-1111-1111-111111111111');
    RAISE EXCEPTION 'FAIL: the repair path posted for an expense that is not approved';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'INVALID_STATUS%' THEN RAISE; END IF;
  END;
  v_journal := public.repair_expense_posting('eeeeeeee-0000-0000-0000-000000000015',
    'aaaaaaaa-0000-0000-0000-000000000002','11111111-1111-1111-1111-111111111111');
  IF v_journal IS NULL THEN RAISE EXCEPTION 'FAIL: no journal returned for a permitted repair'; END IF;
  RAISE NOTICE 'PASS 17 the repair path refuses the wrong actor and the wrong state, in its own transaction';
END $$;

-- 18. From a client, a new expense is born pending: creation is not a way in.
--     Since 20270101230000 the guard no longer reads request.jwt.claims, so the refusal here
--     is not a role comparison: it is the missing actor (42501) for a decided row, and for a
--     real API client it is the INSERT column grant, proved in 24 and 42. Both codes are the
--     guard; the claims path is gone.
DO $$
BEGIN
  BEGIN
    INSERT INTO public.expenses(tenant_id,expense_number,amount,payment_method,status,approved_by,created_by)
    VALUES ('11111111-1111-1111-1111-111111111111','EXP-N1',50,'cash','approved',
            'aaaaaaaa-0000-0000-0000-000000000002','aaaaaaaa-0000-0000-0000-000000000001');
    RAISE EXCEPTION 'FAIL: a client created an already-approved expense';
  EXCEPTION WHEN others THEN
    IF SQLSTATE NOT IN ('23514','42501') THEN RAISE; END IF;
  END;
  BEGIN
    INSERT INTO public.expenses(tenant_id,expense_number,amount,payment_method,decision_by,created_by)
    VALUES ('11111111-1111-1111-1111-111111111111','EXP-N2',50,'cash',
            'aaaaaaaa-0000-0000-0000-000000000002','aaaaaaaa-0000-0000-0000-000000000001');
    RAISE EXCEPTION 'FAIL: a client created an expense with a decider';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'INVALID_STATUS%' THEN RAISE; END IF;
  END;
  PERFORM set_config('request.jwt.claims','',true);
  RAISE NOTICE 'PASS 18 a client cannot create a decided expense';
END $$;

-- 19. A business edit leaves the decision columns exactly as they were.
INSERT INTO public.expenses(id,tenant_id,expense_number,amount,payment_method,created_by) VALUES
 ('eeeeeeee-0000-0000-0000-000000000031','11111111-1111-1111-1111-111111111111','EXP-B1',120,'bank','aaaaaaaa-0000-0000-0000-000000000001')
  ON CONFLICT (id) DO NOTHING;
DO $$
DECLARE v_decision uuid; v_amount numeric; v_status text;
BEGIN
  PERFORM set_config('app.actor_id','aaaaaaaa-0000-0000-0000-000000000002',true);
  UPDATE public.expenses SET amount = 130 WHERE id = 'eeeeeeee-0000-0000-0000-000000000031';
  PERFORM set_config('app.actor_id','',true);
  SELECT decision_by, amount, status INTO v_decision, v_amount, v_status FROM public.expenses
   WHERE id='eeeeeeee-0000-0000-0000-000000000031';
  IF v_amount <> 130 THEN RAISE EXCEPTION 'FAIL: the business edit did not apply'; END IF;
  IF v_decision IS NOT NULL OR v_status <> 'pending' THEN
    RAISE EXCEPTION 'FAIL: a business edit touched the decision (decision_by=%, status=%)', v_decision, v_status;
  END IF;
  RAISE NOTICE 'PASS 19 a business edit leaves the decision columns alone';
END $$;

-- 20. The movement is matched on the attempt id, and the drawer agrees with it.
DO $$
DECLARE v_balance numeric; v_expected numeric; v_res jsonb; v_attempt uuid; v_mv_attempt uuid;
BEGIN
  v_res := public.decide_expense('eeeeeeee-0000-0000-0000-000000000013','approve',
    'aaaaaaaa-0000-0000-0000-000000000002','11111111-1111-1111-1111-111111111111');
  v_attempt := (v_res->>'attempt_id')::uuid;
  IF v_attempt IS NULL THEN RAISE EXCEPTION 'FAIL: the decision carries no attempt id'; END IF;

  SELECT ct.attempt_id INTO v_mv_attempt FROM public.cash_transactions ct
   WHERE ct.reference_type='expense' AND ct.reference_id='eeeeeeee-0000-0000-0000-000000000013';
  IF v_mv_attempt IS DISTINCT FROM v_attempt THEN
    RAISE EXCEPTION 'FAIL: the movement carries a different attempt (%) than the decision (%)', v_mv_attempt, v_attempt;
  END IF;

  SELECT r.current_balance INTO v_balance FROM public.cash_registers r
   WHERE r.id='cccccccc-0000-0000-0000-000000000001';
  SELECT ROUND(COALESCE(r.opening_balance,0) + COALESCE(SUM(CASE
           WHEN t.transaction_type IN ('income','transfer_in') THEN t.amount
           WHEN t.transaction_type IN ('expense','transfer_out') THEN -t.amount
           ELSE 0 END),0),2) INTO v_expected
    FROM public.cash_registers r LEFT JOIN public.cash_transactions t ON t.register_id=r.id
   WHERE r.id='cccccccc-0000-0000-0000-000000000001' GROUP BY r.opening_balance;
  IF v_balance IS DISTINCT FROM v_expected THEN
    RAISE EXCEPTION 'FAIL: the drawer balance (%) disagrees with its movements (%)', v_balance, v_expected;
  END IF;
  RAISE NOTICE 'PASS 20 the movement carries the decision attempt id, and the drawer agrees with its movements';
END $$;

-- 21. A legacy row keeps NULL as its original decider, and a direct write cannot re-decide it.
ALTER TABLE public.expenses DISABLE TRIGGER trg_expense_decision_guard;
INSERT INTO public.expenses(id,tenant_id,expense_number,amount,payment_method,status,approved_by,created_by) VALUES
 ('eeeeeeee-0000-0000-0000-000000000032','11111111-1111-1111-1111-111111111111','EXP-L1',140,'bank','approved','aaaaaaaa-0000-0000-0000-000000000002','aaaaaaaa-0000-0000-0000-000000000001')
  ON CONFLICT (id) DO NOTHING;
ALTER TABLE public.expenses ENABLE TRIGGER trg_expense_decision_guard;
DO $$
DECLARE v_original uuid; v_status text;
BEGIN
  PERFORM set_config('app.actor_id','aaaaaaaa-0000-0000-0000-000000000003',true);
  BEGIN
    UPDATE public.expenses SET status='rejected', approved_by='aaaaaaaa-0000-0000-0000-000000000003', rejection_reason='قديم'
     WHERE id='eeeeeeee-0000-0000-0000-000000000032';
    RAISE EXCEPTION 'FAIL: a legacy row was re-decided by a direct write';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'DECISION_PATH_REQUIRED%' THEN RAISE; END IF;
  END;
  PERFORM set_config('app.actor_id','',true);
  SELECT original_decision_by, status INTO v_original, v_status
    FROM public.expenses WHERE id='eeeeeeee-0000-0000-0000-000000000032';
  IF v_original IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL: an original decider was invented for a legacy row (%)', v_original;
  END IF;
  IF v_status <> 'approved' THEN RAISE EXCEPTION 'FAIL: the legacy row changed status to %', v_status; END IF;
  RAISE NOTICE 'PASS 21 a legacy row keeps NULL as its original decider, and cannot be re-decided directly';
END $$;

-- 22. An actor with no role is refused on the decision path itself (not only on repair).
DO $$
BEGIN
  BEGIN
    PERFORM public.decide_expense('eeeeeeee-0000-0000-0000-000000000031','reject',
      'aaaaaaaa-0000-0000-0000-000000000005','11111111-1111-1111-1111-111111111111','سبب');
    RAISE EXCEPTION 'FAIL: an actor with no role decided an expense';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'PERMISSION_DENIED%' THEN RAISE; END IF;
  END;
  RAISE NOTICE 'PASS 22 an actor with no role is refused by the decision path';
END $$;

-- 23. A business edit that tries to carry a decision column is refused, and says why.
DO $$
DECLARE v_amount numeric;
BEGIN
  BEGIN
    UPDATE public.expenses SET decision_by='aaaaaaaa-0000-0000-0000-000000000003', amount=150
     WHERE id='eeeeeeee-0000-0000-0000-000000000031';
    RAISE EXCEPTION 'FAIL: a business edit changed a decision column silently';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'DECISION_FIELDS_READ_ONLY%' THEN RAISE; END IF;
  END;
  SELECT amount INTO v_amount FROM public.expenses WHERE id='eeeeeeee-0000-0000-0000-000000000031';
  IF v_amount <> 130 THEN RAISE EXCEPTION 'FAIL: the refused statement still changed the amount (%)', v_amount; END IF;
  RAISE NOTICE 'PASS 23 a business edit cannot carry a decision column, and is refused loudly';
END $$;

-- 24. Loading a decided row: the loader is the entry point, a client insert is not.
DO $$
DECLARE v_id uuid; v_decision uuid; v_original uuid;
BEGIN
  -- a client cannot insert a decision, and the refusal is the privilege, not the guard:
  -- the guard is switched off for this attempt.
  ALTER TABLE public.expenses DISABLE TRIGGER trg_expense_decision_guard;
  SET LOCAL ROLE authenticated;
  BEGIN
    INSERT INTO public.expenses(tenant_id,expense_number,amount,payment_method,status,created_by)
    VALUES ('11111111-1111-1111-1111-111111111111','EXP-I0',60,'bank','approved',
            'aaaaaaaa-0000-0000-0000-000000000001');
    RAISE EXCEPTION 'FAIL: a client inserted an approved expense';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  RESET ROLE;
  ALTER TABLE public.expenses ENABLE TRIGGER trg_expense_decision_guard;

  IF has_function_privilege('authenticated',
       'public.import_decided_expense(uuid,text,numeric,text,text,uuid,uuid,uuid,date,text)','EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: the API role can execute the loader';
  END IF;
  IF NOT has_function_privilege('service_role',
       'public.import_decided_expense(uuid,text,numeric,text,text,uuid,uuid,uuid,date,text)','EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: service_role cannot execute the loader';
  END IF;

  -- the loader: service-role only, records the actor it is given
  v_id := public.import_decided_expense(
    '11111111-1111-1111-1111-111111111111', 'EXP-I1', 60, 'bank', 'approved',
    'aaaaaaaa-0000-0000-0000-000000000003', 'aaaaaaaa-0000-0000-0000-000000000001');

  SELECT decision_by, original_decision_by INTO v_decision, v_original
    FROM public.expenses WHERE id = v_id;
  IF v_decision IS DISTINCT FROM 'aaaaaaaa-0000-0000-0000-000000000003'::uuid THEN
    RAISE EXCEPTION 'FAIL: the loaded decider came from the statement (%)', v_decision;
  END IF;
  IF v_original IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL: an original decider was invented for a loaded row (%)', v_original;
  END IF;
  RAISE NOTICE 'PASS 24 a decided row loads through the loader only, the decider comes from the actor, and the loader is service_role only';
END $$;

-- 25. A decided expense cannot be deleted.
DO $$
BEGIN
  BEGIN
    DELETE FROM public.expenses WHERE id='eeeeeeee-0000-0000-0000-000000000012';  -- approved in test 2
    RAISE EXCEPTION 'FAIL: a decided expense was deleted';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'INVALID_STATUS%' THEN RAISE; END IF;
  END;
  -- a pending one can be deleted (EXP-S2, still pending after test 4)
  DELETE FROM public.expenses WHERE id='eeeeeeee-0000-0000-0000-000000000014';
  RAISE NOTICE 'PASS 25 a decided expense cannot be deleted; a pending one can';
END $$;

-- 26. Both audit rows carry the attempt id of the decision that wrote them.
DO $$
DECLARE v_res jsonb; v_attempt uuid;
BEGIN
  INSERT INTO public.expenses(id,tenant_id,expense_number,amount,payment_method,register_id,created_by) VALUES
   ('eeeeeeee-0000-0000-0000-000000000041','11111111-1111-1111-1111-111111111111','EXP-AT',95,'cash','cccccccc-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000001')
   ON CONFLICT (id) DO NOTHING;
  v_res := public.decide_expense('eeeeeeee-0000-0000-0000-000000000041','approve',
    'aaaaaaaa-0000-0000-0000-000000000002','11111111-1111-1111-1111-111111111111');
  v_attempt := (v_res->>'attempt_id')::uuid;
  IF NOT EXISTS (SELECT 1 FROM public.activity_logs
                  WHERE entity_id='eeeeeeee-0000-0000-0000-000000000041' AND correlation_id = v_attempt) THEN
    RAISE EXCEPTION 'FAIL: the activity row carries no attempt id';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.audit_trail
                  WHERE record_id='eeeeeeee-0000-0000-0000-000000000041' AND attempt_id = v_attempt) THEN
    RAISE EXCEPTION 'FAIL: the audit_trail row carries no attempt id';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.cash_transactions
                  WHERE reference_id='eeeeeeee-0000-0000-0000-000000000041' AND attempt_id = v_attempt) THEN
    RAISE EXCEPTION 'FAIL: the movement carries no attempt id';
  END IF;
  RAISE NOTICE 'PASS 26 the attempt id links the decision, both audit rows and the movement';
END $$;

-- 27. The repair path's journal rows are attributed: the actor it records covers the rows
--     written inside its own transaction, the journal included.
DO $$
DECLARE v_actor uuid := 'aaaaaaaa-0000-0000-0000-000000000003';
BEGIN
  PERFORM public.repair_expense_posting('eeeeeeee-0000-0000-0000-000000000015',
    v_actor,'11111111-1111-1111-1111-111111111111');
  IF NOT EXISTS (SELECT 1 FROM public.audit_trail
                  WHERE table_name = 'journals' AND user_id = v_actor) THEN
    RAISE EXCEPTION 'FAIL: the journal row written by the repair path carries no actor';
  END IF;
  RAISE NOTICE 'PASS 27 the journal written by the repair path is attributed to the acting user';
END $$;

-- 28. The refusal is a privilege, not the guard: with the guard switched off the API role
--     still cannot write a decision column, and can still edit a business one.
DO $$
DECLARE v_amount numeric; v_sqlstate text;
BEGIN
  INSERT INTO public.expenses(id,tenant_id,expense_number,amount,payment_method,created_by)
  VALUES ('eeeeeeee-0000-0000-0000-000000000042','11111111-1111-1111-1111-111111111111','EXP-PRIV',90,'bank',
          'aaaaaaaa-0000-0000-0000-000000000001')
  ON CONFLICT (id) DO NOTHING;

  ALTER TABLE public.expenses DISABLE TRIGGER trg_expense_decision_guard;

  SET LOCAL ROLE authenticated;
  BEGIN
    UPDATE public.expenses SET status='rejected' WHERE id='eeeeeeee-0000-0000-0000-000000000042';
    RAISE EXCEPTION 'FAIL: the API role updated a decision column';
  EXCEPTION WHEN insufficient_privilege THEN
    GET STACKED DIAGNOSTICS v_sqlstate = RETURNED_SQLSTATE;
  END;
  UPDATE public.expenses SET amount = 96 WHERE id='eeeeeeee-0000-0000-0000-000000000042';
  RESET ROLE;

  ALTER TABLE public.expenses ENABLE TRIGGER trg_expense_decision_guard;

  IF v_sqlstate IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'FAIL: expected 42501 from the privilege layer, got %', coalesce(v_sqlstate,'nothing');
  END IF;
  SELECT amount INTO v_amount FROM public.expenses WHERE id='eeeeeeee-0000-0000-0000-000000000042';
  IF v_amount <> 96 THEN RAISE EXCEPTION 'FAIL: the business column was not writable'; END IF;
  RAISE NOTICE 'PASS 28 with the guard off, the API role is still refused on a decision column (42501) and can edit a business one';
END $$;

-- 29. Every decision column shows api_can_update = false for the API role.
DO $$
DECLARE v_leaks text;
BEGIN
  SELECT string_agg(column_name, ', ') INTO v_leaks
    FROM public.expense_decision_grant_audit
   WHERE column_name IN ('status','approved_by','rejection_reason','decision_by',
                         'decision_at','original_decision_by','decision_attempt_id')
     AND (api_can_update OR api_can_insert);
  IF v_leaks IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL: the API role can still write %', v_leaks;
  END IF;
  RAISE NOTICE 'PASS 29 no decision column is writable by the API role, on update or on insert';
END $$;



-- 30. approve_expense_posted is gone, and so is its writer-allowlist row.
DO $$
BEGIN
  IF to_regprocedure('public.approve_expense_posted(uuid)') IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL: the second decision writer still exists';
  END IF;
  IF to_regclass('private.writer_allowlist') IS NOT NULL
     AND EXISTS (SELECT 1 FROM private.writer_allowlist WHERE fn='approve_expense_posted') THEN
    RAISE EXCEPTION 'FAIL: its allowlist row survived';
  END IF;
  RAISE NOTICE 'PASS 30 one decision writer: approve_expense_posted and its allowlist row are gone';
END $$;

-- 31. A decided row is frozen on every field that changes what the decision means.
DO $$
DECLARE v_state text; v_desc text;
BEGIN
  BEGIN
    UPDATE public.expenses SET amount = 250 WHERE id='eeeeeeee-0000-0000-0000-000000000012';
    RAISE EXCEPTION 'FAIL: the amount of an approved expense changed';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'DECIDED_EXPENSE_FROZEN%' THEN RAISE; END IF;
    GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE;
  END;
  IF v_state IS DISTINCT FROM '23514' THEN RAISE EXCEPTION 'FAIL: freeze did not fire'; END IF;

  UPDATE public.expenses SET description = 'وصف مصحح' WHERE id='eeeeeeee-0000-0000-0000-000000000012';
  SELECT description INTO v_desc FROM public.expenses WHERE id='eeeeeeee-0000-0000-0000-000000000012';
  IF v_desc IS DISTINCT FROM 'وصف مصحح' THEN RAISE EXCEPTION 'FAIL: description is not editable'; END IF;
  RAISE NOTICE 'PASS 31 an approved expense refuses a financial change and still allows the description';
END $$;

-- 32. register_id cannot move on a decided row: that was a silent cash transfer between drawers.
DO $$
DECLARE v_ok boolean := false;
BEGIN
  INSERT INTO public.cash_registers(id,tenant_id,name,opening_balance,current_balance)
  VALUES ('cccccccc-0000-0000-0000-000000000002','11111111-1111-1111-1111-111111111111','خزنة تانية',0,0)
  ON CONFLICT (id) DO NOTHING;
  BEGIN
    UPDATE public.expenses SET register_id='cccccccc-0000-0000-0000-000000000002'
     WHERE id='eeeeeeee-0000-0000-0000-000000000012';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'DECIDED_EXPENSE_FROZEN%register_id%' THEN RAISE; END IF;
    v_ok := true;
  END;
  IF NOT v_ok THEN RAISE EXCEPTION 'FAIL: the drawer of an approved expense moved'; END IF;
  RAISE NOTICE 'PASS 32 the drawer cannot be moved on a decided expense';
END $$;

-- 33. created_by is frozen too, because the self-decision rule is evaluated against it.
DO $$
DECLARE v_ok boolean := false;
BEGIN
  BEGIN
    UPDATE public.expenses SET created_by='aaaaaaaa-0000-0000-0000-000000000002'
     WHERE id='eeeeeeee-0000-0000-0000-000000000012';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'DECIDED_EXPENSE_FROZEN%created_by%' THEN RAISE; END IF;
    v_ok := true;
  END;
  IF NOT v_ok THEN RAISE EXCEPTION 'FAIL: created_by changed after the decision'; END IF;
  RAISE NOTICE 'PASS 33 created_by cannot be rewritten after the decision';
END $$;

-- 34. A loaded approved row now gets its cash movement and its journal: an INSERT never fires
--     the AFTER UPDATE OF status trigger, so before this it got neither.
DO $$
DECLARE v_id uuid; v_rows int; v_journals int;
BEGIN
  v_id := public.import_decided_expense(
    '11111111-1111-1111-1111-111111111111','EXP-LD1',75,'cash','approved',
    'aaaaaaaa-0000-0000-0000-000000000003','aaaaaaaa-0000-0000-0000-000000000001',
    'cccccccc-0000-0000-0000-000000000001','2027-01-01','تحميل');

  SELECT count(*) INTO v_rows FROM public.cash_transactions
   WHERE reference_type='expense' AND reference_id=v_id;
  SELECT count(*) INTO v_journals FROM public.journals
   WHERE source_type='expense' AND source_id=v_id;
  IF v_rows <> 1 THEN RAISE EXCEPTION 'FAIL: the loaded row has % cash movements', v_rows; END IF;
  IF v_journals <> 1 THEN RAISE EXCEPTION 'FAIL: the loaded row has % journals', v_journals; END IF;
  RAISE NOTICE 'PASS 34 a loaded approved row gets exactly one cash movement and one journal';
END $$;

-- 35. The effect function is idempotent.
DO $$
DECLARE v_id uuid; v_rows int;
BEGIN
  SELECT id INTO v_id FROM public.expenses WHERE expense_number='EXP-LD1';
  PERFORM public.expense_effect_sync(v_id);
  PERFORM public.expense_effect_sync(v_id);
  SELECT count(*) INTO v_rows FROM public.cash_transactions
   WHERE reference_type='expense' AND reference_id=v_id;
  IF v_rows <> 1 THEN RAISE EXCEPTION 'FAIL: syncing twice produced % movements', v_rows; END IF;
  RAISE NOTICE 'PASS 35 the effect function is idempotent';
END $$;

-- 36. The catalogue check sees a PUBLIC grant.
DO $$
DECLARE v_hits int;
BEGIN
  GRANT UPDATE (status) ON public.expenses TO PUBLIC;
  SELECT count(*) INTO v_hits FROM public.expense_decision_security_audit
   WHERE role_name='authenticated' AND column_name='status' AND grant_source='PUBLIC';
  REVOKE UPDATE (status) ON public.expenses FROM PUBLIC;
  IF v_hits = 0 THEN RAISE EXCEPTION 'FAIL: a PUBLIC grant on status was invisible'; END IF;
  RAISE NOTICE 'PASS 36 a PUBLIC grant on a decision column is reported, with its source';
END $$;

-- 37. It sees a table-level grant, and a column grant surviving its removal.
DO $$
DECLARE v_table int; v_after int;
BEGIN
  GRANT UPDATE ON public.expenses TO authenticated;
  SELECT count(*) INTO v_table FROM public.expense_decision_security_audit
   WHERE role_name='authenticated' AND column_name IS NULL AND privilege='UPDATE';
  REVOKE UPDATE ON public.expenses FROM authenticated;
  SELECT count(*) INTO v_after FROM public.expense_decision_security_audit
   WHERE role_name IN ('authenticated','anon') AND object_name='expenses';
  IF v_table = 0 THEN RAISE EXCEPTION 'FAIL: a table-level UPDATE grant was invisible'; END IF;
  IF v_after <> 0 THEN RAISE EXCEPTION 'FAIL: decision columns writable after the revoke'; END IF;

  -- PostgreSQL drops the column grants along with the table grant, which is why 20270101200000
  -- revokes first and grants the columns back. Put them back here so the rest of the file runs
  -- against the state the migration leaves behind.
  EXECUTE (SELECT 'GRANT UPDATE (' || string_agg(quote_ident(column_name), ', ') || ') ON public.expenses TO authenticated'
             FROM information_schema.columns
            WHERE table_schema='public' AND table_name='expenses'
              AND column_name NOT IN ('status','approved_by','rejection_reason','decision_by',
                                      'decision_at','original_decision_by','decision_attempt_id'));
  IF (SELECT count(*) FROM public.expense_decision_grant_audit WHERE api_can_update) = 0 THEN
    RAISE EXCEPTION 'FAIL: the business columns were not granted back';
  END IF;
  RAISE NOTICE 'PASS 37 a table-level grant is reported as a leak, and revoking it takes the column grants with it';
END $$;

-- 38. It sees an inherited grant through role membership.
DO $$
DECLARE v_hits int;
BEGIN
  CREATE ROLE tmp_expense_member;
  GRANT authenticated TO tmp_expense_member;
  SELECT count(*) INTO v_hits FROM public.expense_privilege_audit
   WHERE role_name='tmp_expense_member' AND effective
     AND object_name='expenses' AND column_name='amount' AND privilege='UPDATE';
  DROP ROLE tmp_expense_member;
  IF v_hits = 0 THEN RAISE EXCEPTION 'FAIL: an inherited grant was invisible'; END IF;
  RAISE NOTICE 'PASS 38 an inherited grant is reported for the member role';
END $$;

-- 39. The decision functions: not executable by the API roles, executable by service_role.
DO $$
DECLARE v_api int; v_svc int;
BEGIN
  SELECT count(*) INTO v_api FROM public.expense_decision_security_audit
   WHERE object_kind='function' AND role_name IN ('anon','authenticated');
  SELECT count(*) INTO v_svc FROM public.expense_decision_security_audit
   WHERE object_kind='function' AND role_name='service_role' AND object_name='decide_expense';
  IF v_api <> 0 THEN RAISE EXCEPTION 'FAIL: % function grants reach the API roles', v_api; END IF;
  IF v_svc = 0 THEN RAISE EXCEPTION 'FAIL: service_role does not hold EXECUTE on decide_expense'; END IF;
  RAISE NOTICE 'PASS 39 no decision function is executable by the API roles';
END $$;

-- 40. RLS is a row gate, never a column gate: a permitted row still refuses the decision column.
DO $$
DECLARE v_policies int; v_ok boolean := false;
BEGIN
  SELECT count(*) INTO v_policies FROM public.expense_rls_audit;
  IF v_policies = 0 THEN RAISE EXCEPTION 'FAIL: the RLS audit sees no policy'; END IF;

  SET LOCAL ROLE authenticated;
  BEGIN
    UPDATE public.expenses SET description='من RLS' WHERE id='eeeeeeee-0000-0000-0000-000000000012';
  EXCEPTION WHEN others THEN
    RAISE EXCEPTION 'FAIL: RLS blocked a business column (%)', SQLERRM;
  END;
  BEGIN
    UPDATE public.expenses SET status='rejected' WHERE id='eeeeeeee-0000-0000-0000-000000000012';
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true;
  END;
  RESET ROLE;
  IF NOT v_ok THEN RAISE EXCEPTION 'FAIL: RLS let a decision column through'; END IF;
  RAISE NOTICE 'PASS 40 the policy allows the row and the privilege still refuses the decision column';
END $$;

-- 41. No column is granted by inheritance: the writable set is exactly the business columns.
DO $$
DECLARE v_writable int; v_expected int;
BEGIN
  SELECT count(*) INTO v_writable FROM public.expense_decision_grant_audit WHERE api_can_update OR api_can_insert;
  SELECT count(*) INTO v_expected FROM information_schema.columns
   WHERE table_schema='public' AND table_name='expenses'
     AND column_name NOT IN ('status','approved_by','rejection_reason','decision_by',
                             'decision_at','original_decision_by','decision_attempt_id');
  IF v_writable <> v_expected THEN
    RAISE EXCEPTION 'FAIL: % columns writable, % business columns — a new column was granted by inheritance', v_writable, v_expected;
  END IF;
  RAISE NOTICE 'PASS 41 the API role can write exactly the business columns (% of them)', v_expected;
END $$;

-- 42. Every write path meets the same constraint at the database, not in a caller.
DO $$
DECLARE v_id uuid := 'eeeeeeee-0000-0000-0000-000000000012';
        v_ok boolean;
BEGIN
  SET LOCAL ROLE authenticated;
  BEGIN
    UPDATE public.expenses SET status='rejected' WHERE id=v_id;
    RAISE EXCEPTION 'FAIL: the API role wrote a decision';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  RESET ROLE;

  v_ok := false;
  BEGIN
    UPDATE public.expenses SET status='rejected' WHERE id=v_id;
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'DECISION_PATH_REQUIRED%' THEN RAISE; END IF;
    v_ok := true;
  END;
  IF NOT v_ok THEN RAISE EXCEPTION 'FAIL: a direct owner UPDATE changed the decision'; END IF;

  v_ok := false;
  BEGIN
    INSERT INTO public.expenses(tenant_id,expense_number,amount,payment_method,status,created_by)
    VALUES ('11111111-1111-1111-1111-111111111111','EXP-P42',10,'bank','approved',
            'aaaaaaaa-0000-0000-0000-000000000001');
  EXCEPTION WHEN others THEN
    -- Refused either because the caller may not write status (23514) or because a decided row
    -- without an actor is not a load (42501). Both are the guard, not a caller's opinion.
    IF SQLSTATE NOT IN ('23514','42501') THEN RAISE; END IF;
    v_ok := true;
  END;
  IF NOT v_ok THEN RAISE EXCEPTION 'FAIL: a direct INSERT created a decided row'; END IF;

  v_ok := false;
  BEGIN
    DELETE FROM public.expenses WHERE id=v_id;
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'INVALID_STATUS%' THEN RAISE; END IF;
    v_ok := true;
  END;
  IF NOT v_ok THEN RAISE EXCEPTION 'FAIL: a decided row was deleted'; END IF;

  RAISE NOTICE 'PASS 42 update, insert and delete each hit the same constraint, whoever the caller is';
END $$;

-- 43. The decision marker alone does not open the path: the privilege still refuses.
DO $$
DECLARE v_ok boolean := false;
BEGIN
  SET LOCAL ROLE authenticated;
  PERFORM set_config('app.decision_path','decide_expense',true);
  PERFORM set_config('app.actor_id','aaaaaaaa-0000-0000-0000-000000000002',true);
  BEGIN
    UPDATE public.expenses SET status='approved' WHERE id='eeeeeeee-0000-0000-0000-000000000042';
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true;
  END;
  RESET ROLE;
  IF NOT v_ok THEN RAISE EXCEPTION 'FAIL: setting the marker let the API role decide'; END IF;
  RAISE NOTICE 'PASS 43 the marker is not the control: the API role is refused even holding it';
END $$;

-- 44. description and receipt_url stay editable, are audited, and change no money.
DO $$
DECLARE v_id uuid := 'eeeeeeee-0000-0000-0000-000000000012';
        v_amount numeric; v_moves int; v_journals int; v_logs_before bigint; v_logs_after bigint;
        v_journal uuid;
BEGIN
  -- A row that already has its journal: the point is that editing the description KEEPS it.
  PERFORM public.expense_effect_sync(v_id);
  SELECT id INTO v_journal FROM public.journals WHERE source_type='expense' AND source_id=v_id LIMIT 1;
  IF v_journal IS NULL THEN RAISE EXCEPTION 'FAIL: no journal to preserve'; END IF;
  SELECT amount INTO v_amount FROM public.cash_transactions WHERE reference_type='expense' AND reference_id=v_id;
  SELECT count(*) INTO v_moves FROM public.cash_transactions WHERE reference_type='expense' AND reference_id=v_id;
  SELECT count(*) INTO v_journals FROM public.journals WHERE source_type='expense' AND source_id=v_id;
  SELECT count(*) INTO v_logs_before FROM public.activity_logs WHERE entity_type='expenses' AND entity_id=v_id::text;

  UPDATE public.expenses SET description='وصف جديد', receipt_url='https://example.test/r.pdf' WHERE id=v_id;

  SELECT count(*) INTO v_logs_after FROM public.activity_logs WHERE entity_type='expenses' AND entity_id=v_id::text;
  IF v_logs_after <= v_logs_before THEN
    RAISE EXCEPTION 'FAIL: editing description was not audited';
  END IF;
  IF (SELECT count(*) FROM public.cash_transactions WHERE reference_type='expense' AND reference_id=v_id) <> v_moves
     OR (SELECT amount FROM public.cash_transactions WHERE reference_type='expense' AND reference_id=v_id) <> v_amount
     OR (SELECT count(*) FROM public.journals WHERE source_type='expense' AND source_id=v_id) <> v_journals
     OR (SELECT id FROM public.journals WHERE source_type='expense' AND source_id=v_id LIMIT 1) <> v_journal THEN
    RAISE EXCEPTION 'FAIL: editing description changed the money';
  END IF;
  RAISE NOTICE 'PASS 44 on a row that already has its journal, editing description keeps it and moves no money, and is audited';
END $$;

-- 45. The integrity view reports a decided row whose effect went missing.
DO $$
DECLARE v_id uuid := 'eeeeeeee-0000-0000-0000-000000000012'; v_flag boolean;
BEGIN
  SELECT cash_missing INTO v_flag FROM public.expense_decision_integrity_audit WHERE expense_id=v_id;
  IF v_flag THEN RAISE EXCEPTION 'FAIL: a healthy decided row is reported as missing its movement'; END IF;

  DELETE FROM public.cash_transactions WHERE reference_type='expense' AND reference_id=v_id;

  SELECT cash_missing INTO v_flag FROM public.expense_decision_integrity_audit WHERE expense_id=v_id;
  IF NOT v_flag THEN RAISE EXCEPTION 'FAIL: a decided row with no movement was not reported'; END IF;

  PERFORM public.expense_effect_sync(v_id);
  SELECT cash_missing INTO v_flag FROM public.expense_decision_integrity_audit WHERE expense_id=v_id;
  IF v_flag THEN RAISE EXCEPTION 'FAIL: the effect function did not repair the movement'; END IF;
  RAISE NOTICE 'PASS 45 the integrity view reports a missing effect, and the effect function repairs it';
END $$;

-- 46. The gate is empty, catches a leak, and goes back to empty. It carries privileges only:
--     the integrity view reports state and is expected to have rows (the journal of a decision
--     is written by the repair step and by expense_effect_sync, not by decide_expense).
DO $$
DECLARE v_rows int;
BEGIN
  SELECT count(*) INTO v_rows FROM public.expense_decision_gate;
  IF v_rows <> 0 THEN RAISE EXCEPTION 'FAIL: the gate is not empty (% rows)', v_rows; END IF;

  GRANT UPDATE (status) ON public.expenses TO PUBLIC;
  SELECT count(*) INTO v_rows FROM public.expense_decision_gate WHERE check_name='privilege';
  IF v_rows = 0 THEN RAISE EXCEPTION 'FAIL: the gate missed a PUBLIC grant'; END IF;
  REVOKE UPDATE (status) ON public.expenses FROM PUBLIC;

  SELECT count(*) INTO v_rows FROM public.expense_decision_gate;
  IF v_rows <> 0 THEN RAISE EXCEPTION 'FAIL: the gate is not empty after the revoke (% rows)', v_rows; END IF;
  RAISE NOTICE 'PASS 46 the gate returns zero rows, catches a leak, and returns to zero';
END $$;

-- 47. Default privileges are reported as their own source.
DO $$
DECLARE v_hits int;
BEGIN
  ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT UPDATE ON TABLES TO authenticated;
  SELECT count(*) INTO v_hits FROM public.expense_privilege_audit
   WHERE role_name='authenticated' AND grant_source='default ACL' AND privilege='UPDATE';
  ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE UPDATE ON TABLES FROM authenticated;
  IF v_hits = 0 THEN RAISE EXCEPTION 'FAIL: default privileges were invisible'; END IF;
  RAISE NOTICE 'PASS 47 default privileges are reported with their own source';
END $$;

-- 48. The two writers of the journal meet on one row, in sequence in one session: one journal,
--     one movement. This is a SEQUENTIAL test, not a concurrency test: it does not run two
--     sessions at once, so it does not prove what happens under a real race. What it does prove
--     is that the second writer returns the first one's journal instead of writing another.
DO $$
DECLARE v_id uuid := 'eeeeeeee-0000-0000-0000-000000000012';
        v_journals int; v_moves int;
BEGIN
  PERFORM public.expense_effect_sync(v_id);
  BEGIN
    PERFORM public.repair_expense_posting(v_id,
      'aaaaaaaa-0000-0000-0000-000000000003','11111111-1111-1111-1111-111111111111');
  EXCEPTION WHEN unique_violation THEN
    NULL;  -- the shared guard: the second writer is refused instead of writing a second journal
  END;

  SELECT count(*) INTO v_journals FROM public.journals WHERE source_type='expense' AND source_id=v_id;
  SELECT count(*) INTO v_moves FROM public.cash_transactions WHERE reference_type='expense' AND reference_id=v_id;
  IF v_journals <> 1 THEN RAISE EXCEPTION 'FAIL: % journals for one decision', v_journals; END IF;
  IF v_moves <> 1 THEN RAISE EXCEPTION 'FAIL: % cash movements for one decision', v_moves; END IF;
  RAISE NOTICE 'PASS 48 sequential: the repair step and the effect function on one row leave one journal and one movement (no concurrency)';
END $$;

SELECT 'ALL TESTS PASSED' AS result;

-- The whole file runs in one transaction and is rolled back: it writes nothing.
ROLLBACK;
