-- ملف تراجع: بيتشنّط بالإيد بـ `psql -f`. الغلاف مطلوب.
BEGIN;
-- R-COST-04 · التراجع: إرجاع دالة المطابقة لنسخة الإيراد فقط (بدون المرتجعات).
drop function if exists public.income_statement_reconciliation(uuid, date, date);
drop function if exists public.income_statement_cost(date, date, uuid);
COMMIT;
