-- 20261231010200_posting_key_purchase_discount.rollback.sql
--
-- رجوع القيد لقائمة المنشورة (١٤ مفتاح، بصمة 83b55ede42e24c5703b61567d2fdb524).
-- لو فيه صفوف في posting_account_map بالمفتاح PURCHASE_DISCOUNT، الرجوع بيرفض
-- بدل ما يمسح بيانات. امسحهم بنفسك بعد ما تتأكد، وبعدها شغّل الملف تاني.
--
-- مفيش أي كتابة على المنشورة من الملف ده.

do $rollback_guard$
declare
  v_rows integer;
  v_def text;
begin
  select count(*) into v_rows from public.posting_account_map where posting_key = 'PURCHASE_DISCOUNT';
  if v_rows > 0 then
    raise exception 'ROLLBACK_REFUSED: % صف بيستخدم PURCHASE_DISCOUNT — الرجوع مش هيمسح بيانات', v_rows;
  end if;

  v_def := pg_get_constraintdef((select oid from pg_constraint where conname = 'posting_account_map_key_chk'
                                  and conrelid = 'public.posting_account_map'::regclass));
  raise notice 'ROLLBACK KEYCONSTRAINT: db=%, md5=%', current_database(), md5(v_def);
  if position('PURCHASE_DISCOUNT' in v_def) = 0 then
    raise notice 'ROLLBACK KEYCONSTRAINT: القيد أصلًا ١٤ مفتاح — مفيش حاجة تتعمل';
    return;
  end if;

  alter table public.posting_account_map drop constraint posting_account_map_key_chk;
  alter table public.posting_account_map
    add constraint posting_account_map_key_chk check (posting_key = any (array[
      'AP', 'AR', 'BANK', 'CASH', 'COGS', 'EXPENSE_DEFAULT', 'GR_IR', 'GR_IR_CLEARING',
      'INVENTORY', 'REVENUE', 'SALES_DISCOUNT', 'SALES_RETURNS', 'VAT_PAYABLE', 'VAT_RECEIVABLE'
    ]));
end
$rollback_guard$;
