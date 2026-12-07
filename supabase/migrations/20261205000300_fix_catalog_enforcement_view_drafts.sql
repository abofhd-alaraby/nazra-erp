-- Data fix on a reference table (not additive): three catalog rows say enforcement = 'rls' but the database
-- has no policy, trigger or function for them (measured), so the screen's "enforced" badge was wrong.
-- 'app' here is the screen's word for "واجهة فقط — غير مطبّق": the row is shown as UI-only, not enforced by
-- the database. That is the correct state for these three keys today, and it is what the badge will read.
-- invoices.view_drafts is NOT in this list: the live measurement shows it enforced by the RESTRICTIVE SELECT
-- policy invoices_hide_drafts on public.invoices, so it stays 'rls'.
-- Nothing in the database reads permission_catalog.enforcement, so this changes only what the screen shows.
-- 'rls' was likely the intent for enforcement planned in a later phase. Set it back when that enforcement is built.
-- Measured on the live catalog (43 rows, 11 sections, 2026-12-04): enforcement 'rls' 7, 'trigger' 2, 'app' 34.
-- After this update: 'rls' 4, 'app' 37, total still 43. The three keys below are the only rows this touches.
update public.permission_catalog
   set enforcement = 'app'
 where key in ('purchase_orders.view_drafts', 'quotations.view_drafts', 'sales_orders.view_drafts')
   and enforcement = 'rls';
