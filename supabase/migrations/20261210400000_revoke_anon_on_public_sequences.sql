-- 20261210400000_revoke_anon_on_public_sequences.sql · sha256(lines 2..N) = 2cafe122040b301b3431ce5a44f5cb4f71c26713e612d136c78991ffb4303c25
-- ============================================================================
--  سدّ منح anon على تسلسلات public — نسخة ٢: أسماء صريحة، بدون لف على الكتالوج
--  نظرة (Nazra ERP) — ١٠ ديسمبر ٢٠٢٦
--
--  اللي الملف بيعمله بالظبط:
--   (أ) تمانية أوامر REVOKE صريحة بالاسم، واحد لكل تسلسل، وكل واحد محاط بفحص وجود
--       to_regclass(...) IS NOT NULL عشان يشتغل على أي نسخة من غير ما يفشل.
--       مفيش FOR … IN SELECT على الكتالوج ومفيش سحب من أي كائن مش مسمّى هنا.
--   (ب) استعلام معلوماتي بيرجّع أي تسلسل تاني في public لسه عليه anon.
--       **ما بيسحبش منه، وما بيفشّلش الملف.** الغرض إن المراجع يشوف لو فيه حاجة بره التمانية.
--   (ج) سحب anon من صف الـdefaults المخزّن (الدور postgres · السكيمة public · النوع S).
--   (د) لا يلمس authenticated ولا service_role، ولا يلمس migration_log_id_seq.
--
--  ملاحظة: بوستجريس ماعندهاش «REVOKE … IF EXISTS»، فالفحص بto_regclass هو المكافئ.
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
--  (أ) تمانية سحوبات صريحة بالاسم
-- ----------------------------------------------------------------------------
DO $revoke_named$
BEGIN
  IF to_regclass('public.cash_txn_seq') IS NOT NULL THEN
    EXECUTE 'revoke all on sequence public.cash_txn_seq from anon';
  END IF;
  IF to_regclass('public.credit_note_seq') IS NOT NULL THEN
    EXECUTE 'revoke all on sequence public.credit_note_seq from anon';
  END IF;
  IF to_regclass('public.delivery_note_seq') IS NOT NULL THEN
    EXECUTE 'revoke all on sequence public.delivery_note_seq from anon';
  END IF;
  IF to_regclass('public.expense_seq') IS NOT NULL THEN
    EXECUTE 'revoke all on sequence public.expense_seq from anon';
  END IF;
  IF to_regclass('public.goods_receipt_seq') IS NOT NULL THEN
    EXECUTE 'revoke all on sequence public.goods_receipt_seq from anon';
  END IF;
  IF to_regclass('public.journal_seq') IS NOT NULL THEN
    EXECUTE 'revoke all on sequence public.journal_seq from anon';
  END IF;
  IF to_regclass('public.payment_seq') IS NOT NULL THEN
    EXECUTE 'revoke all on sequence public.payment_seq from anon';
  END IF;
  IF to_regclass('public.purchase_invoice_seq') IS NOT NULL THEN
    EXECUTE 'revoke all on sequence public.purchase_invoice_seq from anon';
  END IF;
END
$revoke_named$;

-- ----------------------------------------------------------------------------
--  (ب) استعلام معلوماتي: تسلسلات تانية في public عليها anon (قراءة فقط)
-- ----------------------------------------------------------------------------
SELECT c.relname AS seq_other_with_anon,
       EXISTS (SELECT 1 FROM aclexplode(c.relacl) g WHERE g.grantee = 'anon'::regrole AND g.privilege_type = 'USAGE') AS anon_usage,
       EXISTS (SELECT 1 FROM aclexplode(c.relacl) g WHERE g.grantee = 'anon'::regrole AND g.privilege_type = 'SELECT') AS anon_select
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'public'
   AND c.relkind = 'S'
   AND c.relname NOT IN ('cash_txn_seq', 'credit_note_seq', 'delivery_note_seq', 'expense_seq', 'goods_receipt_seq', 'journal_seq', 'payment_seq', 'purchase_invoice_seq')
   AND EXISTS (SELECT 1 FROM aclexplode(c.relacl) g WHERE g.grantee = 'anon'::regrole)
 ORDER BY 1;

DO $info$
DECLARE
  v_names text;
BEGIN
  SELECT string_agg(c.relname, ', ' ORDER BY c.relname) INTO v_names
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public'
     AND c.relkind = 'S'
     AND c.relname NOT IN ('cash_txn_seq', 'credit_note_seq', 'delivery_note_seq', 'expense_seq', 'goods_receipt_seq', 'journal_seq', 'payment_seq', 'purchase_invoice_seq')
     AND EXISTS (SELECT 1 FROM aclexplode(c.relacl) g WHERE g.grantee = 'anon'::regrole);
  IF v_names IS NULL THEN
    RAISE NOTICE 'فحص معلوماتي: مفيش أي تسلسل تاني في public عليه anon';
  ELSE
    RAISE NOTICE 'فحص معلوماتي: تسلسلات تانية عليها anon ولم تُلمس: %', v_names;
  END IF;
