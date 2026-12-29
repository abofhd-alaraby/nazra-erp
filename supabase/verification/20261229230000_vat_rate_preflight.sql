-- 20261229230000_vat_rate_preflight.sql
-- PREFLIGHT — VAT-RATE-001. قراءة فقط: مفيش insert/update/delete/DDL في الملف ده.
-- بيتشغّل قبل التطبيق، ونتايجه تتلصق في README تحت «قياس قبل».
-- كل استعلام مستقل، وكل واحد بيقول المتوقع منه في سطر واحد.

-- 1) الأعمدة: المتوقع صفرين قبل التطبيق.
select 'company_settings.vat_rate' as object, count(*) as present
  from information_schema.columns
 where table_schema = 'public' and table_name = 'company_settings' and column_name = 'vat_rate'
union all
select 'invoices.tax_rate', count(*)
  from information_schema.columns
 where table_schema = 'public' and table_name = 'invoices' and column_name = 'tax_rate';

-- 2) الشركات وصفوف الإعدادات: كل شركة ليها صف واحد بالظبط.
select count(*) as tenants,
       count(cs.tenant_id) as tenants_with_settings
  from public.tenants t
  left join public.company_settings cs on cs.tenant_id = t.id;

-- 3) الفواتير: المتوقع إن with_tax + without_tax = invoices.
select count(*) as invoices,
       count(*) filter (where coalesce(tax_amount, 0) > 0) as with_tax,
       count(*) filter (where coalesce(tax_amount, 0) = 0) as without_tax,
       round(sum(coalesce(tax_amount, 0)), 2) as tax_total,
       round(sum(coalesce(total_amount, 0)), 2) as grand_total
  from public.invoices;

-- 4) المعدل الضمني (تشخيصي). المتوقع: كل الصفوف عند ١٤ أو قريبة.
--    ملاحظة: فاتورة v5 فيها خصم أصناف بتطلع نسبة أعلى من الحقيقي، لأن subtotal محسوب
--    بعد خصم الأصناف وdiscount_amount فيه نفس الخصم تاني — ده عيب في تعريف الصافي
--    مش في الضريبة. الصفوف البعيدة عن ١٤ هي قائمة الاستثناءات اللي README بيتكلم عنها.
select round((tax_amount / nullif(subtotal - coalesce(discount_amount, 0), 0)) * 100, 2) as implied_rate,
       count(*) as invoices
  from public.invoices
 where coalesce(tax_amount, 0) > 0
   and (subtotal - coalesce(discount_amount, 0)) > 0
 group by 1
 order by invoices desc;

-- 5) سطور الضريبة في القيود فعلًا (حساب 2120 عبر مفتاح الترحيل).
select count(*) as vat_entries,
       round(sum(je.credit_amount), 2) as vat_credit,
       round(sum(je.debit_amount), 2)  as vat_debit
  from public.journal_entries je
  join public.posting_account_map pam
    on pam.account_id = je.account_id and pam.tenant_id = je.tenant_id
 where pam.posting_key = 'VAT_PAYABLE';

-- 6) سطور بمبلغ صفر في دفتر الأستاذ: المتوقع صفر.
--    لو فيه صفوف، يبقى post_document_atomic مش بيتخطى السطور الصفرية على القاعدة دي،
--    والافتراض اللي الحزمة مبنية عليه مش قائم — وقف قبل التطبيق.
select count(*) as zero_amount_entries
  from public.journal_entries
 where debit_amount = 0 and credit_amount = 0;

-- 7) فحص نصي على الدالة المثبتة: هل فيها تخطّي السطر الصفري؟
--    ده **مش قياس سلوك** — بيقول إن النسخة المثبتة فيها السطر ده ولا لأ. القياس
--    الحقيقي لسلوك الترحيل اختبار قبول على قاعدة كاملة (فاتورة بمعدل صفر ← صفّين
--    في journal_entries ومفيش 2120)، مش استعلام على نص الدالة.
select p.oid::regprocedure::text as fn,
       (p.prosrc ilike '%v_amount = 0 THEN CONTINUE%') as skips_zero_lines
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and p.proname = 'post_document_atomic';

-- 8) فترات مفتوحة لكل شركة: الترحيل محتاج واحدة.
select tenant_id,
       count(*) filter (where status = 'open' and is_closed is not true) as open_periods
  from public.fiscal_periods
 group by 1
 order by 1;

-- 9) تريجرات invoices الحالية: عشان اسم التريجر الجديد مايتعارضش.
select tgname
  from pg_trigger
 where tgrelid = 'public.invoices'::regclass and not tgisinternal
 order by tgname;

-- 10) فواتير معتمدة بلا قيد مرحّل: المتوقع صفر قبل أي حزمة.
select count(*) as approved_without_journal
  from public.invoices i
 where i.approval_status = 'approved'
   and not exists (
     select 1 from public.journals j
      where j.source_type = 'invoice' and j.source_id = i.id and j.is_posted
   );

-- 11) اتزان المجاميع: أي صف هنا معناه فاتورة هتفشل في الترحيل أصلًا، مش بسبب الحزمة.
select count(*) as unbalanced
  from public.invoices
 where abs((coalesce(subtotal,0) - coalesce(discount_amount,0) + coalesce(tax_amount,0)) - coalesce(total_amount,0)) > 0.01;

-- 12) الصفوف اللي فحص الاتساق هيرفضها لو اتلمست ماليًا أو اتعمدت بعد الترحيل.
--     المتوقع صفر على قاعدة سليمة. أي صف هنا فاتورة اتكتبت بمبلغ ضريبة مش مطابق
--     للمعدل (إدخال يدوي من الشاشة القديمة مثلًا) — بتفضل زي ما هي، بس أي تعديل
--     مالي أو اعتماد عليها بعد الترحيل هيترفض لحد ما تتصحح.
--     بنستخدم ١٤ لأن الترحيل بيحط ١٤ لمعدل كل شركة موجودة (تعبئة الشركات، مش
--     الفواتير). معدل الفواتير نفسها **مش بيتعبى** ويفضل NULL — فالبند ده بيقيس
--     الفحص اللي هيشتغل وقت الاعتماد أو التعديل المالي، مش حالة متخزنة.
select count(*) as rows_new_check_would_reject
  from public.invoices
 where abs(coalesce(tax_amount, 0)
           - round((coalesce(total_amount, 0) - coalesce(tax_amount, 0)) * 0.14, 2)) > 0.01;
