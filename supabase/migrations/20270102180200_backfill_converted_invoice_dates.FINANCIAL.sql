-- باندل ١ / ملف ٣ — ترحيل تاريخ الـ١٢ فاتورة محوّلة (تاريخ + استحقاق)  ⚠ تغيير أرقام مالية على المنشورة
-- NOT APPLIED. ممنوع تنفيذه مع الملفين ١ و٢ من غير: مراجعة شريك + نسخة احتياطية موثّقة + كلمة محمد.
-- مقيس ٢ يناير ٢٠٢٧ ١١:٥٩–١٢:٠٠ UTC:
--   ١٢ أمر بيع كلهم محوّلين، و١٢ فاتورة invoice_date = 2026-12-26 (يوم التحويل) ≠ تاريخ الأمر،
--   وdue_date = 2027-01-25 (من يوم التحويل) — الاتنين بيتغيروا في الملف ده.
--   الـ١٢ فاتورة كلهم: status=pending · approval_status=draft · paid_amount=0.00 · صفر قيود (journals=0).
-- الأثر: الإيراد بيتنقل من ديسمبر ٢٠٢٦ لأشهر يوليو–ديسمبر ٢٠٢٦ في أي تقرير بيقرأ invoice_date.
--   الاستحقاق بيتحسب من تاريخ المستند (قرار محمد ٢ يناير): فاتورة يوليو تبقى مستحقة أغسطس، مش يناير.
--   السنة المالية ٢٠٢٦ مفتوحة في الشركتين. أرقام المستندات لا تتغير (كل التواريخ داخل ٢٠٢٦).
-- نفّذ verification/01_precheck.sql الأول وسجّل ناتجه.

BEGIN;

CREATE TEMP TABLE _p1_target ON COMMIT DROP AS
SELECT i.id AS invoice_id, i.invoice_number, i.tenant_id, so.order_number,
       so.order_date AS new_invoice_date, i.invoice_date AS old_invoice_date,
       (so.order_date + 30) AS new_due_date, i.due_date AS old_due_date
FROM public.invoices i
JOIN public.sales_orders so ON so.id = i.order_id
WHERE i.order_id IS NOT NULL
  AND (i.invoice_date <> so.order_date OR i.due_date <> (so.order_date + 30))
  AND i.approval_status = 'draft'
  AND COALESCE(i.paid_amount, 0) = 0
  AND i.status <> 'cancelled'
  AND NOT EXISTS (SELECT 1 FROM public.journals j WHERE j.source_id = i.id);

DO $$
DECLARE n int;
BEGIN
  SELECT count(*) INTO n FROM _p1_target;
  IF n <> 12 THEN
    RAISE EXCEPTION 'P1_BACKFILL_ABORT: expected 12 rows, found %', n;
  END IF;
END $$;

UPDATE public.invoices i
   SET invoice_date = t.new_invoice_date,
       due_date     = t.new_due_date,
       updated_at   = now()
  FROM _p1_target t
 WHERE i.id = t.invoice_id;

-- قبل/بعد لكل فاتورة (تاريخ المستند + الاستحقاق)
SELECT t.order_number, t.invoice_number, t.old_invoice_date, t.new_invoice_date,
       (t.new_invoice_date - t.old_invoice_date) AS moved_days,
       t.old_due_date, t.new_due_date
FROM _p1_target t
ORDER BY t.tenant_id, t.order_number;

-- صفر متبقّي
SELECT count(*) AS still_mismatched
FROM public.invoices i
JOIN public.sales_orders so ON so.id = i.order_id
WHERE i.invoice_date <> so.order_date OR i.due_date <> (so.order_date + 30);

-- راجع الناتج، وبعدين COMMIT; — أو ROLLBACK; لو أي رقم مش متوقع.
COMMIT;