END
$info$;

-- ----------------------------------------------------------------------------
--  (ج) صف الـdefaults المخزّن للتسلسلات في public: سحب anon
-- ----------------------------------------------------------------------------
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon;

-- ----------------------------------------------------------------------------
--  (د) تحقق على التسلسلات المعنية بالاسم — نتيجة لكل بند، وبوابة قبل الـCOMMIT
-- ----------------------------------------------------------------------------
CREATE TEMP TABLE seq_acceptance ON COMMIT DROP AS
SELECT 'S1a — منحة مباشرة: مفيش أي تسلسل من التمانية عليه anon في aclexplode(relacl)' AS condition,
       CASE WHEN count(*) FILTER (
              WHERE EXISTS (SELECT 1 FROM aclexplode(c.relacl) g WHERE g.grantee = 'anon'::regrole)) = 0
            THEN 'PASS' ELSE 'FAIL' END AS result
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'public' AND c.relkind = 'S' AND c.relname IN ('cash_txn_seq','credit_note_seq','delivery_note_seq','expense_seq','goods_receipt_seq','journal_seq','payment_seq','purchase_invoice_seq')
UNION ALL
SELECT 'S1b — عبر PUBLIC: مفيش صف grantee=0 (PUBLIC) على أي تسلسل من التمانية',
       CASE WHEN count(*) FILTER (
              WHERE EXISTS (SELECT 1 FROM aclexplode(c.relacl) g WHERE g.grantee = 0)) = 0
            THEN 'PASS' ELSE 'FAIL' END
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'public' AND c.relkind = 'S' AND c.relname IN ('cash_txn_seq','credit_note_seq','delivery_note_seq','expense_seq','goods_receipt_seq','journal_seq','payment_seq','purchase_invoice_seq')
UNION ALL
SELECT 'S1c — عبر عضوية دور: anon عنده ٠ صف في pg_auth_members (مفيش وصول بالوراثة)',
       CASE WHEN (SELECT count(*) FROM pg_auth_members m WHERE m.member = 'anon'::regrole) = 0
            THEN 'PASS' ELSE 'FAIL' END
UNION ALL
SELECT 'S2 — anon مش في صف الـdefaults (postgres · public · S)',
       CASE WHEN EXISTS (
              SELECT 1 FROM pg_default_acl d, aclexplode(d.defaclacl) g
               WHERE d.defaclrole = 'postgres'::regrole
                 AND d.defaclnamespace = 'public'::regnamespace
                 AND d.defaclobjtype = 'S'
                 AND g.grantee = 'anon'::regrole)
            THEN 'FAIL' ELSE 'PASS' END
UNION ALL
SELECT 'S3 — authenticated لسه عنده USAGE على التمانية',
       CASE WHEN count(*) FILTER (
              WHERE has_sequence_privilege('authenticated', to_regclass('public.'||v.name), 'USAGE')) = 8
            THEN 'PASS' ELSE 'FAIL' END
  FROM (VALUES ('cash_txn_seq'),('credit_note_seq'),('delivery_note_seq'),('expense_seq'),
               ('goods_receipt_seq'),('journal_seq'),('payment_seq'),('purchase_invoice_seq')) v(name)
UNION ALL
SELECT 'S4 — service_role لسه عنده USAGE على التمانية',
       CASE WHEN count(*) FILTER (
              WHERE has_sequence_privilege('service_role', to_regclass('public.'||v.name), 'USAGE')) = 8
            THEN 'PASS' ELSE 'FAIL' END
  FROM (VALUES ('cash_txn_seq'),('credit_note_seq'),('delivery_note_seq'),('expense_seq'),
               ('goods_receipt_seq'),('journal_seq'),('payment_seq'),('purchase_invoice_seq')) v(name)
UNION ALL
SELECT 'S5 — authenticated لسه مش عنده USAGE على migration_log_id_seq (ما اتلمسش)',
       CASE WHEN has_sequence_privilege('authenticated', to_regclass('public.migration_log_id_seq'), 'USAGE') IS NOT TRUE
            THEN 'PASS' ELSE 'FAIL' END;

SELECT condition, result FROM seq_acceptance ORDER BY 1;

DO $gate$
DECLARE
  v_fail int;
  v_list text;
BEGIN
  SELECT count(*), string_agg(condition, ' · ') INTO v_fail, v_list
    FROM seq_acceptance WHERE result <> 'PASS';
  IF v_fail > 0 THEN
    RAISE EXCEPTION 'ACCEPTANCE_FAILED: % بند مش PASS (%) — مفيش commit', v_fail, v_list;
  END IF;
  RAISE NOTICE 'كل بنود التحقق PASS';
END
$gate$;

COMMIT;
