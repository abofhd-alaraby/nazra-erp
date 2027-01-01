-- 20261210400000_revoke_anon_on_public_sequences.sql · sha256(lines 2..N) = e12437f757e34f02fc41eb8ed4dcce4a1825db8c607f86a54c1c700343926f95
-- ============================================================================
--  سدّ منح anon على تسلسلات public — نسخة ٧
--  نظرة (Nazra ERP) — ١٠ ديسمبر ٢٠٢٦
--
--  اللي الملف بيعمله بالترتيب، كله في معاملة واحدة:
--   (١) بوابة قبل أي سحب: التمانية أسماء لازم يكونوا موجودين. الناقص بيرمي
--       SEQUENCE_MISSING باسمه ويرجع المعاملة.
--   (٢) بوابة قبل أي سحب: مفيش تسلسل تاني في public عنده صلاحية **فعلية** لـanon
--       (USAGE أو SELECT أو UPDATE). الفحص بـhas_sequence_privilege، اللي بيحسب
--       PUBLIC والوراثة مع بعض — مش بـaclexplode على اسم الدور.
--       أي تسلسل زيادة بالشكل ده بيرمي EXTRA_SEQ_WITH_ANON باسمه.
--   (٢ب) بوابة قبل أي سحب: أي واحد من التمانية عنده مدخل PUBLIC في relacl بتاعه
--       بيرمي PUBLIC_GRANT_LIVE_ON_TARGET، والرسالة بتسمّي **كل** تسلسل من التمانية
--       عليه منحة PUBLIC قائمة. السبب: سحب anon مش بيشيل منحة PUBLIC، فالتسلسل هيفضل
--       مفتوح لـanon بعد السحب — يعني الحالة دي مش قابلة للإصلاح بالحزمة، فلازم تتوقف.
--       الفحص بـaclexplode على عمود relacl نفسه، والمدخل بيتعرف بـgrantee = 0،
--       لأن PUBLIC مش دور ومينفعش يتفحص باسم دور.
--   (٣) بوابة قبل أي سحب: مفيش مدخل PUBLIC على **المستوى العام** (defaclnamespace = 0)
--       للتسلسلات، يعني المنح الافتراضية لدور الإنشاء مش بتتضمن PUBLIC. السحب على مستوى
--       السكيما مش بيلغيه، فهو خارج نطاق الملف وبيوقف التنفيذ.
--   (٤) تمانية REVOKE صريحة بالاسم. مفيش FOR … IN SELECT على الكتالوج.
--       وبعدها سحب anon وPUBLIC من صف الـdefaults (الدور postgres · السكيمة public · النوع S).
--   (٥) تحقق بعد السحب وقبل الـCOMMIT:
--       · S1 — التمانية بالاسم مابقاش ليهم صلاحية فعلية لـanon في التلاتة.
--       · S2 — مفيش anon ولا PUBLIC في صف الـdefaults (postgres · public · S).
--       · S3 وS4 — authenticated وservice_role لسه عندهم USAGE على التمانية.
--       · S5 — **ثابت عام على كل public**: مفيش أي تسلسل في public عليه صلاحية فعلية
--         لـanon. ده مش فحص لكائن واحد مسمّى، ومش بيعتمد على وجود أي كائن بره الريبو.
--       أي بند مش PASS بيرمي ويرجع المعاملة.
--
--  البوابتين ٢ب و٣ بيمنعوا التنفيذ لسببين مختلفين، ورسالتيهم مكتوبين بشكل مختلف عشان
--  اللي بيقرأ يعرف الحالة من نص الرسالة نفسها من غير ما يرجع للكود:
--   · بوابة ٢ب — منحة PUBLIC **قائمة الآن** على تسلسل من التمانية. السحب مش بيشيلها،
--     فالتسلسل بيفضل مفتوح. بتوقف قبل أي سحب.
--   · بوابة ٣ — المنح **الافتراضية** لدور الإنشاء بتتضمن PUBLIC، يعني أي تسلسل جديد
--     هيتولّد بمنحة PUBLIC، والمنحة ترجع تاني بعد السحب. بتوقف قبل أي سحب كمان، لكن
--     السبب مختلف: مش منحة قائمة، لكن منحة هتتولّد.
--
--  الفحص البعدي مش بديل عن البوابات اللي قبله: البوابات بتمنع أي تغيير لما النطاق
--  مش مطابق، والفحص البعدي بيثبت إن النتيجة اللي المفروض تحصل حصلت.
--
--  الأسماء والأدوار اللي الملف بيستعملها:
--   · كل الكائنات المسمّاة بالاسم في الملف (التسلسلات التمانية) موجودة في ميجريشنز
--     الريبو، ومفيش أي كائن تاني مسمّى. مفيش أي اعتماد على جدول أو تسلسل حيّ.
--   · أدوار المنصة (anon · authenticated · service_role) والسكيمة public وصف الـdefaults
--     بتاع postgres بيتجابوا من الكتالوج بالاسم (pg_roles / pg_namespace)، وبتبقى NULL
--     لو مش موجودة، والفحص بيعدّي بدل ما يرمي.
--   · الاستثناء: ALTER DEFAULT PRIVILEGES FOR ROLE postgres جملة SQL مالهاش شكل شرطي؛
--     لو الدور postgres مش موجود، الملف بيرمي عندها.
--
--  حدود الحزمة — مقصودة ومكتوبة هنا صريحة:
--  البوابات بتغطي anon وPUBLIC بس. صلاحيات الأدوار التانية (authenticated و
--  service_role وأي دور تاني) مش بتوقف التنفيذ ومش بتتلمس: مفيش بوابة بتفحصها،
--  ومفيش سحب بياخد منها حاجة. الاستثناء الوحيد اللي بيوقف التنفيذ من بره التمانية
--  هو ظهور وصول لـanon (مباشر أو من خلال PUBLIC) على تسلسل قائم تاني في public —
--  بوابة ٢.
--
--  نطاق السحب ≠ نطاق التحقق:
--   · السحب — التمانية **بالاسم** بس، ومفيش أي سحب على أي تسلسل تاني.
--   · التحقق — أوسع: S5 بيكشف أي تسلسل في public عليه صلاحية فعلية لـanon، وبيسمّي
--     التسلسلات المتبقية في نص البند نفسه لو فيه.
--   · لو ظهر تسلسل إضافي عليه وصول لـanon، الحزمة بتوقف (بوابة ٢) ومبتسحبش منه
--     تلقائيًا؛ القرار في الحالة دي قرار صاحب القاعدة.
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
  v_anon oid := (SELECT oid FROM pg_roles WHERE rolname = 'anon');
  v_names text;
