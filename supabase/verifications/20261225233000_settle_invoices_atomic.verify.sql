-- 20261225233000_settle_invoices_atomic.verify.sql
--
-- فحوص ترحيل 20261225233000 (v8). كل فحص PASS أو FAIL، والخلاصة في الآخر وبتفشل السكربت
-- لو فيه FAIL واحد.
--
-- البصمات دي مقاسة بـlength(prosrc) + md5(prosrc) من قاعدة مبنية من ملفات الحزمة نفسها.
-- أي تعديل في جسم أي دالة في الحزمة لازم يحدّث القيمة هنا، وإلا الفحص هيفشل — وده المقصود.
--
-- الاستخدام: psql -v ON_ERROR_STOP=1 -f supabase/verifications/20261225233000_settle_invoices_atomic.verify.sql

BEGIN;

-- ---------------------------------------------------------------------------
-- Retirement gate (a mechanism, not a note).
-- Every check below asserts an exact v8 function body. This package
-- (20261226120000 / 20261226121000) and the v56 package change some of those bodies, so on a
-- healthy current database these checks fail falsely — and a verifier that cries wolf teaches
-- people to ignore it. The gate stops the run with one clear message instead.
-- Condition (exact): any function body this file asserts no longer matches its declared
-- length/md5. It does NOT fire when a function is missing: that is a real failure and the
-- checks below report it.
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM (VALUES
      ('post_document_atomic',9409,'e0f9e4498746e3b73d81114a9aad151f'),
      ('create_payment_posted',3706,'9d9305e23c0baf0346f13e16160cb5e4'),
      ('approve_expense_posted',3060,'0c9e98a047290fc34808cfb92263a7a0'),
      ('record_payment_posted',2319,'0ea9c51ef3848f720febf400292bcac8'),
      ('settle_invoices_atomic',4878,'a835f6350980512e5da9956444947e5b'),
      ('_payment_row_and_journal',2331,'7ac98fbfdf4616b1d73f096ba3724c56'),
      ('sync_payment_cash_movement',903,'5a9c9cacff7233039ef90264383172d7')
    ) AS e(fn, len, md5)
    JOIN pg_proc p ON p.proname = e.fn
    WHERE length(p.prosrc) <> e.len OR md5(p.prosrc) <> e.md5
  ) THEN
    RAISE EXCEPTION 'VERIFY RETIRED: this file asserts the v8 contract (exact function bodies from 20261225*). That contract ended at migration 20261226120000 and at least one asserted body no longer matches, so these checks would fail falsely on a healthy database. Run supabase/verifications/20261226120000_expense_approval.behaviour.verify.sql instead.';
  END IF;
END $$;


CREATE TEMP TABLE _v (n serial, check_name text, status text, detail text) ON COMMIT DROP;

-- دالة مساعدة: بصمة جسم دالة
CREATE OR REPLACE FUNCTION pg_temp.fp_ok(_name text, _len int, _md5 text) RETURNS boolean
LANGUAGE sql AS $$
  SELECT count(*) = 1 AND bool_and(length(p.prosrc) = _len) AND bool_and(md5(p.prosrc) = _md5)
  FROM pg_proc p WHERE p.proname = _name;
$$;
CREATE OR REPLACE FUNCTION pg_temp.fp_detail(_name text) RETURNS text
LANGUAGE sql AS $$
  SELECT COALESCE(string_agg(length(p.prosrc)::text || ' / ' || md5(p.prosrc), ','), 'not found')
  FROM pg_proc p WHERE p.proname = _name;
$$;
CREATE OR REPLACE FUNCTION pg_temp.grants_ok(_name text, _expect text[]) RETURNS boolean
LANGUAGE sql AS $$
  SELECT bool_and((r.rolname = ANY(_expect)) = has_function_privilege(r.rolname, p.oid, 'EXECUTE'))
  FROM pg_proc p CROSS JOIN (SELECT unnest(ARRAY['anon','authenticated','service_role']) AS rolname) r
  WHERE p.proname = _name;
$$;
CREATE OR REPLACE FUNCTION pg_temp.grants_detail(_name text) RETURNS text
LANGUAGE sql AS $$
  SELECT string_agg(r.rolname || '=' || has_function_privilege(r.rolname, p.oid, 'EXECUTE')::text, ' ' ORDER BY r.rolname)
  FROM pg_proc p CROSS JOIN (SELECT unnest(ARRAY['anon','authenticated','service_role']) AS rolname) r
  WHERE p.proname = _name;
$$;

