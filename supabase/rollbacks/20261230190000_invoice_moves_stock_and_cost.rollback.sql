-- ملف تراجع: بيتشنّط بالإيد بـ `psql -f`، مش بالرانر. الغلاف مطلوب هنا.
BEGIN;
-- R-COST-01 · التراجع: إزالة الحارس والتريجرات، وإرجاع الدالتين لتعريفهما قبل الحزمة.
drop trigger if exists trg_guard_dn_after_invoice on public.delivery_notes;
drop function if exists public.guard_dn_after_invoice_stock();
drop trigger if exists trg_invoice_stock_post on public.invoices;
drop function if exists public.apply_invoice_stock_on_post();
drop trigger if exists trg_seed_product_cost on public.products;
drop function if exists public.seed_product_cost_on_insert();
drop trigger if exists trg_log_product_cost on public.products;
drop function if exists public.log_product_cost_change();
drop function if exists public.cost_lines_for_invoice(uuid);
drop index if exists public.uq_stock_movement_invoice_product;
alter table public.stock_movements drop column if exists unit_cost;
alter table public.products drop column if exists cost_change_reason;
drop table if exists public.product_cost_history;
COMMIT;