BEGIN
  SELECT string_agg(c.relname, ', ' ORDER BY c.relname) INTO v_names
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public'
     AND c.relkind = 'S'
     AND c.relname NOT IN ('cash_txn_seq','credit_note_seq','delivery_note_seq','expense_seq','goods_receipt_seq','journal_seq','payment_seq','purchase_invoice_seq')
     AND ( has_sequence_privilege(v_anon, c.oid, 'USAGE')
        OR has_sequence_privilege(v_anon, c.oid, 'SELECT')
        OR has_sequence_privilege(v_anon, c.oid, 'UPDATE') );
  IF v_names IS NOT NULL THEN
    RAISE EXCEPTION 'EXTRA_SEQ_WITH_ANON: تسلسلات بره التمانية عندها صلاحية فعلية لـanon (USAGE/SELECT/UPDATE): % — مفيش سحب ومفيش commit', v_names;
  END IF;
  RAISE NOTICE 'بوابة ٢: مفيش أي تسلسل تاني في public عنده صلاحية فعلية لـanon';
END
$gate_extra$;

-- ----------------------------------------------------------------------------
--  (٢ب) بوابة: مفيش منحة PUBLIC قائمة على أي واحد من التمانية — قبل أي سحب
--  سحب anon مش بيشيل منحة PUBLIC، فالتسلسل هيفضل مفتوح لـanon بعد السحب.
--  الحالة دي مش قابلة للإصلاح بالحزمة، فلازم تتوقف قبل أي سحب.
--  PUBLIC مش دور، فالمدخل بيتعرف من aclexplode على عمود relacl نفسه بـgrantee = 0.
-- ----------------------------------------------------------------------------
DO $gate_public_on_target$
DECLARE
  v_names text;
BEGIN
  SELECT string_agg(x, ', ' ORDER BY x) INTO v_names
    FROM ( SELECT DISTINCT c.relname AS x
             FROM pg_class c
             JOIN pg_namespace n ON n.oid = c.relnamespace
             CROSS JOIN LATERAL aclexplode(c.relacl) a
            WHERE n.nspname = 'public'
              AND c.relkind = 'S'
              AND c.relname IN ('cash_txn_seq','credit_note_seq','delivery_note_seq','expense_seq','goods_receipt_seq','journal_seq','payment_seq','purchase_invoice_seq')
              AND a.grantee = 0 ) s;
  IF v_names IS NOT NULL THEN
    RAISE EXCEPTION 'PUBLIC_GRANT_LIVE_ON_TARGET: منحة PUBLIC قائمة الآن على تسلسلات من التمانية: % — سحب anon مش بيشيل منحة PUBLIC، فالتسلسل هيفضل مفتوح لـanon بعد السحب. الحالة دي مش قابلة للإصلاح بالحزمة. وقفت قبل أي سحب، ومفيش commit.', v_names;
  END IF;
  RAISE NOTICE 'بوابة ٢ب: مفيش منحة PUBLIC قائمة على أي واحد من التمانية';
END
$gate_public_on_target$;