-- 01–09: وجود الدوال وبصمات أجسامها
INSERT INTO _v (check_name, status, detail) SELECT '01 post_document_atomic body', CASE WHEN pg_temp.fp_ok('post_document_atomic',9409,'e0f9e4498746e3b73d81114a9aad151f') THEN 'PASS' ELSE 'FAIL' END, pg_temp.fp_detail('post_document_atomic');
INSERT INTO _v (check_name, status, detail) SELECT '02 create_payment_posted body', CASE WHEN pg_temp.fp_ok('create_payment_posted',3706,'9d9305e23c0baf0346f13e16160cb5e4') THEN 'PASS' ELSE 'FAIL' END, pg_temp.fp_detail('create_payment_posted');
INSERT INTO _v (check_name, status, detail) SELECT '03 approve_expense_posted body', CASE WHEN pg_temp.fp_ok('approve_expense_posted',3060,'0c9e98a047290fc34808cfb92263a7a0') THEN 'PASS' ELSE 'FAIL' END, pg_temp.fp_detail('approve_expense_posted');
INSERT INTO _v (check_name, status, detail) SELECT '04 record_payment_posted body', CASE WHEN pg_temp.fp_ok('record_payment_posted',2319,'0ea9c51ef3848f720febf400292bcac8') THEN 'PASS' ELSE 'FAIL' END, pg_temp.fp_detail('record_payment_posted');
INSERT INTO _v (check_name, status, detail) SELECT '05 settle_invoices_atomic body', CASE WHEN pg_temp.fp_ok('settle_invoices_atomic',4878,'a835f6350980512e5da9956444947e5b') THEN 'PASS' ELSE 'FAIL' END, pg_temp.fp_detail('settle_invoices_atomic');
INSERT INTO _v (check_name, status, detail) SELECT '06 _payment_row_and_journal body', CASE WHEN pg_temp.fp_ok('_payment_row_and_journal',2331,'7ac98fbfdf4616b1d73f096ba3724c56') THEN 'PASS' ELSE 'FAIL' END, pg_temp.fp_detail('_payment_row_and_journal');
INSERT INTO _v (check_name, status, detail) SELECT '07 sync_payment_cash_movement body', CASE WHEN pg_temp.fp_ok('sync_payment_cash_movement',903,'5a9c9cacff7233039ef90264383172d7') THEN 'PASS' ELSE 'FAIL' END, pg_temp.fp_detail('sync_payment_cash_movement');

-- 08: التوقيعات
INSERT INTO _v (check_name, status, detail)
SELECT '08 signatures: settle(jsonb)->jsonb, create(jsonb)->jsonb, approve(uuid)->uuid, helper 8 args',
  CASE WHEN count(*) = 4 THEN 'PASS' ELSE 'FAIL' END, count(*)::text || ' matched'
FROM pg_proc p WHERE
  (p.proname='settle_invoices_atomic' AND p.prorettype='jsonb'::regtype AND pg_get_function_identity_arguments(p.oid)='p_payload jsonb')
  OR (p.proname='create_payment_posted' AND p.prorettype='jsonb'::regtype AND pg_get_function_identity_arguments(p.oid)='p_payload jsonb')
  OR (p.proname='approve_expense_posted' AND p.prorettype='uuid'::regtype AND pg_get_function_identity_arguments(p.oid)='p_expense_id uuid')
  OR (p.proname='_payment_row_and_journal' AND pg_get_function_identity_arguments(p.oid)='p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid');

-- 09: كل الدوال SECURITY DEFINER + search_path
INSERT INTO _v (check_name, status, detail)
SELECT '09 SECURITY DEFINER + search_path on package functions',
  CASE WHEN count(*) = 7 AND bool_and(p.prosecdef) AND bool_and(COALESCE(array_to_string(p.proconfig,','),'') LIKE '%search_path=public%') THEN 'PASS' ELSE 'FAIL' END,
  count(*)::text || ' functions, definer=' || bool_and(p.prosecdef)::text
FROM pg_proc p WHERE p.proname IN ('post_document_atomic','create_payment_posted','approve_expense_posted','record_payment_posted','settle_invoices_atomic','_payment_row_and_journal','sync_payment_cash_movement');

