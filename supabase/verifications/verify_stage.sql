\set ON_ERROR_STOP on
-- verify_stage.sql — فحص مرحلة واحدة من حزمة v9.
--
-- الاستخدام (v43) — **المرحلة إلزامية**:
--   psql -v ON_ERROR_STOP=1 -v stage=230000 -f supabase/verifications/verify_stage.sql
--   المراحل المسموحة: 230000 · 231000 · 232000 · 233000 · 234000 · 236000 · 261200
--   من غير `-v stage` ⇒ **`STAGE_UNKNOWN` ورمز خروج غير صفر** (مفيش افتراضي).
--
-- **النتيجة دي جزئية بطبيعتها:** الفحوص اللي مراحلها لاحقة بتطلع `SKIPPED`، فالسطر
-- `STAGE <n>: x PASS / y FAIL / z SKIPPED` **مش «الحالة النهائية»** — هو حالة **مرحلة واحدة**.
-- الحالة النهائية = تشغيل بمرحلة `236000` على قاعدة الحزمة كاملة.
-- `SKIPPED` مش PASS ومش FAIL — الخلاصة بتعدّ PASS وFAIL بس، و**صفر منفّذ = فشل**.
--
-- **رمز الخروج:** مع `\set ON_ERROR_STOP on` (في أول الملف) أي `RAISE EXCEPTION` بيوقف psql
-- ويرجّع **رمز غير صفر**. أمر التشغيل الموثّق لازم ينقل الرمز (`psql … || exit $?`).

\if :{?stage}
\else
  -- (v43) مفيش افتراضي: المرحلة إلزامية. القيمة دي مش في الخريطة ⇒ STAGE_UNKNOWN ⇒ رمز خروج غير صفر.
  \set stage __MISSING__
\endif

BEGIN;
CREATE TEMP TABLE _r (n serial, stage text, check_name text, status text, detail text) ON COMMIT DROP;
CREATE TEMP TABLE _s (rank int);
-- (v41) خريطة المراحل كاملة. أي قيمة غير معروفة **ترفض** — مش رتبة صفر.
SELECT set_config('app.stage', :'stage', true);
DO $map$ BEGIN
  IF current_setting('app.stage') NOT IN ('230000','231000','232000','233000','234000','236000','261200') THEN
    RAISE EXCEPTION 'STAGE_UNKNOWN: % — المراحل المعروفة: 230000 · 231000 · 232000 · 233000 · 234000 · 236000 · 261200',
      current_setting('app.stage') USING ERRCODE='22023';
  END IF;
END $map$;
INSERT INTO _s VALUES (CASE :'stage' WHEN '230000' THEN 1 WHEN '231000' THEN 2 WHEN '232000' THEN 3
                                   WHEN '233000' THEN 4 WHEN '234000' THEN 5 WHEN '236000' THEN 6
                                   WHEN '261200' THEN 7 END);

CREATE OR REPLACE FUNCTION pg_temp.fp(_name text, _len int, _md5 text) RETURNS boolean LANGUAGE sql AS $$
  SELECT count(*) = 1 AND bool_and(length(p.prosrc) = _len) AND bool_and(md5(p.prosrc) = _md5)
  FROM pg_proc p WHERE p.proname = _name; $$;
CREATE OR REPLACE FUNCTION pg_temp.fpd(_name text) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg(length(p.prosrc)::text || ' / ' || md5(p.prosrc), ','), 'not found')
  FROM pg_proc p WHERE p.proname = _name; $$;
CREATE OR REPLACE FUNCTION pg_temp.gr(_name text, _auth boolean, _svc boolean) RETURNS boolean LANGUAGE sql AS $$
  SELECT count(*) > 0
     AND bool_and(has_function_privilege('authenticated', p.oid, 'EXECUTE') = _auth)
     AND bool_and(has_function_privilege('service_role', p.oid, 'EXECUTE') = _svc)
     AND bool_and(NOT has_function_privilege('anon', p.oid, 'EXECUTE'))
  FROM pg_proc p WHERE p.proname = _name; $$;