-- ----------------------------------------------------------------------------
--  (٣) بوابة: مفيش مدخل PUBLIC في المنح الافتراضية على المستوى العام — قبل أي سحب
-- ----------------------------------------------------------------------------
DO $gate_global$
DECLARE
  v_entries text;
BEGIN
  SELECT string_agg(pg_get_userbyid(d.defaclrole) || ' → ' || d.defaclacl::text, ' · ' ORDER BY 1) INTO v_entries
    FROM pg_default_acl d, aclexplode(d.defaclacl) a
   WHERE d.defaclnamespace = 0
     AND d.defaclobjtype = 'S'
     AND a.grantee = 0;
  IF v_entries IS NOT NULL THEN
    RAISE EXCEPTION 'GLOBAL_DEFAULT_ACL_PUBLIC: المنح الافتراضية للتسلسلات على مستوى الدور (defaclnamespace = 0) فيها PUBLIC عند دور الإنشاء: % — يعني أي تسلسل جديد هيتولّد بمنحة PUBLIC، فالمنحة ترجع تاني بعد السحب. ده خارج نطاق الحزمة ومحتاج قرار منفصل. وقفت قبل أي سحب، ومفيش commit.', v_entries;
  END IF;
  RAISE NOTICE 'بوابة ٣: المنح الافتراضية على المستوى العام مش فيها PUBLIC';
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
              WHERE has_sequence_privilege((SELECT oid FROM pg_roles WHERE rolname = 'anon'), c.oid, 'USAGE')
                 OR has_sequence_privilege((SELECT oid FROM pg_roles WHERE rolname = 'anon'), c.oid, 'SELECT')
                 OR has_sequence_privilege((SELECT oid FROM pg_roles WHERE rolname = 'anon'), c.oid, 'UPDATE')) = 0
            THEN 'PASS' ELSE 'FAIL' END AS result
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'public' AND c.relkind = 'S' AND c.relname IN ('cash_txn_seq','credit_note_seq','delivery_note_seq','expense_seq','goods_receipt_seq','journal_seq','payment_seq','purchase_invoice_seq')
UNION ALL
SELECT 'S2 — مفيش anon ولا PUBLIC في صف الـdefaults (postgres · public · S)',
       CASE WHEN EXISTS (
              SELECT 1 FROM pg_default_acl d, aclexplode(d.defaclacl) g
               WHERE d.defaclrole = (SELECT oid FROM pg_roles WHERE rolname = 'postgres')
                 AND d.defaclnamespace = (SELECT oid FROM pg_namespace WHERE nspname = 'public')
                 AND d.defaclobjtype = 'S'
                 AND (g.grantee = 0 OR g.grantee = (SELECT oid FROM pg_roles WHERE rolname = 'anon')))
            THEN 'FAIL' ELSE 'PASS' END
UNION ALL
SELECT 'S3 — authenticated لسه عنده USAGE على التمانية',
       CASE WHEN count(*) FILTER (
              WHERE has_sequence_privilege((SELECT oid FROM pg_roles WHERE rolname = 'authenticated'), c.oid, 'USAGE')) = 8
            THEN 'PASS' ELSE 'FAIL' END
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'public' AND c.relkind = 'S' AND c.relname IN ('cash_txn_seq','credit_note_seq','delivery_note_seq','expense_seq','goods_receipt_seq','journal_seq','payment_seq','purchase_invoice_seq')
UNION ALL
SELECT 'S4 — service_role لسه عنده USAGE على التمانية',
       CASE WHEN count(*) FILTER (
              WHERE has_sequence_privilege((SELECT oid FROM pg_roles WHERE rolname = 'service_role'), c.oid, 'USAGE')) = 8
            THEN 'PASS' ELSE 'FAIL' END
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'public' AND c.relkind = 'S' AND c.relname IN ('cash_txn_seq','credit_note_seq','delivery_note_seq','expense_seq','goods_receipt_seq','journal_seq','payment_seq','purchase_invoice_seq')
UNION ALL
SELECT 'S5 — مفيش أي تسلسل في public عليه صلاحية فعلية لـanon'
       || coalesce(' — المتبقي: ' || s.names, ''),
       CASE WHEN s.n = 0 THEN 'PASS' ELSE 'FAIL' END
  FROM ( SELECT count(*) AS n,
                string_agg(x, ', ' ORDER BY x) AS names
           FROM ( SELECT DISTINCT c.relname AS x
                    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
                   WHERE n.nspname = 'public' AND c.relkind = 'S'
                     AND ( has_sequence_privilege((SELECT oid FROM pg_roles WHERE rolname = 'anon'), c.oid, 'USAGE')
                        OR has_sequence_privilege((SELECT oid FROM pg_roles WHERE rolname = 'anon'), c.oid, 'SELECT')
                        OR has_sequence_privilege((SELECT oid FROM pg_roles WHERE rolname = 'anon'), c.oid, 'UPDATE') ) ) t ) s;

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
