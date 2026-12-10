-- 20261210400000_revoke_anon_on_public_sequences.sql · sha256(lines 2..N) = 54c0bd11f4c2f89a79b975e7173e2ae9cb183bc8b2e690f728b8e9391d1d9877
-- ============================================================================
--  سدّ منح anon على تسلسلات public — نسخة ٤
--  نظرة (Nazra ERP) — ١٠ ديسمبر ٢٠٢٦
--
--  اللي الملف بيعمله بالترتيب، كله في معاملة واحدة:
--   (١) بوابة قبل أي سحب: التمانية أسماء لازم يكونوا موجودين. الناقص بيرمي
--       SEQUENCE_MISSING باسمه ويرجع المعاملة.
--   (٢) بوابة قبل أي سحب: مفيش تسلسل تاني في public عنده صلاحية **فعلية** لـanon
--       (USAGE أو SELECT أو UPDATE). الفحص بـhas_sequence_privilege، اللي بيحسب
--       PUBLIC والوراثة مع بعض — مش بـaclexplode على اسم الدور.
--       أي تسلسل زيادة بالشكل ده بيرمي EXTRA_SEQ_WITH_ANON باسمه.
--   (٣) تمانية REVOKE صريحة بالاسم. مفيش FOR … IN SELECT على الكتالوج.
--       وبعدها سحب anon من صف الـdefaults (الدور postgres · السكيمة public · النوع S).
--   (٤) تحقق بعد السحب وقبل الـCOMMIT: التمانية مابقاش ليهم صلاحية فعلية لـanon في
--       التلاتة (USAGE/SELECT/UPDATE)، وauthenticated وservice_role لسه عندهم منحهم.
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
--  (٣) السحب: التمانية بالاسم، وبعده صف الـdefaults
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

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon;

-- ----------------------------------------------------------------------------
--  (٤) تحقق بعد السحب، وقبل الـCOMMIT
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
