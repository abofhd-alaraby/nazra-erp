-- 20261225234000_db_layer_guards.verify.sql — فحوص مرحلة v12.
--
-- الاستخدام: psql -v ON_ERROR_STOP=1 -f supabase/verifications/20261225234000_db_layer_guards.verify.sql
-- كل فحص PASS/FAIL، والخلاصة بتفشل لو فيه FAIL واحد.
-- الفحوص السلوكية (RLS فعليًا) محتاجة جلسة `authenticated` — بتتنفّذ في جدول القياس
-- في التقرير، والسكربت هنا بيفحص البنية والبصمات والسياسات.

BEGIN;
CREATE TEMP TABLE _v (n serial, check_name text, status text, detail text) ON COMMIT DROP;
CREATE OR REPLACE FUNCTION pg_temp.fp(_name text, _len int, _md5 text) RETURNS boolean LANGUAGE sql AS $$
  SELECT count(*) = 1 AND bool_and(length(p.prosrc) = _len) AND bool_and(md5(p.prosrc) = _md5)
  FROM pg_proc p WHERE p.proname = _name; $$;
CREATE OR REPLACE FUNCTION pg_temp.fpd(_name text) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg(length(p.prosrc)::text || ' / ' || md5(p.prosrc), ','), 'not found')
  FROM pg_proc p WHERE p.proname = _name; $$;
