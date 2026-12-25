-- 20261225236000_cash_single_writer.verify.catalog.sql
--
-- فحص كتالوج فقط — **بيقرأ ومش بيكتب ولا بيحذف أي صف**.
-- مفيش INSERT/UPDATE/DELETE على جداول الأعمال هنا. الاختبار السلوكي في ملف منفصل:
--   20261225236000_cash_single_writer.verify.behaviour.sql
--
-- كل سطر بيطلع PASS/FAIL + الدليل المقاس.

\pset pager off
\set QUIET on

WITH chk(n, name, ok, detail) AS (
  VALUES
  -- ١) الدالة ما بقتش بتكتب cash_transactions
  (1, 'save_invoice_with_items: مفيش إدخال مباشر على cash_transactions',
   (SELECT NOT (prosrc ~* 'insert\s+into\s+(public\.)?cash_transactions') FROM pg_proc WHERE proname='save_invoice_with_items'),
   (SELECT 'prosrc '||length(prosrc)||' بايت · md5 '||md5(prosrc) FROM pg_proc WHERE proname='save_invoice_with_items')),

  -- ٢) ولسه بتسجل الدفعة بـcash_register_id
  (2, 'save_invoice_with_items: إدخال الدفعة موجود (التريجر هو اللي بيحرّك الخزنة)',
   (SELECT prosrc ~* 'insert\s+into\s+public\.payments' FROM pg_proc WHERE proname='save_invoice_with_items'),
   'إدخال payments موجود'),

  -- ٣) التريجر: الجدول + الاسم + التفعيل
  (3, 'trg_sync_payment_cash_movement: موجود على payments · مفعّل · tgtype=13 (AFTER·INSERT·DELETE·ROW)',
   EXISTS (SELECT 1 FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace
            WHERE n.nspname='public' AND c.relname='payments' AND t.tgname='trg_sync_payment_cash_movement'
              AND NOT t.tgisinternal AND t.tgenabled='O' AND t.tgtype=13 AND t.tgconstraint=0),
   (SELECT coalesce('tgtype='||t.tgtype||' · enabled='||t.tgenabled::text||' · '||pg_get_triggerdef(t.oid),'مش موجود')
      FROM pg_trigger t WHERE t.tgname='trg_sync_payment_cash_movement')),

  -- ٤) التريجر: الدالة المرتبطة (tgfoid)
  (4, 'trg_sync_payment_cash_movement: الدالة المرتبطة = sync_payment_cash_movement',
   EXISTS (SELECT 1 FROM pg_trigger t JOIN pg_proc p ON p.oid=t.tgfoid
            WHERE t.tgname='trg_sync_payment_cash_movement' AND p.proname='sync_payment_cash_movement'),
   (SELECT coalesce('tgfoid → '||p.proname,'-') FROM pg_trigger t JOIN pg_proc p ON p.oid=t.tgfoid
     WHERE t.tgname='trg_sync_payment_cash_movement')),

  -- ٥) تريجر المصروف
  (5, 'trg_sync_expense_cash_movement: موجود على expenses · مفعّل · tgtype=17 (AFTER·UPDATE·ROW) · الدالة الصح',
   EXISTS (SELECT 1 FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_proc p ON p.oid=t.tgfoid
            WHERE c.relname='expenses' AND t.tgname='trg_sync_expense_cash_movement' AND NOT t.tgisinternal
              AND t.tgenabled='O' AND t.tgtype=17 AND p.proname='sync_expense_cash_movement'),
   (SELECT coalesce('tgtype='||t.tgtype||' · '||p.proname,'مش موجود')
      FROM pg_trigger t JOIN pg_proc p ON p.oid=t.tgfoid WHERE t.tgname='trg_sync_expense_cash_movement')),

  -- ٦) حارس الدفعة المرحّلة
  (6, 'trg_prevent_posted_payment_mutation: موجود على payments · مفعّل · tgtype=27 (BEFORE·UPDATE·DELETE·ROW)',
   EXISTS (SELECT 1 FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_proc p ON p.oid=t.tgfoid
            WHERE c.relname='payments' AND t.tgname='trg_prevent_posted_payment_mutation' AND NOT t.tgisinternal
              AND t.tgenabled='O' AND t.tgtype=27 AND p.proname='prevent_posted_payment_mutation'),
   (SELECT coalesce('tgtype='||t.tgtype||' · '||p.proname,'مش موجود')
      FROM pg_trigger t JOIN pg_proc p ON p.oid=t.tgfoid WHERE t.tgname='trg_prevent_posted_payment_mutation')),

  -- ٧) الفهرس الجزئي
  (7, 'الفهرس الجزئي uq_cash_tx_payment_ref موجود',
   EXISTS (SELECT 1 FROM pg_indexes WHERE indexname='uq_cash_tx_payment_ref'),
   (SELECT coalesce(indexdef,'-') FROM pg_indexes WHERE indexname='uq_cash_tx_payment_ref')),

  -- ٨) سياسات المنع
  (8, 'سياسات منع الإدخال المباشر على payments وcash_transactions',
   (SELECT count(*)=2 FROM pg_policies WHERE policyname IN ('zzz_no_direct_payment_insert','zzz_no_direct_cash_tx_insert')),
   (SELECT string_agg(policyname,', ') FROM pg_policies WHERE policyname IN ('zzz_no_direct_payment_insert','zzz_no_direct_cash_tx_insert'))),

  -- ٩) تريجرات ودوال المصروف
  (9, 'تريجرات المصروف + دوالها موجودة',
   (SELECT count(*)=2 FROM pg_trigger WHERE tgname IN ('trg_force_client_expense_pending','trg_block_client_expense_status'))
   AND (SELECT count(*)=2 FROM pg_proc WHERE proname IN ('force_client_expense_pending','block_client_expense_status_change')),
   'تريجرين + دالتين'),

  -- ١٠) _has_posted_journal بالتوقيع الموسّع
  (10, '_has_posted_journal بالتوقيع (text, uuid, uuid)',
   EXISTS (SELECT 1 FROM pg_proc WHERE proname='_has_posted_journal'
            AND pg_get_function_identity_arguments(oid)='_source_type text, _source_id uuid, _tenant_id uuid'),
   (SELECT pg_get_function_identity_arguments(oid) FROM pg_proc WHERE proname='_has_posted_journal')),

  -- ١١) التريجر ON CONFLICT بيتطلب الفهرس — تأكيد وجوده قبل الاعتماد عليه
  (11, 'تريجر الدفعة بيستخدم ON CONFLICT والفهرس موجود (شرط صحته)',
   (SELECT prosrc ~* 'on\s+conflict' FROM pg_proc WHERE proname='sync_payment_cash_movement')
   AND EXISTS (SELECT 1 FROM pg_indexes WHERE indexname='uq_cash_tx_payment_ref'),
   (SELECT 'on_conflict='||(prosrc ~* 'on\s+conflict')::text||' · index='||
           (SELECT count(*)::text FROM pg_indexes WHERE indexname='uq_cash_tx_payment_ref')
      FROM pg_proc WHERE proname='sync_payment_cash_movement')),

  (12, 'تجميد كتابة النقدية اتشال (مفيش zz_cash_write_freeze ولا دالته)',
   NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname='zz_cash_write_freeze')
   AND NOT EXISTS (SELECT 1 FROM pg_proc WHERE proname='block_cash_writes_during_window'),
   'trigger + function absent'),

  (13, 'مفيش دفعة عندها أكتر من حركة كاش (شرط إنشاء الفهرس)',
   NOT EXISTS (SELECT 1 FROM public.cash_transactions WHERE reference_type='payment'
                GROUP BY reference_id HAVING count(*) > 1),
   'GROUP BY reference_id HAVING count(*)>1 = 0 صف'),

  (14, 'save_invoice_with_items: مفيش paid_amount ولا payment_status مكتوبين من الدالة',
   (SELECT NOT (prosrc ~* 'paid_amount\s*=') AND NOT (prosrc ~* 'payment_status\s*=') FROM pg_proc WHERE proname='save_invoice_with_items'),
   (SELECT 'prosrc '||length(prosrc)||' · md5 '||md5(prosrc) FROM pg_proc WHERE proname='save_invoice_with_items'))
)
SELECT lpad(n::text,2)||'. '||CASE WHEN ok THEN 'PASS' ELSE 'FAIL' END||'  '||name||'  ['||coalesce(detail,'-')||']' AS result
FROM chk ORDER BY n;

\set QUIET off
