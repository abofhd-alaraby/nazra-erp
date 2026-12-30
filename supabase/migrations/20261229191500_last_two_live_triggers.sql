-- 20261229191500_last_two_live_triggers
--
-- آخر تريجرين على لايف ومش في الملفات. بعدهم مفيش تريجر على لايف ناقص في البناء.
--
-- ١. platform_admins.trg_audit_platform_admins
--    بيحمي إيه: أي إضافة أو شيل أو تعديل في `platform_admins` بتتسجل في سجل
--    التدقيق. من غيره، حد بياخد صلاحية أدمن منصة ومفيش أثر مين عملها.
--    الدالة audit_platform_admins_changes موجودة في البناء ومش موصولة.
--
-- ٢. supplier_payments.zz_doc_number_supplier_payments
--    بيعمل إيه: بيرقّم دفعات الموردين (SPAY). التعريف مأخوذ من لايف حرفيًا:
--    نداء بمعاملين ('SPAY','payment_number') مش تلاتة زي زز_doc_number_payments.
--    ملاحظة مقيسة قبل كده: الرقم بيطلع ببادئة PAY- مش SPAY، لأن
--    assign_doc_number بيتعامل مع البادئة من إعدادات المستند مش من المعامل.

drop trigger if exists trg_audit_platform_admins on public.platform_admins;
create trigger trg_audit_platform_admins
  after insert or delete or update on public.platform_admins
  for each row execute function public.audit_platform_admins_changes();

drop trigger if exists zz_doc_number_supplier_payments on public.supplier_payments;
create trigger zz_doc_number_supplier_payments
  before insert on public.supplier_payments
  for each row execute function public.assign_doc_number('SPAY', 'payment_number');
