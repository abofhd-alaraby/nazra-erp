-- Data fix on a reference table (not additive): three catalog rows say enforcement = 'rls' but the database
-- has no policy, trigger or function for them (measured), so the screen's "enforced" badge was wrong.
-- Nothing in the database reads permission_catalog.enforcement, so this changes only what the screen shows.
-- 'rls' was likely the intent for enforcement planned in a later phase. Set it back when that enforcement is built.
-- Effect on the screen: the "enforced" counter goes from 61 to 58 on the real catalog.
update public.permission_catalog
   set enforcement = 'app'
 where key in ('purchase_orders.view_drafts', 'quotations.view_drafts', 'sales_orders.view_drafts')
   and enforcement = 'rls';
