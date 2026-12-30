-- ملف تراجع: بيتشنّط بالإيد بـ `psql -f`. الغلاف مطلوب.
BEGIN;
-- بوابة الكتابة بتقرا هوية الكاتب من الإعدادات؛ ملف التراجع لازم يعلنها.
select set_config('app.writer', '20261230190200_sales_returns_account', true);
select set_config('request.jwt.claims', '{}', true);
-- R-COST-03 · التراجع: إرجاع SALES_RETURNS لمفتاح 4100، ومسح الحساب 4120
-- اللي الحزمة زرعته بس — مش اللي كان موجود قبلها على المنشورة.
update public.posting_account_map m
   set account_id = (select a.id from public.chart_of_accounts a
                      where a.tenant_id = m.tenant_id and a.code = '4100' limit 1)
 where m.posting_key = 'SALES_RETURNS'
   and exists (select 1 from public.chart_of_accounts a
                where a.tenant_id = m.tenant_id and a.code = '4100');

-- الجدول بيتعمل في ميجريشن الحزمة. لو التراجع اتشنّط على قاعدة اتبنت قبل كده،
-- بنتعامل مع غيابه من غير ما نكسر التراجع.
do $mig$
begin
  if to_regclass('public.migration_seeded_accounts') is not null then
    delete from public.chart_of_accounts
     where id in (select account_id from public.migration_seeded_accounts
                   where migration = '20261230190200_sales_returns_account');
    delete from public.migration_seeded_accounts where migration = '20261230190200_sales_returns_account';
  end if;
end
$mig$;
COMMIT;
