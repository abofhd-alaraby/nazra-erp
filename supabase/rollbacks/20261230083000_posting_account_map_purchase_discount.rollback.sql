BEGIN;

-- ============================================================================
--  rollback لـ 20261230083000_posting_account_map_purchase_discount.sql
--
--  الميجريشن ده بيعمل حاجة واحدة: بيوسّع قيد posting_account_map_key_chk
--  من ١٤ مفتاح لـ١٥ (بيضيف PURCHASE_DISCOUNT). مفيش بيانات بتتغيّر.
--
--  الرجوع بيرجّع القيد للـ١٤. وده **مش آمن** طول ما فيه صفوف PURCHASE_DISCOUNT:
--  القيد القديم بيرفض المفتاح ده، فأي صف موجود هيمنع إنشاء القيد من الأساس.
--  فالحرس: لو فيه صف واحد، الرجوع بيوقف ويقول الرقم — ومش بيحذف صف عشان يعدّي.
--  الترتيب الصح: ارجع 20261230093000 الأول (هو اللي بيملك المفتاح ده)، وبعدين ده.
-- ============================================================================
do $$
declare
  _n int;
begin
  select count(*) into _n from public.posting_account_map where posting_key = 'PURCHASE_DISCOUNT';
  if _n > 0 then
    raise exception 'ROLLBACK REFUSED: فيه % صف PURCHASE_DISCOUNT — القيد القديم (١٤ مفتاح) بيرفض المفتاح ده. ارجع 20261230093000 الأول، وبعدها ده.', _n;
  end if;

  ALTER TABLE public.posting_account_map drop constraint if exists posting_account_map_key_chk;
  ALTER TABLE public.posting_account_map add constraint posting_account_map_key_chk
    check (posting_key = any (array[
      'AP','AR','BANK','CASH','COGS','EXPENSE_DEFAULT','GR_IR','GR_IR_CLEARING',
      'INVENTORY','REVENUE','SALES_DISCOUNT','SALES_RETURNS',
      'VAT_PAYABLE','VAT_RECEIVABLE'
    ]::text[]));

  raise notice 'rollback 083000: القيد رجع ١٤ مفتاح (من غير PURCHASE_DISCOUNT)';
end $$;

COMMIT;