CREATE OR REPLACE FUNCTION pg_temp.grd(_name text) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg('anon=' || has_function_privilege('anon', p.oid, 'EXECUTE')::text
    || ' authenticated=' || has_function_privilege('authenticated', p.oid, 'EXECUTE')::text
    || ' service_role=' || has_function_privilege('service_role', p.oid, 'EXECUTE')::text, ','), 'not found')
  FROM pg_proc p WHERE p.proname = _name; $$;

-- يضيف فحص: _at = أقل مرحلة بيبدأ فيها
-- (v41) `_exact` = الفحص بيخص مرحلة بعينها (بصمة جسم بتتغيّر بعدها) ⇒ يشتغل **في مرحلته بس**،
-- وغير كده SKIPPED — بدل ما يطلع FAIL غلط على مرحلة أحدث.
CREATE OR REPLACE FUNCTION pg_temp.add(_at int, _name text, _ok boolean, _detail text, _exact boolean DEFAULT false)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_rank int; BEGIN
  SELECT rank INTO v_rank FROM _s;
  IF v_rank < _at OR (_exact AND v_rank <> _at) THEN
    INSERT INTO _r (stage, check_name, status, detail)
    VALUES ('SKIPPED', _name, 'SKIPPED',
            CASE WHEN _exact THEN 'خاص بالمرحلة ' || _at::text ELSE 'بيبدأ من المرحلة ' || _at::text END);
  ELSE
    INSERT INTO _r (stage, check_name, status, detail) VALUES ('ON', _name, CASE WHEN _ok THEN 'PASS' ELSE 'FAIL' END, _detail);
  END IF;
END $$;

-- ===== المرحلة 230000 =====
SELECT pg_temp.add(1, '230000 post_document_atomic body e0f9e449/9409', pg_temp.fp('post_document_atomic',9409,'e0f9e4498746e3b73d81114a9aad151f'), pg_temp.fpd('post_document_atomic'), true);
SELECT pg_temp.add(1, '230000 post_document_atomic SECURITY DEFINER + search_path', (
  SELECT count(*)=1 AND bool_and(prosecdef) AND bool_and(COALESCE(array_to_string(proconfig,','),'') LIKE '%search_path=public%')
  FROM pg_proc WHERE proname='post_document_atomic'), 'definer+search_path');
-- لو القاعدة عدّت 233000، المنح اتسحبت — الفحص يطلع SKIPPED مش FAIL
CREATE OR REPLACE FUNCTION pg_temp.add3() RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_auth boolean; v_body text;
BEGIN
  SELECT has_function_privilege('authenticated','public.post_document_atomic(text,text,uuid,jsonb)','EXECUTE') INTO v_auth;
  SELECT md5(prosrc) INTO v_body FROM pg_proc WHERE proname='create_payment_posted';
  IF v_auth THEN
    PERFORM pg_temp.add(1, '230000 grants: service_role yes, authenticated yes (بيتسحب في 233000)', pg_temp.gr('post_document_atomic', true, true), pg_temp.grd('post_document_atomic'));
  ELSIF v_body = 'c2d0d212a5107956583fb99228ccb258' THEN
    INSERT INTO _r (stage, check_name, status, detail) VALUES ('PAST', '230000 grants (authenticated)', 'SKIPPED', 'القاعدة عدّت 233000 فالمنح مسحوبة — الفحص مش قابل للتطبيق هنا');
  ELSE
    PERFORM pg_temp.add(1, '230000 grants: service_role yes, authenticated yes', false, pg_temp.grd('post_document_atomic'));
  END IF;
END $$;
SELECT pg_temp.add3();
SELECT pg_temp.add(1, '230000 uq_dpl_source_event index', EXISTS (SELECT 1 FROM pg_indexes WHERE indexname='uq_dpl_source_event'), 'index');