CREATE OR REPLACE FUNCTION pg_temp.add(_name text, _ok boolean, _detail text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN INSERT INTO _v (check_name, status, detail) VALUES (_name, CASE WHEN _ok THEN 'PASS' ELSE 'FAIL' END, _detail); END $$;

-- ١–٢: سياسات منع الإدخال المباشر
SELECT pg_temp.add('01 payments: restrictive no-direct-insert policy',
  EXISTS (SELECT 1 FROM pg_policies WHERE tablename='payments' AND policyname='zzz_no_direct_payment_insert'
          AND permissive='RESTRICTIVE' AND cmd='INSERT' AND with_check='false'),
  COALESCE((SELECT with_check FROM pg_policies WHERE policyname='zzz_no_direct_payment_insert'),'missing'));
SELECT pg_temp.add('02 cash_transactions: restrictive no-direct-insert policy',
  EXISTS (SELECT 1 FROM pg_policies WHERE tablename='cash_transactions' AND policyname='zzz_no_direct_cash_tx_insert'
          AND permissive='RESTRICTIVE' AND cmd='INSERT' AND with_check='false'),
  COALESCE((SELECT with_check FROM pg_policies WHERE policyname='zzz_no_direct_cash_tx_insert'),'missing'));

-- ٣–٤: تريجرات المصروف + إنها INVOKER مش DEFINER
SELECT pg_temp.add('03 expenses: force-pending trigger on INSERT + status-change trigger on UPDATE',
  (SELECT count(*) FROM pg_trigger WHERE tgrelid='public.expenses'::regclass AND NOT tgisinternal
     AND tgname IN ('trg_force_client_expense_pending','trg_block_client_expense_status')) = 2, 'triggers');
SELECT pg_temp.add('04 expense client-guard triggers are SECURITY INVOKER (current_user = caller)',
  (SELECT count(*) FROM pg_proc WHERE proname IN ('force_client_expense_pending','block_client_expense_status_change') AND NOT prosecdef) = 2,
  pg_temp.fpd('force_client_expense_pending') || ' | ' || pg_temp.fpd('block_client_expense_status_change'));

-- ٥–٧: بصمات أجسام الدوال
SELECT pg_temp.add('05 force_client_expense_pending body 24087d26/249', pg_temp.fp('force_client_expense_pending',249,'24087d26d446828fe5e9fce9384d8fa5'), pg_temp.fpd('force_client_expense_pending'));
SELECT pg_temp.add('06 block_client_expense_status_change body a25bda08/601', pg_temp.fp('block_client_expense_status_change',601,'a25bda0816585e9bc7fcd1a8fb3a4f0a'), pg_temp.fpd('block_client_expense_status_change'));
SELECT pg_temp.add('07 _has_posted_journal body 61f6b9c8/244 (tenant param)', pg_temp.fp('_has_posted_journal',244,'61f6b9c82e3a815ed8809ededcf2811a'), pg_temp.fpd('_has_posted_journal'));
SELECT pg_temp.add('08 prevent_posted_payment_mutation body 173840fc/950 (passes tenant)', pg_temp.fp('prevent_posted_payment_mutation',950,'173840fce17ca1b4ec049b53e1d7fe3f'), pg_temp.fpd('prevent_posted_payment_mutation'));

-- ٩: التوقيع الجديد ووجود نسخة واحدة بس
SELECT pg_temp.add('09 _has_posted_journal: exactly one signature (text,uuid,uuid default)',
  (SELECT count(*) FROM pg_proc WHERE proname='_has_posted_journal') = 1
  AND EXISTS (SELECT 1 FROM pg_proc WHERE proname='_has_posted_journal' AND pronargs=3),
  (SELECT string_agg(pronargs::text, ',') FROM pg_proc WHERE proname='_has_posted_journal'));

-- ١٠: القفل بيمرّر شركة الدفعة
SELECT pg_temp.add('10 posted-payment guard passes NEW.tenant_id',
  EXISTS (SELECT 1 FROM pg_proc WHERE proname='prevent_posted_payment_mutation' AND prosrc LIKE '%NEW.tenant_id%'), 'body');

-- ١١: الدوال اللي فوق ما اتلمستش في المرحلة دي
SELECT pg_temp.add('11 create_payment_posted body unchanged c2d0d212/4095', pg_temp.fp('create_payment_posted',4095,'c2d0d212a5107956583fb99228ccb258'), pg_temp.fpd('create_payment_posted'));
SELECT pg_temp.add('12 settle_invoices_atomic body unchanged ba626d37/5209', pg_temp.fp('settle_invoices_atomic',5209,'ba626d37178f425e67bb1a95e0eb70e5'), pg_temp.fpd('settle_invoices_atomic'));
SELECT pg_temp.add('13 sync_payment_cash_movement body 53c4917d/1604 (v12: ON CONFLICT + register checks)', pg_temp.fp('sync_payment_cash_movement',1604,'53c4917d818f238b21303add34a27d71'), pg_temp.fpd('sync_payment_cash_movement'));

-- ١٤: مفيش سياسة تانية بتفتح الإدخال على payments/cash_transactions
SELECT pg_temp.add('14 no other PERMISSIVE insert path for authenticated on payments',
  NOT EXISTS (SELECT 1 FROM pg_policies WHERE tablename='payments' AND cmd='INSERT' AND permissive='PERMISSIVE' AND 'authenticated' = any(roles) AND with_check IS NULL),
  'permissive insert policies with NULL check: ' || COALESCE((SELECT count(*)::text FROM pg_policies WHERE tablename='payments' AND cmd='INSERT' AND permissive='PERMISSIVE' AND 'authenticated'=any(roles) AND with_check IS NULL),'0'));

SELECT pg_temp.add('15 partial unique index uq_cash_tx_payment_ref exists',
  EXISTS (SELECT 1 FROM pg_indexes WHERE indexname='uq_cash_tx_payment_ref' AND indexdef LIKE '%UNIQUE%' AND indexdef LIKE '%payment%'),
  COALESCE((SELECT indexdef FROM pg_indexes WHERE indexname='uq_cash_tx_payment_ref'),'missing'));
SELECT pg_temp.add('16 trigger writes ON CONFLICT DO NOTHING',
  EXISTS (SELECT 1 FROM pg_proc WHERE proname='sync_payment_cash_movement' AND prosrc LIKE '%ON CONFLICT%DO NOTHING%'), 'body');
SELECT pg_temp.add('17 trigger validates register exists/active/tenant',
  EXISTS (SELECT 1 FROM pg_proc WHERE proname='sync_payment_cash_movement' AND prosrc LIKE '%REGISTER_TENANT_MISMATCH%' AND prosrc LIKE '%REGISTER_INACTIVE%'), 'body');

SELECT pg_temp.add('18 trg_prevent_posted_payment_mutation bound, enabled, BEFORE UPDATE OR DELETE, ROW',
  EXISTS (SELECT 1 FROM pg_trigger t WHERE t.tgrelid='public.payments'::regclass AND NOT t.tgisinternal
          AND t.tgname='trg_prevent_posted_payment_mutation' AND t.tgenabled='O'
          AND (t.tgtype & 2)=2 AND (t.tgtype & 16)=16 AND (t.tgtype & 8)=8 AND (t.tgtype & 1)=1
          AND t.tgfoid = 'public.prevent_posted_payment_mutation()'::regprocedure),
  COALESCE((SELECT t.tgname||' enabled='||t.tgenabled::text||' tgtype='||t.tgtype::text FROM pg_trigger t WHERE t.tgname='trg_prevent_posted_payment_mutation'),'missing'));
SELECT pg_temp.add('19 trg_sync_payment_cash_movement bound + enabled (INSERT OR DELETE)',
  EXISTS (SELECT 1 FROM pg_trigger t WHERE t.tgrelid='public.payments'::regclass AND NOT t.tgisinternal
          AND t.tgname='trg_sync_payment_cash_movement' AND t.tgenabled='O' AND (t.tgtype & 4)=4 AND (t.tgtype & 8)=8),
  COALESCE((SELECT t.tgname||' enabled='||t.tgenabled::text FROM pg_trigger t WHERE t.tgname='trg_sync_payment_cash_movement'),'missing'));

SELECT n, status, check_name, detail FROM _v ORDER BY n;
SELECT 'VERDICT: ' || count(*) FILTER (WHERE status='PASS') || ' PASS / ' || count(*) FILTER (WHERE status='FAIL') || ' FAIL' AS verdict FROM _v;
DO $$ DECLARE v int; BEGIN SELECT count(*) INTO v FROM _v WHERE status='FAIL';
  IF v > 0 THEN RAISE EXCEPTION 'V12 VERIFY FAILED: % check(s)', v; END IF; END $$;
COMMIT;
