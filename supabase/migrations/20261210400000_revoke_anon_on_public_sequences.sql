-- 20261210400000_revoke_anon_on_public_sequences.sql · sha256(lines 2..N) = 5581777eb84f6ce1eb6feeae2db40e29f0e3e35fe33f1c39d9e054f50ba0d356
-- ============================================================================
--  سدّ منح anon على تسلسلات public — نسخة ٥
--  نظرة (Nazra ERP) — ١٠ ديسمبر ٢٠٢٦
--
--  اللي الملف بيعمله بالترتيب، كله في معاملة واحدة:
--   (١) بوابة قبل أي سحب: التمانية أسماء لازم يكونوا موجودين. الناقص بيرمي
--       SEQUENCE_MISSING باسمه ويرجع المعاملة.
--   (٢) بوابة قبل أي سحب: مفيش تسلسل تاني في public عنده صلاحية **فعلية** لـanon
--       (USAGE أو SELECT أو UPDATE). الفحص بـhas_sequence_privilege، اللي بيحسب
--       PUBLIC والوراثة مع بعض — مش بـaclexplode على اسم الدور.
--       أي تسلسل زيادة بالشكل ده بيرمي EXTRA_SEQ_WITH_ANON باسمه.
--   (٣) بوابة قبل أي سحب: مفيش مدخل PUBLIC على **المستوى العام** (defaclnamespace = 0) للتسلسلات.
--       السحب على مستوى السكيما مش بيلغيه، فهو خارج نطاق الملف وبيوقف التنفيذ.
--   (٤) تمانية REVOKE صريحة بالاسم. مفيش FOR … IN SELECT على الكتالوج.
--       وبعدها سحب anon وPUBLIC من صف الـdefaults (الدور postgres · السكيمة public · النوع S).
--   (٥) تحقق بعد السحب وقبل الـCOMMIT: التمانية مابقاش ليهم صلاحية فعلية لـanon في
--       التلاتة (USAGE/SELECT/UPDATE)، ومفيش مدخل anon ولا PUBLIC في الـdefault ACL للسكيمة،
--       وauthenticated وservice_role لسه عندهم منحهم.
--       أي بند مش PASS بيرمي ويرجع المعاملة.
--
--  الفحص البعدي مش بديل عن البوابات اللي قبله: البوابات بتمنع أي تغيير لما النطاق
--  مش مطابق، والفحص البعدي بيثبت إن النتيجة اللي المفروض تحصل حصلت.
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
--  (١) بوابة: التمانية موجودين — قبل أي سحب
-- ----------------------------------------------------------------------------
DO $gate_names$
DECLARE
  v_missing text;
BEGIN
  SELECT string_agg(w, ', ' ORDER BY w) INTO v_missing
    FROM unnest(ARRAY['cash_txn_seq','credit_note_seq','delivery_note_seq','expense_seq','goods_receipt_seq','journal_seq','payment_seq','purchase_invoice_seq']) w
   WHERE to_regclass('public.' || w) IS NULL;
  IF v_missing IS NOT NULL THEN
    RAISE EXCEPTION 'SEQUENCE_MISSING: تسلسلات ناقصة في public: % — مفيش أي سحب ومفيش commit', v_missing;
  END IF;
  RAISE NOTICE 'بوابة ١: التمانية كلهم موجودين (8/8)';
END
$gate_names$;

-- ----------------------------------------------------------------------------
--  (٢) بوابة: مفيش تسلسل إضافي عليه صلاحية فعلية لـanon — قبل أي سحب
-- ----------------------------------------------------------------------------
DO $gate_extra$
DECLARE
  v_names text;
BEGIN
  SELECT string_agg(c.relname, ', ' ORDER BY c.relname) INTO v_names
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public'
     AND c.relkind = 'S'
     AND c.relname NOT IN ('cash_txn_seq','credit_note_seq','delivery_note_seq','expense_seq','goods_receipt_seq','journal_seq','payment_seq','purchase_invoice_seq')
     AND ( has_sequence_privilege('anon', c.oid, 'USAGE')
        OR has_sequence_privilege('anon', c.oid, 'SELECT')
        OR has_sequence_privilege('anon', c.oid, 'UPDATE') );
  IF v_names IS NOT NULL THEN
    RAISE EXCEPTION 'EXTRA_SEQ_WITH_ANON: تسلسلات بره التمانية عندها صلاحية فعلية لـanon (USAGE/SELECT/UPDATE): % — مفيش سحب ومفيش commit', v_names;
  END IF;
  RAISE NOTICE 'بوابة ٢: مفيش أي تسلسل تاني في public عنده صلاحية فعلية لـanon';
END
$gate_extra$;

-- ----------------------------------------------------------------------------
--  (٣) بوابة: مفيش مدخل PUBLIC على المستوى العام للتسلسلات — قبل أي سحب
-- ----------------------------------------------------------------------------
DO $gate_global$
DECLARE
  v_entries text;