-- ===== المرحلة 231000 =====

-- حدّ المرحلة (20261226120000) — رسالة واحدة تفرّق بين حالتين، لأن الفاحص الكامل بيعتمد على
-- RPC الرفض من 121000: بعد 120000 لوحده ⇒ فحص بصمة المرحلة الأولى؛ بعد الاتنين ⇒ الفاحص الكامل.
CREATE OR REPLACE FUNCTION pg_temp.retire_msg() RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN to_regprocedure('public.reject_expense_posted(uuid,text)') IS NOT NULL
    THEN 'اتقاعد في 20261226120000. الحالة: الترحيلان مطبقان (120000+121000) ⇒ شغّل الفاحص الكامل supabase/verifications/20261226120000_expense_approval.behaviour.verify.sql'
    ELSE 'اتقاعد في 20261226120000. الحالة: 120000 لوحده (121000 لسه) ⇒ شغّل فحص بصمة المرحلة الأولى من DEPLOY_ORDER: SELECT length(prosrc), md5(prosrc) FROM pg_proc WHERE proname=''approve_expense_posted''; ⇒ 3487 / 8223b17ea98b289c50aed762abadaba8. الفاحص الكامل محتاج 121000 كمان.'
  END $$;
-- حدّ المرحلة: بعد 120000 الجسم بقى 8223b17e/3487، فالفحص ده (عقد v8) بيتقاعد بدل فشل زائف.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_proc p WHERE p.proname='approve_expense_posted'
              AND md5(p.prosrc) = '8223b17ea98b289c50aed762abadaba8') THEN
    INSERT INTO _r (stage, check_name, status, detail)
    VALUES ('RETIRED', '231000 approve_expense_posted body 0c9e98a0/3060', 'SKIPPED', pg_temp.retire_msg());
  ELSE
    PERFORM pg_temp.add(2, '231000 approve_expense_posted body 0c9e98a0/3060', pg_temp.fp('approve_expense_posted',3060,'0c9e98a047290fc34808cfb92263a7a0'), pg_temp.fpd('approve_expense_posted'), true);
  END IF;
END $$;
SELECT pg_temp.add(2, '231000 record_payment_posted body 0ea9c51e/2319', pg_temp.fp('record_payment_posted',2319,'0ea9c51ef3848f720febf400292bcac8'), pg_temp.fpd('record_payment_posted'), true);
-- حدّ المرحلة لنفس السبب: النص اتشال بشكل مقصود في 120000.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_proc p WHERE p.proname='approve_expense_posted'
              AND md5(p.prosrc) = '8223b17ea98b289c50aed762abadaba8') THEN
    INSERT INTO _r (stage, check_name, status, detail)
    VALUES ('RETIRED', '231000 SELF_APPROVAL guard موجود', 'SKIPPED', pg_temp.retire_msg());
  ELSE
    PERFORM pg_temp.add(2, '231000 SELF_APPROVAL guard موجود', (SELECT count(*)=1 FROM pg_proc WHERE proname='approve_expense_posted' AND prosrc LIKE '%SELF_APPROVAL%'), 'body');
  END IF;
END $$;
SELECT pg_temp.add(2, '231000 سياسة المصروف = admin/accountant/expenses.approve', (SELECT count(*)=1 FROM pg_proc WHERE proname='approve_expense_posted'
   AND prosrc LIKE '%has_role(auth.uid(), ''admin''%' AND prosrc LIKE '%has_role(auth.uid(), ''accountant''%' AND prosrc LIKE '%expenses.approve%'), 'body');
SELECT pg_temp.add(2, '231000 record_payment_posted = check_section_permission(payments,create)', (SELECT count(*)=1 FROM pg_proc WHERE proname='record_payment_posted'
   AND prosrc LIKE '%check_section_permission(auth.uid(), ''payments'', ''create'')%'), 'body');
