-- 20261230100000_supplier_payments_doc_number_trigger.sql
--
-- الفجوة: main @ 973c63f بيرقّم المستندات بتريجرات zz_doc_number_* اللي بيعملها
-- 20261205000700_document_numbering_triggers.sql في loop على ١٢ جدول — و
-- supplier_payments مش في القايمة. النتيجة: أي بناء من المستودع بيدخل
-- supplier_payments بلا رقم دفعة، والعمود NOT NULL بلا default.
--
-- المصدر: pg_get_triggerdef من القاعدة المنشورة (project duturldzxmligtqhnzwx):
--   CREATE TRIGGER zz_doc_number_supplier_payments BEFORE INSERT ON public.supplier_payments
--     FOR EACH ROW EXECUTE FUNCTION assign_doc_number('SPAY', 'payment_number')
--   (tgtype=7 · tgenabled=O)
--
-- الدالة assign_doc_number() نفسها موجودة في main بـ20261205000700، وبصمتها
-- مطابقة للمنشورة: md5(prosrc)=95026a8a7bf79af9297214c2c3984ee0 · secdef=t ·
-- search_path=public, pg_temp. الحزمة دي مابتلمسش الدالة — التريجر الناقص بس.
--
-- ملاحظة مقيسة: المنشورة مافيهاش default على payment_number خالص
-- (pg_attrdef صفر صف)، والترقيم كله من التريجر ده.
--
-- مفيش صلاحيات بتتغيّر. مفيش كتابة على المنشورة.

drop trigger if exists zz_doc_number_supplier_payments on public.supplier_payments;

create trigger zz_doc_number_supplier_payments
  before insert on public.supplier_payments
  for each row execute function public.assign_doc_number('SPAY', 'payment_number');
