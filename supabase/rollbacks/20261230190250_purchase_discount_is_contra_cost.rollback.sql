-- ملف تراجع: بيتشنّط بالإيد بـ `psql -f`. الغلاف مطلوب.
BEGIN;
-- بوابة الكتابة بتقرا هوية الكاتب من الإعدادات؛ ملف التراجع لازم يعلنها.
select set_config('app.writer', '20261230190250_purchase_discount_is_contra_cost', true);
select set_config('request.jwt.claims', '{}', true);
-- R-COST-04 · التراجع: إرجاع تصنيف 4.2.2 لـ revenue/credit، ومسح الحساب
-- اللي الحزمة زرعته بس — مش أي 4.2.2 كان موجود قبلها.
update public.chart_of_accounts
   set account_type = 'revenue', normal_balance = 'credit'
 where code = '4.2.2';

-- الجدول بيتعمل في ميجريشن الحزمة. لو التراجع اتشنّط على قاعدة اتبنت قبل كده،
-- بنتعامل مع غيابه من غير ما نكسر التراجع.
do $mig$
begin
  if to_regclass('public.migration_seeded_accounts') is not null then
    delete from public.chart_of_accounts
     where id in (select account_id from public.migration_seeded_accounts
                   where migration = '20261230190250_purchase_discount_is_contra_cost');
    delete from public.migration_seeded_accounts where migration = '20261230190250_purchase_discount_is_contra_cost';
  end if;
end
$mig$;
COMMIT;