SELECT pg_temp.add(2, '231000 grants = authenticated only', pg_temp.gr('approve_expense_posted', true, false) AND pg_temp.gr('record_payment_posted', true, false),
   pg_temp.grd('approve_expense_posted') || ' | ' || pg_temp.grd('record_payment_posted'));

-- ===== المرحلة 232000 =====
-- جسم 232000 بيتغيّر في 233000؛ لو القاعدة عدّت 233000 الفحص يطلع SKIPPED
CREATE OR REPLACE FUNCTION pg_temp.add11() RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_md5 text;
BEGIN
  SELECT md5(prosrc) INTO v_md5 FROM pg_proc WHERE proname='create_payment_posted';
  IF v_md5 = '602b6c8f85615837a47031ad24b00f6c' THEN
    PERFORM pg_temp.add(3, '232000 create_payment_posted body 7d290d8b/3938', true, pg_temp.fpd('create_payment_posted'));
  ELSIF v_md5 = 'c2d0d212a5107956583fb99228ccb258' THEN
    INSERT INTO _r (stage, check_name, status, detail) VALUES ('PAST', '232000 create_payment_posted body', 'SKIPPED', 'القاعدة عدّت 233000 فأعادت تعريف الدالة — راجع فحص 233000');
  ELSE
    PERFORM pg_temp.add(3, '232000 create_payment_posted body 7d290d8b/3938', false, pg_temp.fpd('create_payment_posted'));
  END IF;
END $$;
SELECT pg_temp.add11();
SELECT pg_temp.add(3, '232000 create_payment_posted = check_section_permission(payments,create)', (SELECT count(*)=1 FROM pg_proc WHERE proname='create_payment_posted'
   AND prosrc LIKE '%check_section_permission(auth.uid(), ''payments'', ''create'')%'), 'body');
-- فحص بنيوي متسامح مع التعليقات: نشيل تعليقات SQL من الجسم قبل المطابقة.
-- (الفحص السلوكي الحقيقي — مستخدم عنده payments/create يعدّي ومالوش يترفض — في جدول القياس بالتقرير،
--  ومحتاج مستخدمين حقيقيين مش ممكنين جوه سكربت تحقق.)
CREATE OR REPLACE FUNCTION pg_temp.nocomment(_name text) RETURNS text LANGUAGE sql AS $$
  SELECT regexp_replace(COALESCE((SELECT prosrc FROM pg_proc WHERE proname = _name), ''), '--[^\n]*', '', 'g'); $$;
SELECT pg_temp.add(3, '232000 الشرط الفعلي = check_section_permission(payments,create) بعد شيل التعليقات',
  (SELECT pg_temp.nocomment('create_payment_posted') LIKE '%check_section_permission(auth.uid(), ''payments'', ''create'')%'),
  'بعد شيل التعليقات');
SELECT pg_temp.add(3, '232000 مفيش استدعاء فعلي لـcheck_permission_item(payments.record) بعد شيل التعليقات',
  (SELECT pg_temp.nocomment('create_payment_posted') NOT LIKE '%check_permission_item(''payments.record'')%'),
  'بعد شيل التعليقات');
SELECT pg_temp.add(3, '232000 grants = authenticated only', pg_temp.gr('create_payment_posted', true, false), pg_temp.grd('create_payment_posted'));