-- 10–14: المنح (authenticated بس)
INSERT INTO _v (check_name, status, detail) SELECT '10 grants settle = authenticated only', CASE WHEN pg_temp.grants_ok('settle_invoices_atomic', ARRAY['authenticated']) THEN 'PASS' ELSE 'FAIL' END, pg_temp.grants_detail('settle_invoices_atomic');
INSERT INTO _v (check_name, status, detail) SELECT '11 grants create_payment_posted = authenticated only', CASE WHEN pg_temp.grants_ok('create_payment_posted', ARRAY['authenticated']) THEN 'PASS' ELSE 'FAIL' END, pg_temp.grants_detail('create_payment_posted');
INSERT INTO _v (check_name, status, detail) SELECT '12 grants approve_expense_posted = authenticated only', CASE WHEN pg_temp.grants_ok('approve_expense_posted', ARRAY['authenticated']) THEN 'PASS' ELSE 'FAIL' END, pg_temp.grants_detail('approve_expense_posted');
INSERT INTO _v (check_name, status, detail) SELECT '13 grants record_payment_posted = authenticated only', CASE WHEN pg_temp.grants_ok('record_payment_posted', ARRAY['authenticated']) THEN 'PASS' ELSE 'FAIL' END, pg_temp.grants_detail('record_payment_posted');
INSERT INTO _v (check_name, status, detail) SELECT '14 helper + trigger fn executable by nobody', CASE WHEN pg_temp.grants_ok('_payment_row_and_journal', ARRAY[]::text[]) AND pg_temp.grants_ok('sync_payment_cash_movement', ARRAY[]::text[]) THEN 'PASS' ELSE 'FAIL' END, pg_temp.grants_detail('_payment_row_and_journal') || ' | ' || pg_temp.grants_detail('sync_payment_cash_movement');

-- 15: الثغرة اتقفلت — authenticated مالوش EXECUTE على post_document_atomic
INSERT INTO _v (check_name, status, detail)
SELECT '15 post_document_atomic NOT executable by authenticated (bypass closed)',
  CASE WHEN NOT has_function_privilege('authenticated','public.post_document_atomic(text,text,uuid,jsonb)','EXECUTE')
        AND has_function_privilege('service_role','public.post_document_atomic(text,text,uuid,jsonb)','EXECUTE')
       THEN 'PASS' ELSE 'FAIL' END,
  'authenticated=' || has_function_privilege('authenticated','public.post_document_atomic(text,text,uuid,jsonb)','EXECUTE')::text
  || ' service_role=' || has_function_privilege('service_role','public.post_document_atomic(text,text,uuid,jsonb)','EXECUTE')::text;

-- 16: مفيش منح PUBLIC على أي دالة في الحزمة
INSERT INTO _v (check_name, status, detail)
SELECT '16 no PUBLIC EXECUTE on any package function',
  CASE WHEN COALESCE(sum(bad),0) = 0 THEN 'PASS' ELSE 'FAIL' END, COALESCE(sum(bad),0)::text || ' PUBLIC grants'
FROM (
  SELECT count(*) FILTER (WHERE a.grantee = 0) AS bad
  FROM pg_proc p, LATERAL aclexplode(COALESCE(p.proacl, acldefault('f', p.proowner))) a
  WHERE p.proname IN ('post_document_atomic','create_payment_posted','approve_expense_posted','record_payment_posted','settle_invoices_atomic','_payment_row_and_journal','sync_payment_cash_movement')
) s;

-- 17: trigger حركة الخزنة موجود على payments
INSERT INTO _v (check_name, status, detail)
SELECT '17 trg_sync_payment_cash_movement AFTER INSERT OR DELETE on payments',
  CASE WHEN count(*) = 1 AND bool_and((t.tgtype & 4) = 4) AND bool_and((t.tgtype & 8) = 8) THEN 'PASS' ELSE 'FAIL' END,
  COALESCE(string_agg(t.tgname, ','), 'missing')
FROM pg_trigger t WHERE t.tgrelid = 'public.payments'::regclass AND t.tgname = 'trg_sync_payment_cash_movement' AND NOT t.tgisinternal;

-- 18: المساعد مش منادى من أي دالة تانية غير الاتنين
INSERT INTO _v (check_name, status, detail)
SELECT '18 helper called only by settle + create_payment_posted',
  CASE WHEN count(*) = 2 THEN 'PASS' ELSE 'FAIL' END,
  COALESCE(string_agg(p.proname, ', ' ORDER BY p.proname), 'none') || ' (' || count(*) || ')'
FROM pg_proc p WHERE p.prosrc LIKE '%_payment_row_and_journal%' AND p.proname <> '_payment_row_and_journal';

