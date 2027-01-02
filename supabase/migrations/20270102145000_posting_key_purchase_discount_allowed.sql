-- مفاتيح الترحيل: PURCHASE_DISCOUNT كان في الكود ومش في القيد.
--
-- 20261230071000_deployed_only_constraints.sql نسخ القيد من المنشورة بـ14 مفتاح. بعدها
-- 20270101211500_provision_all_posting_keys.sql كتب seed_posting_accounts بيزرع 15 مفتاح،
-- منهم PURCHASE_DISCOUNT. النتيجة: كل تجهيز شركة على قاعدة مبنية من الريبو بيفشل عند
-- المفتاح ده بـposting_account_map_key_chk، وapprove_invoice_posted بيفشل بـNOT_FOUND
-- لأن resolve_posting_account مالقاش المفتاح. اتقاس على بناء نضيف 2027-01-02:
-- test_provision_posting_keys فشل عند السطر 73، وtest_payment_posting_functions فشل عند
-- approve_invoice_posted قبل أول تأكيد.
--
-- الإصلاح توسيع، مش تضييق: نفس الـ14 مفتاح + PURCHASE_DISCOUNT، والكود بيحل المفتاح ده من
-- 20260506051935. القيد بيفضل موجود (CON11 في 20261230071000 بيتحقق من وجوده).
do $c$
begin
  if to_regclass('public.posting_account_map') is null then
    raise notice 'PURCHASE_DISCOUNT_KEY_SKIPPED: public.posting_account_map مش موجود';
    return;
  end if;
  alter table public.posting_account_map drop constraint if exists posting_account_map_key_chk;
  alter table public.posting_account_map add constraint posting_account_map_key_chk
    check (posting_key = any (array[
      'AP','AR','BANK','CASH','COGS','EXPENSE_DEFAULT','GR_IR','GR_IR_CLEARING',
      'INVENTORY','PURCHASE_DISCOUNT','REVENUE','SALES_DISCOUNT','SALES_RETURNS',
      'VAT_PAYABLE','VAT_RECEIVABLE']));
  raise notice 'PURCHASE_DISCOUNT_KEY: posting_account_map_key_chk بقى 15 مفتاح';
end
$c$;
