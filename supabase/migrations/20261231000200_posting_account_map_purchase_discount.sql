-- 20261231030000_posting_account_map_purchase_discount.sql
-- توسيع قيد posting_account_map_key_chk ليشمل PURCHASE_DISCOUNT.
--
-- السبب المقيس: private.provision_tenant_core (في 20261228210000) بيزرع **٥** مفاتيح
-- في posting_account_map: INVENTORY · VAT_RECEIVABLE · GR_IR_CLEARING ·
-- PURCHASE_DISCOUNT · SALES_RETURNS، وبعدها بيشترط `count(*) >= 5` (السطر ~896).
-- والقيد (في المستودع وفي المنشورة) بيسمح بـ14 مفتاح من غير PURCHASE_DISCOUNT.
-- النتيجة على بناء نضيف: تجهيز أي شركة جديدة بيفشل بـ
--   violates check constraint "posting_account_map_key_chk"
-- وده مقيس على بناء من main **بدون** أي حزمة مصالحة — يعني عيب في المستودع،
-- مش أثر الحزمة.
--
-- يعني الخلل مفتاح واحد مش خمسة عشر: PURCHASE_DISCOUNT اللي التجهيز بيزرعه
-- والقيد بيرفضه. التوسيع بيضيفه هو للـ14، فبقت القايمة 15.
--
-- الاتجاه: القيد هو المتأخر، مش التجهيز.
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
