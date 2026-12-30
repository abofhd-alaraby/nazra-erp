-- ملف تراجع: بيتشنّط بالإيد بـ `psql -f`. الغلاف مطلوب.
BEGIN;
select set_config('app.writer', 'rollback_20261230190800', true);
select set_config('request.jwt.claims', '{}', true);
-- إرجاع 4.2.2 بدون أب، ومسح مجموعة 5000 اللي الحزمة زرعتها بس.
update public.chart_of_accounts set parent_id = null where code = '4.2.2';
do $mig$
begin
  if to_regclass('public.migration_seeded_accounts') is not null then
    delete from public.chart_of_accounts
     where id in (select account_id from public.migration_seeded_accounts
                   where migration = '20261230190800_purchase_discount_parent');
    delete from public.migration_seeded_accounts
     where migration = '20261230190800_purchase_discount_parent';
  end if;
end
$mig$;
COMMIT;