-- ===== المرحلة 233000 ===== (جسم 233000 نفسه — مش «الحالة النهائية»؛ النهائي هو 236000)
SELECT pg_temp.add(4, '233000 create_payment_posted body c2d0d212/4095 (بعد إعادة التعريف)', pg_temp.fp('create_payment_posted',4095,'c2d0d212a5107956583fb99228ccb258'), pg_temp.fpd('create_payment_posted'), true);
SELECT pg_temp.add(4, '233000 settle_invoices_atomic body ba626d37/5209', pg_temp.fp('settle_invoices_atomic',5209,'ba626d37178f425e67bb1a95e0eb70e5'), pg_temp.fpd('settle_invoices_atomic'), true);
SELECT pg_temp.add(4, '233000 _payment_row_and_journal body 7ac98fbf/2331', pg_temp.fp('_payment_row_and_journal',2331,'7ac98fbfdf4616b1d73f096ba3724c56'), pg_temp.fpd('_payment_row_and_journal'), true);
SELECT pg_temp.add(4, '233000 sync_payment_cash_movement body 7f175ddc/1380 (فحص الخزنة — بلا ON CONFLICT؛ الـON CONFLICT بييجي في 236000)', pg_temp.fp('sync_payment_cash_movement',1380,'7f175ddcdf57306ad52d604a41adef0a'), pg_temp.fpd('sync_payment_cash_movement'), true);
SELECT pg_temp.add(4, '233000 trg_sync_payment_cash_movement موجود (INSERT+DELETE)', (SELECT count(*)=1 FROM pg_trigger WHERE tgrelid='public.payments'::regclass AND tgname='trg_sync_payment_cash_movement' AND NOT tgisinternal AND (tgtype & 4)=4 AND (tgtype & 8)=8), 'trigger');
SELECT pg_temp.add(4, '233000 post_document_atomic مبقاش ممنوح لـauthenticated (الثغرة اتقفلت)', pg_temp.gr('post_document_atomic', false, true), pg_temp.grd('post_document_atomic'));
SELECT pg_temp.add(4, '233000 settle + helper + trigger fn منحهم صح', pg_temp.gr('settle_invoices_atomic', true, false)
   AND pg_temp.gr('_payment_row_and_journal', false, false) AND pg_temp.gr('sync_payment_cash_movement', false, false),
   pg_temp.grd('settle_invoices_atomic') || ' | ' || pg_temp.grd('_payment_row_and_journal'));

SELECT pg_temp.add(4, '233000 _assert_cash_register body 02c0cfbc/601', pg_temp.fp('_assert_cash_register',601,'02c0cfbc3344931326ada1a678f92010'), pg_temp.fpd('_assert_cash_register'), true);
SELECT pg_temp.add(4, '233000 prevent_posted_payment_mutation بيقفل الخزنة وبياخد شركة الدفعة (25bb3a32/920) — جسم مرحلته مش جسم 234000 ولا 236000', pg_temp.fp('prevent_posted_payment_mutation',920,'25bb3a32b72bce254b746a65554018b1'), pg_temp.fpd('prevent_posted_payment_mutation'), true);
SELECT pg_temp.add(6, '236000 التريجر idempotent عبر ON CONFLICT على القيد الفريد (مش فحص وجود)', (SELECT count(*)=1 FROM pg_proc WHERE proname='sync_payment_cash_movement' AND prosrc LIKE '%ON CONFLICT%DO NOTHING%'), 'body');
SELECT pg_temp.add(4, '233000 التريجر للنقدي بس (payment_method <> cash يرجع)', (SELECT count(*)=1 FROM pg_proc WHERE proname='sync_payment_cash_movement' AND prosrc LIKE '%NEW.payment_method <> ''cash''%'), 'body');
SELECT pg_temp.add(4, '233000 الدالتين بيتحققوا من الخزنة (_assert_cash_register)', (SELECT count(*)=2 FROM pg_proc WHERE proname IN ('create_payment_posted','settle_invoices_atomic') AND prosrc LIKE '%_assert_cash_register%'), 'body');

