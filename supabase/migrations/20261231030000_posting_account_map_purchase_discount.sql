-- 20261231030000_posting_account_map_purchase_discount.sql
-- توسيع قيد posting_account_map_key_chk ليشمل PURCHASE_DISCOUNT.
--
-- السبب: private.provision_tenant_core بيزرع 15 مفتاح في posting_account_map،
-- والقيد (في المستودع وفي المنشورة) بيسمح بـ14 بس — خصم المشتريات مش في القايمة.
-- النتيجة على بناء نظيف: تجهيز أي شركة جديدة بيفشل بـ
--   violates check constraint "posting_account_map_key_chk"
-- وده مقيس على بناء من main **بدون** أي حزمة مصالحة — يعني عيب في المستودع،
-- مش أثر الحزمة.
--
-- الاتجاه: القيد هو المتأخر، مش التجهيز. التجهيز بيزرع 15 وده الصح.
-- الميجريشن idempotent: لو القيد بقى فيه PURCHASE_DISCOUNT، مابيعملش حاجة.

do $chk$
declare
  v_def text;
begin
  select pg_get_constraintdef(c.oid) into v_def
    from pg_constraint c
   where c.conrelid = 'public.posting_account_map'::regclass
     and c.conname = 'posting_account_map_key_chk';

  if v_def is null then
    raise notice 'posting_account_map_key_chk مش موجود — مفيش حاجة تتوسع';
    return;
  end if;

  if position('PURCHASE_DISCOUNT' in v_def) > 0 then
    raise notice 'posting_account_map_key_chk فيه PURCHASE_DISCOUNT بالفعل — مفيش تغيير';
    return;
  end if;

  alter table public.posting_account_map drop constraint posting_account_map_key_chk;
  alter table public.posting_account_map
    add constraint posting_account_map_key_chk check (posting_key = any (array[
      'AP','AR','BANK','CASH','COGS','EXPENSE_DEFAULT','GR_IR','GR_IR_CLEARING',
      'INVENTORY','PURCHASE_DISCOUNT','REVENUE','SALES_DISCOUNT','SALES_RETURNS',
      'VAT_PAYABLE','VAT_RECEIVABLE'
    ]));
  raise notice 'posting_account_map_key_chk اتوسع لـ15 مفتاح';
end
$chk$;
