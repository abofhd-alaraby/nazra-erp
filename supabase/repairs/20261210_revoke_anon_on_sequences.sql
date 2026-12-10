-- Revoke anon on public sequences — repair file, applied by hand.
--
-- WHY: item 9 in this directory (fix_sequence_grants.sql) grants USAGE and SELECT on every
-- sequence in public to anon, and sets the same grant in the default privileges for new
-- sequences. That grant was deliberate, not drift. It was withdrawn on 2026-12-10 as a
-- POLICY CHANGE: the decision and the reason are in the header of
-- supabase/migrations/20261210400000_revoke_anon_on_public_sequences.sql.
--
-- This file exists so a rebuild that replays the repairs in README order ends with anon
-- holding nothing: the migration revokes it, item 9 hands it back, this file takes it away.
-- fix_sequence_grants.sql is left byte for byte as it was, because it records what was
-- actually applied to the live database.
--
-- Idempotent: REVOKE on a privilege that is not held is a no-op, and the default-privilege
-- statement is a no-op the second time. Safe to run more than once.
--
-- It refuses instead of skipping: if any of the eight numbering sequences is missing the
-- transaction aborts (SEQUENCE_MISSING), and if any public sequence still carries anon at
-- the end the verification block aborts (ANON_STILL_PRESENT).

BEGIN;

-- ----------------------------------------------------------------------------
--  (1) existence check first: the eight numbering sequences must all be there
-- ----------------------------------------------------------------------------
DO $exists$
DECLARE
  v_missing text;
BEGIN
  SELECT string_agg(w, ', ' ORDER BY w) INTO v_missing
    FROM unnest(ARRAY['cash_txn_seq','credit_note_seq','delivery_note_seq','expense_seq',
                      'goods_receipt_seq','journal_seq','payment_seq','purchase_invoice_seq']) w
   WHERE to_regclass('public.' || w) IS NULL;
  IF v_missing IS NOT NULL THEN
    RAISE EXCEPTION 'SEQUENCE_MISSING: تسلسلات ناقصة في public: % — مفيش سحب ومفيش commit', v_missing;
  END IF;
  RAISE NOTICE 'فحص وجود: التمانية كلهم موجودين (8/8)';
END
$exists$;

-- ----------------------------------------------------------------------------
--  (2) the eight by name, then any other public sequence that still has anon
-- ----------------------------------------------------------------------------
DO $revoke$
DECLARE
  v_extra text;
BEGIN
  EXECUTE 'revoke all on sequence public.cash_txn_seq from anon';
  EXECUTE 'revoke all on sequence public.credit_note_seq from anon';
  EXECUTE 'revoke all on sequence public.delivery_note_seq from anon';
  EXECUTE 'revoke all on sequence public.expense_seq from anon';
  EXECUTE 'revoke all on sequence public.goods_receipt_seq from anon';
  EXECUTE 'revoke all on sequence public.journal_seq from anon';
  EXECUTE 'revoke all on sequence public.payment_seq from anon';
  EXECUTE 'revoke all on sequence public.purchase_invoice_seq from anon';

  -- any other sequence in public that still carries anon: same treatment, reported by name
  SELECT string_agg(c.relname, ', ' ORDER BY c.relname) INTO v_extra
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public'
     AND c.relkind = 'S'
     AND c.relname NOT IN ('cash_txn_seq','credit_note_seq','delivery_note_seq','expense_seq',
                           'goods_receipt_seq','journal_seq','payment_seq','purchase_invoice_seq')
     AND EXISTS (SELECT 1 FROM aclexplode(c.relacl) g WHERE g.grantee = 'anon'::regrole);
  IF v_extra IS NOT NULL THEN
    RAISE NOTICE 'تسلسلات إضافية عليها anon واتسحب منها: %', v_extra;
    EXECUTE format('revoke all on sequence %s from anon',
                   (SELECT string_agg(format('public.%I', c.relname), ', ')
                      FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
                     WHERE n.nspname = 'public' AND c.relkind = 'S'
                       AND c.relname NOT IN ('cash_txn_seq','credit_note_seq','delivery_note_seq','expense_seq',
                                             'goods_receipt_seq','journal_seq','payment_seq','purchase_invoice_seq')
                       AND EXISTS (SELECT 1 FROM aclexplode(c.relacl) g WHERE g.grantee = 'anon'::regrole)));
  ELSE
    RAISE NOTICE 'فحص إضافي: مفيش أي تسلسل تاني في public عليه anon';
  END IF;