SELECT pg_temp.add(6, '236000 uq_cash_tx_payment_ref (partial unique on reference_type,reference_id)', EXISTS (SELECT 1 FROM pg_indexes WHERE indexname='uq_cash_tx_payment_ref' AND indexdef LIKE '%UNIQUE%' AND indexdef LIKE '%payment%'), 'index');
SELECT pg_temp.add(6, '236000 التريجر بيكتب ON CONFLICT DO NOTHING', (SELECT count(*)=1 FROM pg_proc WHERE proname='sync_payment_cash_movement' AND prosrc LIKE '%ON CONFLICT%DO NOTHING%'), 'body');
SELECT pg_temp.add(4, '233000 التريجر بيرفض الخزنة غير الموجودة (REGISTER_NOT_FOUND)', (SELECT count(*)=1 FROM pg_proc WHERE proname='sync_payment_cash_movement' AND prosrc LIKE '%REGISTER_NOT_FOUND%'), 'body', true);
SELECT pg_temp.add(6, '236000 التريجر بيتحقق من شركة الخزنة ونشاطها (REGISTER_TENANT_MISMATCH + REGISTER_INACTIVE)', (SELECT count(*)=1 FROM pg_proc WHERE proname='sync_payment_cash_movement' AND prosrc LIKE '%REGISTER_TENANT_MISMATCH%' AND prosrc LIKE '%REGISTER_INACTIVE%'), 'body', true);
SELECT pg_temp.add(5, '234000 سياسة منع الإدخال المباشر على payments', EXISTS (SELECT 1 FROM pg_policies WHERE policyname='zzz_no_direct_payment_insert' AND permissive='RESTRICTIVE'), 'policy');
SELECT pg_temp.add(5, '234000 سياسة منع الإدخال المباشر على cash_transactions', EXISTS (SELECT 1 FROM pg_policies WHERE policyname='zzz_no_direct_cash_tx_insert' AND permissive='RESTRICTIVE'), 'policy');
SELECT pg_temp.add(5, '234000 تريجرات المصروف (INVOKER)', (SELECT count(*) FROM pg_proc WHERE proname IN ('force_client_expense_pending','block_client_expense_status_change') AND NOT prosecdef)=2, 'triggers');
SELECT pg_temp.add(5, '234000 _has_posted_journal بشركة صريحة', (SELECT count(*)=1 FROM pg_proc WHERE proname='_has_posted_journal' AND pronargs=3 AND prosrc LIKE '%_tenant_id%'), 'signature');

SELECT pg_temp.add(5, '234000 trg_prevent_posted_payment_mutation مربوط ومفعّل (BEFORE UPDATE OR DELETE)',
  EXISTS (SELECT 1 FROM pg_trigger t WHERE t.tgrelid='public.payments'::regclass AND NOT t.tgisinternal
          AND t.tgname='trg_prevent_posted_payment_mutation' AND t.tgenabled='O' AND (t.tgtype & 2)=2 AND (t.tgtype & 16)=16), 'trigger');

-- ===== المرحلة 261200 ===== حزمة اعتماد/رفض المصروفات (20261226120000 + 20261226121000)
-- بتتضاف بس لما المرحلة تكون 261200، عشان صفوف المراحل القديمة تفضل زي ما هي بالحرف.
-- أي تعديل في جسم دالة في الحزمة لازم يحدّث البصمة هنا، وإلا الفحص هيفشل — وده المقصود.
CREATE OR REPLACE FUNCTION pg_temp.probe_callable(_fn text) RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN
  IF _fn = 'reject_expense_posted' THEN
    PERFORM public.reject_expense_posted('00000000-0000-0000-0000-0000000000ff', 'probe');
  ELSE
    PERFORM public.approve_expense_posted('00000000-0000-0000-0000-0000000000ff');
  END IF;
  RETURN false;
EXCEPTION WHEN others THEN
  RETURN SQLERRM LIKE 'EXPENSE_NOT_FOUND%' OR SQLERRM LIKE 'SERVICE_ROLE_ONLY%';
END $$;

