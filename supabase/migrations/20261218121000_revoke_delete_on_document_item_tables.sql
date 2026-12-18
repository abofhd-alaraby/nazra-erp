-- 20261218121000  revoke_delete_on_document_item_tables
--
-- WHY
-- Every document line is now written by a SECURITY DEFINER function
-- (save_invoice_with_items, save_quotation_with_items,
-- save_sales_order_with_items, save_purchase_order_with_items,
-- save_legacy_quotation_with_items — see 20261218120000). The browser no longer
-- needs DELETE on a line table for anything: a line is replaced inside the save
-- function, and deleting a document removes its lines through the
-- ON DELETE CASCADE foreign key, which runs with the owner's rights and does not
-- consult the caller's table privileges.
--
-- So the grant can go. Today any signed-in user who can reach a line table can
-- delete rows from it directly with a hand-made request, whatever the screens do.
-- After this file, only the functions can.
--
-- WHAT
-- revoke delete on the four line tables from public, anon and authenticated.
-- INSERT and UPDATE are left as they are on purpose: this change covers DELETE
-- only. save_invoice_with_items still has callers that insert invoice lines
-- directly (useConvertDocument, useDuplicateInvoice), so revoking INSERT now
-- would break those two screens.
--
-- service_role keeps its grant: it is the server key, it never reaches a browser,
-- and maintenance paths (backup restore, seed scripts) use it. Say the word if it
-- should go too; that is a separate decision with its own breakage list.
--
-- WHAT MUST SHIP FIRST
-- The client build that saves orders, purchase orders and legacy quotations
-- through the three new functions. Applied before that build is live, the old
-- screens lose their item deletes and every edit of an order fails on the first
-- statement. Order: apply 20261218120000, deploy the app, then this file.
--
-- ROLLBACK
--   grant delete on public.invoice_items       to authenticated;
--   grant delete on public.quotation_items     to authenticated;
--   grant delete on public.sales_order_items   to authenticated;
--   grant delete on public.purchase_order_items to authenticated;
--
-- NOT APPLIED: file only. Nothing here has been run against any database.

begin;

revoke delete on public.invoice_items       from public, anon, authenticated;
revoke delete on public.quotation_items     from public, anon, authenticated;
revoke delete on public.sales_order_items   from public, anon, authenticated;
revoke delete on public.purchase_order_items from public, anon, authenticated;

-- Lines are only ever deleted by the parent document now, so the delete policies
-- on these tables have nothing left to gate. They are left in place (dropping
-- them changes nothing while the privilege is gone) — remove them in a later
-- migration if the audit prefers one story.

commit;

-- Self-check after applying (expect zero rows):
--   select table_name, privilege_type, grantee
--     from information_schema.role_table_grants
--    where table_name in ('invoice_items','quotation_items','sales_order_items','purchase_order_items')
--      and privilege_type = 'DELETE'
--      and grantee in ('anon','authenticated','PUBLIC');
