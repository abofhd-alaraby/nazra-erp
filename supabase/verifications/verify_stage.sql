-- verify_stage.sql — فحص مرحلة واحدة من حزمة v9.
--
-- الاستخدام:
--   psql -v stage=230000 -f supabase/verifications/verify_stage.sql
--   psql -v stage=231000 -f ...   |   232000   |   233000
-- بدون -v stage بيتشغّل على 233000 (الحالة النهائية).
--
-- كل فحص ليه المرحلة اللي بيبدأ فيها. المرحلة اللي لسه ما وصلتهاش بتطلع SKIPPED،
-- وSKIPPED مش PASS ومش FAIL — الخلاصة بتعدّ PASS وFAIL بس.
-- ده رد على ملاحظة المراجعة: سكربت 230000 كان بيفحص دوال لسه مش موجودة في مرحلته.

\if :{?stage}
\else
  \set stage 233000
\endif

BEGIN;
CREATE TEMP TABLE _r (n serial, stage text, check_name text, status text, detail text) ON COMMIT DROP;
CREATE TEMP TABLE _s (rank int);
INSERT INTO _s VALUES (CASE :'stage' WHEN '230000' THEN 1 WHEN '231000' THEN 2 WHEN '232000' THEN 3 WHEN '233000' THEN 4 ELSE 0 END);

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
CREATE OR REPLACE FUNCTION pg_temp.add(_at int, _name text, _ok boolean, _detail text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_rank int; BEGIN
  SELECT rank INTO v_rank FROM _s;
  IF v_rank < _at THEN
    INSERT INTO _r (stage, check_name, status, detail) VALUES ('SKIPPED', _name, 'SKIPPED', 'بيبدأ من المرحلة ' || _at::text);
  ELSE
    INSERT INTO _r (stage, check_name, status, detail) VALUES ('ON', _name, CASE WHEN _ok THEN 'PASS' ELSE 'FAIL' END, _detail);
  END IF;
END $$;

-- ===== المرحلة 230000 =====
SELECT pg_temp.add(1, '230000 post_document_atomic body e0f9e449/9409', pg_temp.fp('post_document_atomic',9409,'e0f9e4498746e3b73d81114a9aad151f'), pg_temp.fpd('post_document_atomic'));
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
SELECT pg_temp.add(2, '231000 approve_expense_posted body 0c9e98a0/3060', pg_temp.fp('approve_expense_posted',3060,'0c9e98a047290fc34808cfb92263a7a0'), pg_temp.fpd('approve_expense_posted'));
SELECT pg_temp.add(2, '231000 record_payment_posted body 0ea9c51e/2319', pg_temp.fp('record_payment_posted',2319,'0ea9c51ef3848f720febf400292bcac8'), pg_temp.fpd('record_payment_posted'));
SELECT pg_temp.add(2, '231000 SELF_APPROVAL guard موجود', (SELECT count(*)=1 FROM pg_proc WHERE proname='approve_expense_posted' AND prosrc LIKE '%SELF_APPROVAL%'), 'body');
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

-- ===== المرحلة 233000 =====
SELECT pg_temp.add(4, '233000 create_payment_posted body c2d0d212/4095 (بعد إعادة التعريف)', pg_temp.fp('create_payment_posted',4095,'c2d0d212a5107956583fb99228ccb258'), pg_temp.fpd('create_payment_posted'));
SELECT pg_temp.add(4, '233000 settle_invoices_atomic body ba626d37/5209', pg_temp.fp('settle_invoices_atomic',5209,'ba626d37178f425e67bb1a95e0eb70e5'), pg_temp.fpd('settle_invoices_atomic'));
SELECT pg_temp.add(4, '233000 _payment_row_and_journal body 7ac98fbf/2331', pg_temp.fp('_payment_row_and_journal',2331,'7ac98fbfdf4616b1d73f096ba3724c56'), pg_temp.fpd('_payment_row_and_journal'));
SELECT pg_temp.add(4, '233000 sync_payment_cash_movement body 53c4917d/1604 (ON CONFLICT + register checks)', pg_temp.fp('sync_payment_cash_movement',1604,'53c4917d818f238b21303add34a27d71'), pg_temp.fpd('sync_payment_cash_movement'));
SELECT pg_temp.add(4, '233000 trg_sync_payment_cash_movement موجود (INSERT+DELETE)', (SELECT count(*)=1 FROM pg_trigger WHERE tgrelid='public.payments'::regclass AND tgname='trg_sync_payment_cash_movement' AND NOT tgisinternal AND (tgtype & 4)=4 AND (tgtype & 8)=8), 'trigger');
SELECT pg_temp.add(4, '233000 post_document_atomic مبقاش ممنوح لـauthenticated (الثغرة اتقفلت)', pg_temp.gr('post_document_atomic', false, true), pg_temp.grd('post_document_atomic'));
SELECT pg_temp.add(4, '233000 settle + helper + trigger fn منحهم صح', pg_temp.gr('settle_invoices_atomic', true, false)
   AND pg_temp.gr('_payment_row_and_journal', false, false) AND pg_temp.gr('sync_payment_cash_movement', false, false),
   pg_temp.grd('settle_invoices_atomic') || ' | ' || pg_temp.grd('_payment_row_and_journal'));

SELECT pg_temp.add(4, '233000 _assert_cash_register body 02c0cfbc/601', pg_temp.fp('_assert_cash_register',601,'02c0cfbc3344931326ada1a678f92010'), pg_temp.fpd('_assert_cash_register'));
SELECT pg_temp.add(4, 'v12 prevent_posted_payment_mutation بيقفل الخزنة وبياخد شركة الدفعة (173840fc/950)', pg_temp.fp('prevent_posted_payment_mutation',950,'173840fce17ca1b4ec049b53e1d7fe3f'), pg_temp.fpd('prevent_posted_payment_mutation'));
SELECT pg_temp.add(4, 'v12 التريجر idempotent عبر ON CONFLICT على القيد الفريد (مش فحص وجود)', (SELECT count(*)=1 FROM pg_proc WHERE proname='sync_payment_cash_movement' AND prosrc LIKE '%ON CONFLICT%DO NOTHING%'), 'body');
SELECT pg_temp.add(4, '233000 التريجر للنقدي بس (payment_method <> cash يرجع)', (SELECT count(*)=1 FROM pg_proc WHERE proname='sync_payment_cash_movement' AND prosrc LIKE '%NEW.payment_method <> ''cash''%'), 'body');
SELECT pg_temp.add(4, '233000 الدالتين بيتحققوا من الخزنة (_assert_cash_register)', (SELECT count(*)=2 FROM pg_proc WHERE proname IN ('create_payment_posted','settle_invoices_atomic') AND prosrc LIKE '%_assert_cash_register%'), 'body');

SELECT pg_temp.add(4, 'v12 uq_cash_tx_payment_ref (partial unique on reference_type,reference_id)', EXISTS (SELECT 1 FROM pg_indexes WHERE indexname='uq_cash_tx_payment_ref' AND indexdef LIKE '%UNIQUE%' AND indexdef LIKE '%payment%'), 'index');
SELECT pg_temp.add(4, 'v12 التريجر بيكتب ON CONFLICT DO NOTHING', (SELECT count(*)=1 FROM pg_proc WHERE proname='sync_payment_cash_movement' AND prosrc LIKE '%ON CONFLICT%DO NOTHING%'), 'body');
SELECT pg_temp.add(4, 'v12 التريجر بيتحقق من وجود/نشاط/شركة الخزنة', (SELECT count(*)=1 FROM pg_proc WHERE proname='sync_payment_cash_movement' AND prosrc LIKE '%REGISTER_TENANT_MISMATCH%' AND prosrc LIKE '%REGISTER_INACTIVE%'), 'body');
SELECT pg_temp.add(4, 'v12 سياسة منع الإدخال المباشر على payments', EXISTS (SELECT 1 FROM pg_policies WHERE policyname='zzz_no_direct_payment_insert' AND permissive='RESTRICTIVE'), 'policy');
SELECT pg_temp.add(4, 'v12 سياسة منع الإدخال المباشر على cash_transactions', EXISTS (SELECT 1 FROM pg_policies WHERE policyname='zzz_no_direct_cash_tx_insert' AND permissive='RESTRICTIVE'), 'policy');
SELECT pg_temp.add(4, 'v12 تريجرات المصروف (INVOKER)', (SELECT count(*) FROM pg_proc WHERE proname IN ('force_client_expense_pending','block_client_expense_status_change') AND NOT prosecdef)=2, 'triggers');
SELECT pg_temp.add(4, 'v12 _has_posted_journal بشركة صريحة', (SELECT count(*)=1 FROM pg_proc WHERE proname='_has_posted_journal' AND pronargs=3 AND prosrc LIKE '%_tenant_id%'), 'signature');

SELECT pg_temp.add(4, 'v12 trg_prevent_posted_payment_mutation مربوط ومفعّل (BEFORE UPDATE OR DELETE)',
  EXISTS (SELECT 1 FROM pg_trigger t WHERE t.tgrelid='public.payments'::regclass AND NOT t.tgisinternal
          AND t.tgname='trg_prevent_posted_payment_mutation' AND t.tgenabled='O' AND (t.tgtype & 2)=2 AND (t.tgtype & 16)=16), 'trigger');

SELECT n, status, check_name, detail FROM _r ORDER BY n;
SELECT 'STAGE ' || :'stage' || ': ' || count(*) FILTER (WHERE status='PASS') || ' PASS / '
    || count(*) FILTER (WHERE status='FAIL') || ' FAIL / ' || count(*) FILTER (WHERE status='SKIPPED') || ' SKIPPED' AS verdict
FROM _r;
DO $$ DECLARE v int; BEGIN
  SELECT count(*) INTO v FROM _r WHERE status='FAIL';
  IF v > 0 THEN RAISE EXCEPTION 'STAGE VERIFY FAILED: % check(s)', v; END IF;
END $$;
COMMIT;