DO $$
BEGIN
  IF current_setting('app.stage') = '261200' THEN
    PERFORM pg_temp.add(7, '261200 approve_expense_posted body 8223b17e/3487', pg_temp.fp('approve_expense_posted',3487,'8223b17ea98b289c50aed762abadaba8'), pg_temp.fpd('approve_expense_posted'), true);
    PERFORM pg_temp.add(7, '261200 reject_expense_posted body d5464124/3382', pg_temp.fp('reject_expense_posted',3382,'d5464124eb37ee2387985d4d3f92cb35'), pg_temp.fpd('reject_expense_posted'), true);
    PERFORM pg_temp.add(7, '261200 approve بيكتب صف expense_self_approved', (SELECT count(*)=1 FROM pg_proc WHERE proname='approve_expense_posted' AND prosrc LIKE '%expense_self_approved%'), 'body');
    PERFORM pg_temp.add(7, '261200 reject بيكتب صف expense_rejected', (SELECT count(*)=1 FROM pg_proc WHERE proname='reject_expense_posted' AND prosrc LIKE '%expense_rejected%'), 'body');
    PERFORM pg_temp.add(7, '261200 reject بيحتفظ ببوابة SELF_APPROVAL (الرفض الذاتي مش اتغيّر)', (SELECT count(*)=1 FROM pg_proc WHERE proname='reject_expense_posted' AND prosrc LIKE '%SELF_APPROVAL%'), 'body');
    PERFORM pg_temp.add(7, '261200 approve فيه شرط هوية SERVICE_ROLE_ONLY', (SELECT count(*)=1 FROM pg_proc WHERE proname='approve_expense_posted' AND prosrc LIKE '%SERVICE_ROLE_ONLY%'), 'body');
    PERFORM pg_temp.add(7, '261200 reject فيه شرط هوية SERVICE_ROLE_ONLY', (SELECT count(*)=1 FROM pg_proc WHERE proname='reject_expense_posted' AND prosrc LIKE '%SERVICE_ROLE_ONLY%'), 'body');
    PERFORM pg_temp.add(7, '261200 منح approve = authenticated فقط', pg_temp.gr('approve_expense_posted', true, false), pg_temp.grd('approve_expense_posted'));
    PERFORM pg_temp.add(7, '261200 منح reject = authenticated فقط', pg_temp.gr('reject_expense_posted', true, false), pg_temp.grd('reject_expense_posted'));
    PERFORM pg_temp.add(7, '261200 سلوك: approve قابل للنداء وبيرفض مستندًا غير موجود', pg_temp.probe_callable('approve_expense_posted'), 'probe');
    PERFORM pg_temp.add(7, '261200 سلوك: reject قابل للنداء وبيرفض مستندًا غير موجود', pg_temp.probe_callable('reject_expense_posted'), 'probe');
  END IF;
END $$;

SELECT n, status, check_name, detail FROM _r ORDER BY n;
SELECT 'STAGE ' || :'stage' || ': ' || count(*) FILTER (WHERE status='PASS') || ' PASS / '
    || count(*) FILTER (WHERE status='FAIL') || ' FAIL / ' || count(*) FILTER (WHERE status='SKIPPED') || ' SKIPPED' AS verdict
FROM _r;
DO $$ DECLARE v int; v_run int; BEGIN
  -- (v41) صفر فحص منفّذ = فشل، مش نجاح
  SELECT count(*) INTO v_run FROM _r WHERE status IN ('PASS','FAIL');
  IF v_run = 0 THEN
    RAISE EXCEPTION 'STAGE VERIFY FAILED: صفر فحص منفّذ للمرحلة % — النتيجة دي مش نجاح', current_setting('app.stage');
  END IF;
  SELECT count(*) INTO v FROM _r WHERE status='FAIL';
  IF v > 0 THEN RAISE EXCEPTION 'STAGE VERIFY FAILED: % check(s)', v; END IF;
  RAISE NOTICE 'STAGE_VERIFY|OK|% فحص منفّذ من % صف (الباقي SKIPPED لمرحلة لاحقة)', v_run, (SELECT count(*) FROM _r);
END $$;
COMMIT;
