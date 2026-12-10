-- 20261210400000_revoke_anon_on_public_sequences.sql · sha256(lines 2..N) = bf2b17ef24f3e8402c5bde07600f23af01df908b581858b6edb9580d5c0da87c
-- ============================================================================
--  سدّ منح anon على تسلسلات public
--  نظرة (Nazra ERP) — ١٠ ديسمبر ٢٠٢٦
--
--  اللي الملف بيعمله بالظبط، ومفيش حاجة تانية:
--   (أ) لكل تسلسل موجود حاليًا في public وعليه أي صلاحية لـanon: REVOKE ALL FROM anon.
--       ملاحظة: بوستجريس ماعندهاش «REVOKE … IF EXISTS». البديل المكافئ إن الـREVOKE
--       بيتولد بالكود من كتالوج pg_class للتسلسلات الموجودة بس، فمفيش كائن مفقود
--       يقدر يفشّل الملف، والملف بيشتغل على أي نسخة.
--   (ب) تعديل صف الـdefaults المخزّن (الدور postgres · السكيما public · النوع S)
--       بسحب anon منه، فأي تسلسل جديد يتعمل بـpostgres في public ميلادش وفيه anon.
--   (ج) لا يلمس authenticated ولا service_role على التسلسلات.
--   (د) لا يمسح ولا يعيد تسمية أي كائن، ولا يلمس أي جدول أو دالة.
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
--  (أ) سحب منح anon من كل تسلسلات public الموجودة
-- ----------------------------------------------------------------------------
DO $revoke_anon$
DECLARE
  r record;
  v_count int := 0;
BEGIN
  FOR r IN
    SELECT c.oid::regclass AS qname
      FROM pg_class c
      JOIN pg_namespace n ON n.oid = c.relnamespace
     WHERE n.nspname = 'public'
       AND c.relkind = 'S'
       AND EXISTS (SELECT 1 FROM aclexplode(c.relacl) g
                    WHERE g.grantee = 'anon'::regrole)
  LOOP
    EXECUTE format('revoke all on sequence %s from anon', r.qname);
    v_count := v_count + 1;
    RAISE NOTICE 'اتسحب من anon على %', r.qname;
  END LOOP;
  RAISE NOTICE 'عدد التسلسلات اللي اتسحب منها: %', v_count;
END
$revoke_anon$;

-- ----------------------------------------------------------------------------
--  (ب) صف الـdefaults المخزّن للتسلسلات في public: سحب anon
-- ----------------------------------------------------------------------------
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon;

-- ----------------------------------------------------------------------------
--  تحقق: نتيجة لكل بند، وبوابة تمنع الـCOMMIT لو أي بند مش PASS
-- ----------------------------------------------------------------------------
CREATE TEMP TABLE seq_acceptance ON COMMIT DROP AS
SELECT 'S1 — مفيش تسلسل في public عليه أي صلاحية لـanon' AS condition,
       CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS result
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'public' AND c.relkind = 'S'
   AND EXISTS (SELECT 1 FROM aclexplode(c.relacl) g
                WHERE g.grantee = 'anon'::regrole)
UNION ALL
SELECT 'S2 — anon مش موجود في صف الـdefaults (postgres · public · S)',
       CASE WHEN EXISTS (
              SELECT 1 FROM pg_default_acl d, aclexplode(d.defaclacl) g
               WHERE d.defaclrole = 'postgres'::regrole
                 AND d.defaclnamespace = 'public'::regnamespace
                 AND d.defaclobjtype = 'S'
                 AND g.grantee = 'anon'::regrole)
            THEN 'FAIL' ELSE 'PASS' END
UNION ALL
SELECT 'S3 — authenticated لسه عنده USAGE على التسلسلات الثمانية الموجودة قبل التغيير',
       CASE WHEN (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
                   WHERE n.nspname = 'public' AND c.relkind = 'S'
                     AND c.relname IN ('cash_txn_seq','credit_note_seq','delivery_note_seq','expense_seq',
                                       'goods_receipt_seq','journal_seq','payment_seq','purchase_invoice_seq')
                     AND EXISTS (SELECT 1 FROM aclexplode(c.relacl) g
                                  WHERE g.grantee = 'authenticated'::regrole
                                    AND g.privilege_type = 'USAGE')) = 8
            THEN 'PASS' ELSE 'FAIL' END
UNION ALL
SELECT 'S4 — service_role لسه عنده USAGE على كل تسلسلات public',
       CASE WHEN (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
                   WHERE n.nspname = 'public' AND c.relkind = 'S'
                     AND EXISTS (SELECT 1 FROM aclexplode(c.relacl) g
                                  WHERE g.grantee = 'service_role'::regrole
                                    AND g.privilege_type = 'USAGE'))
                 = (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
                     WHERE n.nspname = 'public' AND c.relkind = 'S')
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
