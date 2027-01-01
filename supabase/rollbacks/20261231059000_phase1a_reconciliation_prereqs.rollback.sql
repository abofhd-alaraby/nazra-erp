-- 20261231059000_phase1a_reconciliation_prereqs.rollback.sql
--
-- بيرجّع القيد posting_account_map_key_chk لـ14 مفتاح (حالة main قبل 059000).
--
-- الحدود، مكتوبة صريحة:
--   * القيد مابينضّقش لو فيه صفوف PURCHASE_DISCOUNT في posting_account_map.
--     التضييق كان هيفشل على القيد، والصفوف دي بتتزرع من private.provision_tenant_core
--     في main نفسه (20261228210000)، يعني الحالة دي محتاجة قرار إنسان:
--     تمسح الصفوف، أو تسيب القيد 15.
--   * public.posting_map_health مابتتشالش. الملف ده بينشئها لو مش موجودة بس،
--     ومابيعرفش لو حزمة المصالحة هي اللي كتبتها؛ مسحها قرار إنسان مش قرار رجوع.
--     (الدالة قراءة بس، وبقاؤها مابيغيّرش أي كتابة.)
-- آمن لو اتشغل مرتين.

do $rb$
declare
  v_def  text;
  v_rows int;
begin
  select pg_get_constraintdef(c.oid) into v_def
    from pg_constraint c
   where c.conrelid = 'public.posting_account_map'::regclass
     and c.conname = 'posting_account_map_key_chk';

  if v_def is null then
    raise notice 'ROLLBACK_20261231059000: القيد مش موجود — مفيش حاجة تترجع';
  elsif position('PURCHASE_DISCOUNT' in v_def) = 0 then
    raise notice 'ROLLBACK_20261231059000: القيد أصلاً 14 مفتاح — مفيش تغيير';
  else
    select count(*) into v_rows
      from public.posting_account_map
     where posting_key = 'PURCHASE_DISCOUNT';

    if v_rows > 0 then
      raise exception 'ROLLBACK_20261231059000: فيه % صف PURCHASE_DISCOUNT في posting_account_map — التضييق لـ14 هيفشل، وقرار إنسان مطلوب (امسح الصفوف أو سيب القيد 15)', v_rows;
    end if;

    alter table public.posting_account_map drop constraint posting_account_map_key_chk;
    alter table public.posting_account_map
      add constraint posting_account_map_key_chk check (posting_key = any (array[
        'AP','AR','BANK','CASH','COGS','EXPENSE_DEFAULT','GR_IR','GR_IR_CLEARING',
        'INVENTORY','REVENUE','SALES_DISCOUNT','SALES_RETURNS',
        'VAT_PAYABLE','VAT_RECEIVABLE'
      ]));
    raise notice 'ROLLBACK_20261231059000: القيد رجع 14 مفتاح';
  end if;

  if to_regprocedure('public.posting_map_health(uuid)') is not null then
    raise notice 'ROLLBACK_20261231059000: posting_map_health سايبها زي ما هي (مش من حق الرجوع ده يمسحها)';
  end if;
end
$rb$;
