-- ملف تراجع: بيتشنّط بالإيد بـ `psql -f`. الغلاف مطلوب.
BEGIN;
select set_config('app.writer', 'rollback_20261230190700', true);
select set_config('request.jwt.claims', '{}', true);
drop policy if exists product_cost_history_select_tenant on public.product_cost_history;
drop policy if exists product_cost_history_write_service on public.product_cost_history;
alter table public.product_cost_history disable row level security;
-- الصلاحيات بترجع زي ما كانت قبل الحزمة: المنح الافتراضي على الجداول الجديدة.
revoke all on public.product_cost_history from anon, authenticated, service_role;
grant all on public.product_cost_history to anon, authenticated, service_role;
COMMIT;