END
$revoke$;

-- ----------------------------------------------------------------------------
--  (3) default privileges: new sequences in public must not start with anon
-- ----------------------------------------------------------------------------
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon;

-- ----------------------------------------------------------------------------
--  (4) verification: refuses to commit if the result is not what it claims
-- ----------------------------------------------------------------------------
CREATE TEMP TABLE seq_repair_acceptance ON COMMIT DROP AS
SELECT 'R1 — مفيش أي تسلسل في public عليه anon (كل التسلسلات، مش التمانية بس)' AS condition,
       CASE WHEN count(*) FILTER (
              WHERE EXISTS (SELECT 1 FROM aclexplode(c.relacl) g WHERE g.grantee = 'anon'::regrole)) = 0
            THEN 'PASS' ELSE 'FAIL' END AS result
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'public' AND c.relkind = 'S'
UNION ALL
SELECT 'R2 — مفيش صف grantee=0 (PUBLIC) على أي تسلسل في public',
       CASE WHEN count(*) FILTER (
              WHERE EXISTS (SELECT 1 FROM aclexplode(c.relacl) g WHERE g.grantee = 0)) = 0
            THEN 'PASS' ELSE 'FAIL' END
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'public' AND c.relkind = 'S'
UNION ALL
SELECT 'R3 — anon مش في صف الـdefaults (postgres · public · S)',
       CASE WHEN EXISTS (
              SELECT 1 FROM pg_default_acl d, aclexplode(d.defaclacl) g
               WHERE d.defaclrole = 'postgres'::regrole
                 AND d.defaclnamespace = 'public'::regnamespace
                 AND d.defaclobjtype = 'S'
                 AND g.grantee = 'anon'::regrole)
            THEN 'FAIL' ELSE 'PASS' END
UNION ALL
SELECT 'R4 — authenticated لسه عنده USAGE على التمانية',
       CASE WHEN count(*) FILTER (
              WHERE has_sequence_privilege('authenticated', to_regclass('public.'||v.name), 'USAGE')) = 8
            THEN 'PASS' ELSE 'FAIL' END
  FROM (VALUES ('cash_txn_seq'),('credit_note_seq'),('delivery_note_seq'),('expense_seq'),
               ('goods_receipt_seq'),('journal_seq'),('payment_seq'),('purchase_invoice_seq')) v(name)
UNION ALL
SELECT 'R5 — service_role لسه عنده USAGE على التمانية',
       CASE WHEN count(*) FILTER (
              WHERE has_sequence_privilege('service_role', to_regclass('public.'||v.name), 'USAGE')) = 8
            THEN 'PASS' ELSE 'FAIL' END
  FROM (VALUES ('cash_txn_seq'),('credit_note_seq'),('delivery_note_seq'),('expense_seq'),
               ('goods_receipt_seq'),('journal_seq'),('payment_seq'),('purchase_invoice_seq')) v(name)
UNION ALL
SELECT 'R6 — authenticated لسه مش عنده USAGE على migration_log_id_seq',
       CASE WHEN has_sequence_privilege('authenticated', to_regclass('public.migration_log_id_seq'), 'USAGE') IS NOT TRUE
            THEN 'PASS' ELSE 'FAIL' END;

SELECT condition, result FROM seq_repair_acceptance ORDER BY 1;

DO $gate$
DECLARE
  v_fail int;
  v_list text;
BEGIN
  SELECT count(*), string_agg(condition, ' · ') INTO v_fail, v_list
    FROM seq_repair_acceptance WHERE result <> 'PASS';
  IF v_fail > 0 THEN
    RAISE EXCEPTION 'REPAIR_ACCEPTANCE_FAILED: % بند مش PASS (%) — مفيش commit', v_fail, v_list;
  END IF;
  RAISE NOTICE 'كل بنود التحقق PASS';
END
$gate$;

COMMIT;