-- 19: سياسة الصلاحية موحّدة — نفس شرط الـEdge
INSERT INTO _v (check_name, status, detail)
SELECT '19 payments policy = check_section_permission(...,payments,create)',
  CASE WHEN count(*) = 2 THEN 'PASS' ELSE 'FAIL' END, COALESCE(string_agg(p.proname, ', '), 'none')
FROM pg_proc p WHERE p.proname IN ('create_payment_posted','settle_invoices_atomic')
  AND p.prosrc LIKE '%check_section_permission(auth.uid(), ''payments'', ''create'')%';

-- 20: منع الاعتماد الذاتي للمصروف
INSERT INTO _v (check_name, status, detail)
SELECT '20 approve_expense_posted has SELF_APPROVAL guard',
  CASE WHEN count(*) = 1 THEN 'PASS' ELSE 'FAIL' END,
  CASE WHEN count(*) = 1 THEN 'found' ELSE 'missing' END
FROM pg_proc p WHERE p.proname='approve_expense_posted' AND p.prosrc LIKE '%SELF_APPROVAL%';

-- 21: المتبقي بتعبير النظام (total - paid_amount) مش مجموع دفعات
INSERT INTO _v (check_name, status, detail)
SELECT '21 due computed as total_amount - paid_amount',
  CASE WHEN count(*) = 2 THEN 'PASS' ELSE 'FAIL' END, COALESCE(string_agg(p.proname, ', '), 'none')
FROM pg_proc p WHERE p.proname IN ('create_payment_posted','settle_invoices_atomic')
  AND p.prosrc LIKE '%total_amount - v_invoice.paid_amount%' OR (p.proname='settle_invoices_atomic' AND p.prosrc LIKE '%total_amount - v_inv.paid_amount%');

-- 22: مفيش كتابة مباشرة على جداول الخزنة من دوال التسوية
INSERT INTO _v (check_name, status, detail)
SELECT '22 no direct cash_registers writes in settle/helper',
  CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END, COALESCE(string_agg(p.proname, ', '), 'none')
FROM pg_proc p WHERE p.proname IN ('settle_invoices_atomic','_payment_row_and_journal')
  AND p.prosrc LIKE '%UPDATE public.cash_registers%';

-- 23: قفل الفواتير بترتيب id
INSERT INTO _v (check_name, status, detail)
SELECT '23 settle locks invoices ORDER BY id',
  CASE WHEN count(*) = 1 THEN 'PASS' ELSE 'FAIL' END,
  CASE WHEN count(*) = 1 THEN 'found' ELSE 'missing' END
FROM pg_proc p WHERE p.proname='settle_invoices_atomic' AND p.prosrc LIKE '%ORDER BY i.id FOR UPDATE%';

-- 24: الترقيم من القاعدة
INSERT INTO _v (check_name, status, detail)
SELECT '24 payment_number left to DB trigger',
  CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END, COALESCE(string_agg(p.proname, ', '), 'none')
FROM pg_proc p WHERE p.proname IN ('settle_invoices_atomic','_payment_row_and_journal')
  AND p.prosrc ~* 'insert into public\.payments\s*\([^)]*payment_number';

-- 25: journal_date من تاريخ الدفعة
INSERT INTO _v (check_name, status, detail)
SELECT '25 helper passes journal_date = payment date',
  CASE WHEN count(*) = 1 THEN 'PASS' ELSE 'FAIL' END,
  CASE WHEN count(*) = 1 THEN 'found' ELSE 'missing' END
FROM pg_proc p WHERE p.proname='_payment_row_and_journal' AND p.prosrc LIKE '%''journal_date'', p_payment_date%';

-- 26: فهرس منع التكرار لسه موجود
INSERT INTO _v (check_name, status, detail)
SELECT '26 uq_dpl_source_event index present',
  CASE WHEN count(*) = 1 THEN 'PASS' ELSE 'FAIL' END,
  CASE WHEN count(*) = 1 THEN 'found' ELSE 'missing' END
FROM pg_indexes WHERE indexname = 'uq_dpl_source_event';

SELECT n, status, check_name, detail FROM _v ORDER BY n;
SELECT 'VERDICT: ' || count(*) FILTER (WHERE status='PASS') || ' PASS / ' || count(*) FILTER (WHERE status='FAIL') || ' FAIL' AS verdict FROM _v;

DO $$ DECLARE v_fail int; BEGIN
  SELECT count(*) INTO v_fail FROM _v WHERE status = 'FAIL';
  IF v_fail > 0 THEN RAISE EXCEPTION 'VERIFY FAILED: % check(s) failed', v_fail; END IF;
END $$;

COMMIT;
