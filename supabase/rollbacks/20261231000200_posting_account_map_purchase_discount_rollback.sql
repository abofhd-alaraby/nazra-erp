-- rollback: 20261231000200_posting_account_map_purchase_discount
-- يرجّع القيد لـ14 مفتاح (بدون PURCHASE_DISCOUNT). الحارس: بيتوقف لو الميجريشن مش مطبق.
-- تحذير: لو فيه صفوف PURCHASE_DISCOUNT في posting_account_map، الرجوع هيفشل — وده مقصود:
-- الرجوع مش بيمسح بيانات، بيفشل ويقول.
begin;
do $chk$
declare
  v_def text;
  v_rows bigint;
begin
  -- حارس مربوط بأثر التطبيق: القيد لازم يكون فيه PURCHASE_DISCOUNT، وإلا مفيش حاجة ترجع.
  select pg_get_constraintdef(c.oid) into v_def
    from pg_constraint c
   where c.conrelid = 'public.posting_account_map'::regclass
     and c.conname = 'posting_account_map_key_chk';
  if v_def is null or position('PURCHASE_DISCOUNT' in v_def) = 0 then
    raise exception 'rollback 20261231000200: القيد مش موسّع (مفيش PURCHASE_DISCOUNT) — الرجوع متوقف';
  end if;

  -- توافق الصفوف قبل التضييق: لو فيه صفوف بالمفتاح ده، التضييق بيرفضها.
  select count(*) into v_rows from public.posting_account_map where posting_key = 'PURCHASE_DISCOUNT';
  if v_rows > 0 then
    raise exception 'rollback 20261231000200: فيه % صف PURCHASE_DISCOUNT في posting_account_map — التضييق لـ14 هيفشل، والرجوع مش بيمسح بيانات. راجع الصفوف الأول.', v_rows;
  end if;
end
$chk$;

alter table public.posting_account_map drop constraint if exists posting_account_map_key_chk;
alter table public.posting_account_map
  add constraint posting_account_map_key_chk check (posting_key = any (array[
    'AP','AR','BANK','CASH','COGS','EXPENSE_DEFAULT','GR_IR','GR_IR_CLEARING',
    'INVENTORY','REVENUE','SALES_DISCOUNT','SALES_RETURNS',
    'VAT_PAYABLE','VAT_RECEIVABLE'
  ]));
commit;
