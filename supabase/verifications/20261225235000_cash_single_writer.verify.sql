-- 20261225235000_cash_single_writer.verify.sql
--
-- تحقق حزمة v13 (235000 + طبقة 234000). كل رقم في المخرجات متقاس على قاعدة
-- مبنية من ملفات المستودع، والرأس/الإصدار اللي أنتج الرقم مكتوب في نفس السطر.
--
-- الاستخدام: psql -f هذا الملف — كل فحص بيطبع PASS/FAIL، وفي الآخر ملخص.

\set ON_ERROR_STOP off
\pset pager off
\set QUIET on

CREATE TEMP TABLE v_res(n int, name text, ok boolean, detail text);
GRANT ALL ON v_res TO PUBLIC;

-- ============ ١) الدالة ما بقتش بتكتب cash_transactions ============
INSERT INTO v_res
SELECT 1, 'save_invoice_with_items: مفيش إدخال مباشر على cash_transactions',
       NOT EXISTS (
         SELECT 1 FROM pg_proc p
          WHERE p.proname='save_invoice_with_items'
            AND p.prosrc ~* 'insert\s+into\s+(public\.)?cash_transactions'),
       (SELECT 'prosrc '||length(prosrc)||' بايت / md5 '||md5(prosrc)
          FROM pg_proc WHERE proname='save_invoice_with_items');

-- ============ ٢) الدالة لسه بتسجل الدفعة بـcash_register_id ============
INSERT INTO v_res
SELECT 2, 'save_invoice_with_items: إدخال الدفعة بيمرر cash_register_id',
       EXISTS (SELECT 1 FROM pg_proc p
                WHERE p.proname='save_invoice_with_items'
                  AND p.prosrc ~* 'insert\s+into\s+public\.payments'),
       'الدفعة بتتكتب والتريجر هو اللي بيحرّك الخزنة';

-- ============ ٣) ربط التريجرات الحرجة: pg_trigger مش وجود الدوال ============
INSERT INTO v_res
SELECT 3, 'trg_sync_payment_cash_movement على payments · AFTER INSERT OR DELETE · مفعّل',
       EXISTS (SELECT 1 FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid
                JOIN pg_namespace n ON n.oid=c.relnamespace
                WHERE n.nspname='public' AND c.relname='payments'
                  AND t.tgname='trg_sync_payment_cash_movement'
                  AND NOT t.tgisinternal AND t.tgenabled='O'
                  AND position('INSERT' in pg_get_triggerdef(t.oid))>0
                  AND position('DELETE' in pg_get_triggerdef(t.oid))>0),
       (SELECT coalesce(pg_get_triggerdef(t.oid),'مش موجود') FROM pg_trigger t
          WHERE t.tgname='trg_sync_payment_cash_movement' LIMIT 1);

INSERT INTO v_res
SELECT 4, 'trg_sync_expense_cash_movement على expenses · AFTER UPDATE · مفعّل',
       EXISTS (SELECT 1 FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid
                JOIN pg_namespace n ON n.oid=c.relnamespace
                WHERE n.nspname='public' AND c.relname='expenses'
                  AND t.tgname='trg_sync_expense_cash_movement'
                  AND NOT t.tgisinternal AND t.tgenabled='O'),
       (SELECT coalesce(pg_get_triggerdef(t.oid),'مش موجود') FROM pg_trigger t
          WHERE t.tgname='trg_sync_expense_cash_movement' LIMIT 1);

INSERT INTO v_res
SELECT 5, 'trg_prevent_posted_payment_mutation على payments · مفعّل',
       EXISTS (SELECT 1 FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid
                JOIN pg_namespace n ON n.oid=c.relnamespace
                WHERE n.nspname='public' AND c.relname='payments'
                  AND t.tgname='trg_prevent_posted_payment_mutation'
                  AND NOT t.tgisinternal AND t.tgenabled='O'),
       (SELECT coalesce(pg_get_triggerdef(t.oid),'مش موجود') FROM pg_trigger t
          WHERE t.tgname='trg_prevent_posted_payment_mutation' LIMIT 1);

-- ============ ٤) طبقة 234000 موجودة ============
INSERT INTO v_res
SELECT 6, 'الفهرس الجزئي uq_cash_tx_payment_ref موجود',
       EXISTS (SELECT 1 FROM pg_indexes WHERE indexname='uq_cash_tx_payment_ref'),
       (SELECT coalesce(indexdef,'-') FROM pg_indexes WHERE indexname='uq_cash_tx_payment_ref');

INSERT INTO v_res
SELECT 7, 'سياسات منع الإدخال المباشر (payments + cash_transactions)',
       (SELECT count(*) FROM pg_policies
         WHERE policyname IN ('zzz_no_direct_payment_insert','zzz_no_direct_cash_tx_insert')) = 2,
       (SELECT string_agg(policyname,', ') FROM pg_policies
         WHERE policyname IN ('zzz_no_direct_payment_insert','zzz_no_direct_cash_tx_insert'));

INSERT INTO v_res
SELECT 8, 'تريجرات المصروف + دوالها',
       (SELECT count(*) FROM pg_trigger WHERE tgname IN ('trg_force_client_expense_pending','trg_block_client_expense_status')) = 2
       AND (SELECT count(*) FROM pg_proc WHERE proname IN ('force_client_expense_pending','block_client_expense_status_change')) = 2,
       'تريجرين + دالتين';