BEGIN
  SELECT string_agg(d.defaclrole::regrole::text || ' → ' || d.defaclacl::text, ' · ' ORDER BY 1) INTO v_entries
    FROM pg_default_acl d, aclexplode(d.defaclacl) a
   WHERE d.defaclnamespace = 0
     AND d.defaclobjtype = 'S'
     AND a.grantee = 0;
  IF v_entries IS NOT NULL THEN
    RAISE EXCEPTION 'GLOBAL_DEFAULT_ACL_PUBLIC: في منحة PUBLIC على مستوى الدور (كل السكيمات): % — ده خارج نطاق الحزمة ومحتاج قرار منفصل. السحب على مستوى السكيما مش بيلغيه، فمفيش أي سحب ومفيش commit.', v_entries;
  END IF;
  RAISE NOTICE 'بوابة ٣: مفيش مدخل PUBLIC على المستوى العام للتسلسلات';
END
$gate_global$;

-- ----------------------------------------------------------------------------
--  (٤) السحب: التمانية بالاسم، وبعده صف الـdefaults
-- ----------------------------------------------------------------------------
DO $revoke$
BEGIN
EXECUTE 'revoke all on sequence public.cash_txn_seq from anon';
EXECUTE 'revoke all on sequence public.credit_note_seq from anon';
EXECUTE 'revoke all on sequence public.delivery_note_seq from anon';
EXECUTE 'revoke all on sequence public.expense_seq from anon';
EXECUTE 'revoke all on sequence public.goods_receipt_seq from anon';
EXECUTE 'revoke all on sequence public.journal_seq from anon';
EXECUTE 'revoke all on sequence public.payment_seq from anon';
EXECUTE 'revoke all on sequence public.purchase_invoice_seq from anon';
END
$revoke$;

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon, PUBLIC;

-- ----------------------------------------------------------------------------
--  (٥) تحقق بعد السحب، وقبل الـCOMMIT
-- ----------------------------------------------------------------------------
CREATE TEMP TABLE seq_acceptance ON COMMIT DROP AS
SELECT 'S1 — التمانية مابقاش ليهم صلاحية فعلية لـanon في USAGE/SELECT/UPDATE' AS condition,
       CASE WHEN count(*) FILTER (
              WHERE has_sequence_privilege('anon', c.oid, 'USAGE')
                 OR has_sequence_privilege('anon', c.oid, 'SELECT')
                 OR has_sequence_privilege('anon', c.oid, 'UPDATE')) = 0
            THEN 'PASS' ELSE 'FAIL' END AS result
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'public' AND c.relkind = 'S' AND c.relname IN ('cash_txn_seq','credit_note_seq','delivery_note_seq','expense_seq','goods_receipt_seq','journal_seq','payment_seq','purchase_invoice_seq')
UNION ALL
SELECT 'S2 — مفيش anon ولا PUBLIC في صف الـdefaults (postgres · public · S)',
       CASE WHEN EXISTS (
              SELECT 1 FROM pg_default_acl d, aclexplode(d.defaclacl) g
               WHERE d.defaclrole = 'postgres'::regrole
                 AND d.defaclnamespace = 'public'::regnamespace
                 AND d.defaclobjtype = 'S'
                 AND (g.grantee = 0 OR g.grantee = 'anon'::regrole))
            THEN 'FAIL' ELSE 'PASS' END
UNION ALL
SELECT 'S3 — authenticated لسه عنده USAGE على التمانية',
       CASE WHEN count(*) FILTER (
              WHERE has_sequence_privilege('authenticated', c.oid, 'USAGE')) = 8
            THEN 'PASS' ELSE 'FAIL' END
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'public' AND c.relkind = 'S' AND c.relname IN ('cash_txn_seq','credit_note_seq','delivery_note_seq','expense_seq','goods_receipt_seq','journal_seq','payment_seq','purchase_invoice_seq')
UNION ALL
SELECT 'S4 — service_role لسه عنده USAGE على التمانية',
       CASE WHEN count(*) FILTER (
              WHERE has_sequence_privilege('service_role', c.oid, 'USAGE')) = 8
            THEN 'PASS' ELSE 'FAIL' END
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'public' AND c.relkind = 'S' AND c.relname IN ('cash_txn_seq','credit_note_seq','delivery_note_seq','expense_seq','goods_receipt_seq','journal_seq','payment_seq','purchase_invoice_seq')
UNION ALL
SELECT 'S5 — authenticated لسه مش عنده USAGE على migration_log_id_seq (ما اتلمسش)',
       CASE WHEN has_sequence_privilege('authenticated', 'public.migration_log_id_seq'::regclass, 'USAGE') IS NOT TRUE
            THEN 'PASS' ELSE 'FAIL' END;

SELECT condition, result FROM seq_acceptance ORDER BY 1;

DO $gate_result$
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
$gate_result$;

COMMIT;