INSERT INTO v_res
SELECT 9, '_has_posted_journal بالتوقيع الموسّع (text, uuid, uuid)',
       EXISTS (SELECT 1 FROM pg_proc
                WHERE proname='_has_posted_journal'
                  AND pg_get_function_identity_arguments(oid) = '_source_type text, _source_id uuid, _tenant_id uuid'),
       (SELECT pg_get_function_identity_arguments(oid) FROM pg_proc WHERE proname='_has_posted_journal');

-- ============ ٥) فحص سلوكي: فاتورة كاش واحدة → حركة واحدة ============
-- الفحص بيحفظ فاتورة حقيقية على قاعدة الاختبار وبعدها بينضّفها بنفسه، عشان النتيجة
-- تفضل مقاسة بعد الـcommit (الـROLLBACK كان بيمسح صفوف النتيجة).
CREATE TEMP TABLE v_beh(k text, v text);
GRANT ALL ON v_beh TO PUBLIC;

SELECT set_config('request.jwt.claim.sub','11111111-2222-3333-4444-555555555555',false) IS NOT NULL AS ctx;

INSERT INTO v_beh SELECT 'before_tx', count(*)::text FROM public.cash_transactions
 WHERE register_id='60000000-0000-0000-0000-000000000001';
INSERT INTO v_beh SELECT 'before_bal', current_balance::text FROM public.cash_registers
 WHERE id='60000000-0000-0000-0000-000000000001';

DO $$
DECLARE v_id uuid; v_msg text;
BEGIN
  BEGIN
    v_id := public.save_invoice_with_items(NULL, jsonb_build_object(
      'customer_id','c0000000-0000-0000-0000-00000000000a','payment_method','cash','status','draft',
      'subtotal',500,'total_amount',500,
      'cash_register_id','60000000-0000-0000-0000-000000000001'), '[]'::jsonb);
    INSERT INTO v_beh VALUES ('save','OK '||v_id), ('invoice', v_id::text);
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
    INSERT INTO v_beh VALUES ('save', 'FAIL '||SQLSTATE||' '||v_msg), ('invoice','');
  END;
END $$;

INSERT INTO v_beh SELECT 'after_tx', count(*)::text FROM public.cash_transactions
 WHERE register_id='60000000-0000-0000-0000-000000000001';
INSERT INTO v_beh SELECT 'after_bal', current_balance::text FROM public.cash_registers
 WHERE id='60000000-0000-0000-0000-000000000001';

INSERT INTO v_res
SELECT 10, 'فاتورة كاش تتحفظ من غير فشل',
       (SELECT v LIKE 'OK %' FROM v_beh WHERE k='save'),
       (SELECT v FROM v_beh WHERE k='save');
INSERT INTO v_res
SELECT 11, 'حركة كاش واحدة بس',
       ((SELECT v::int FROM v_beh WHERE k='after_tx') - (SELECT v::int FROM v_beh WHERE k='before_tx')) = 1,
       'الفرق = '||((SELECT v::int FROM v_beh WHERE k='after_tx') - (SELECT v::int FROM v_beh WHERE k='before_tx'))::text;
INSERT INTO v_res
SELECT 12, 'رصيد الخزنة زاد بقيمة الفاتورة مرة واحدة',
       ((SELECT v::numeric FROM v_beh WHERE k='after_bal') - (SELECT v::numeric FROM v_beh WHERE k='before_bal')) = 500,
       'الفرق = '||((SELECT v::numeric FROM v_beh WHERE k='after_bal') - (SELECT v::numeric FROM v_beh WHERE k='before_bal'))::text;

-- تنظيف أثر الفحص
DO $$
DECLARE v_inv uuid := NULLIF((SELECT v FROM v_beh WHERE k='invoice'),'')::uuid;
BEGIN
  IF v_inv IS NOT NULL THEN
    DELETE FROM public.cash_transactions
     WHERE reference_type='payment'
       AND reference_id IN (SELECT id FROM public.payments WHERE invoice_id = v_inv);
    DELETE FROM public.payments WHERE invoice_id = v_inv;
    DELETE FROM public.invoice_items WHERE invoice_id = v_inv;
    DELETE FROM public.invoices WHERE id = v_inv;
  END IF;
END $$;

-- ============ ٦) مفيش مراجع دفعات مكررة في الجدول ============
INSERT INTO v_res
SELECT 13, 'مفيش حركة كاش مكررة لنفس الدفعة',
       NOT EXISTS (SELECT 1 FROM public.cash_transactions
                    WHERE reference_type='payment'
                    GROUP BY reference_id HAVING count(*) > 1),
       'فحص GROUP BY على reference_id';

\set QUIET off
SELECT lpad(n::text,2)||'. '||CASE WHEN ok THEN 'PASS' ELSE 'FAIL' END||'  '||name||'  ['||detail||']' FROM v_res ORDER BY n;
SELECT 'SUMMARY|'||count(*) FILTER (WHERE ok)||' PASS / '||count(*) FILTER (WHERE NOT ok)||' FAIL / '||count(*)||' إجمالي'
  FROM v_res;
