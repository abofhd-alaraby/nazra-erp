-- Line-item tables: writes (and two open reads) follow the parent's section. Found by measurement:
-- a signed-in account with the DB role 'sales' but a custom role with no invoice rights (the real 'مشاهد'
-- setup) could UPDATE and DELETE invoice_items, quotation_items and sales_order_items, because the
-- permissive policies only check has_role(). Additive RESTRICTIVE policies; lines are written while a parent is
-- created OR edited, so insert needs create or edit, update needs edit, delete needs edit or delete.
-- Users checked before applying: nobody with a real invoice/quote/order right loses a write (see report).

create policy invoice_items_section_insert on public.invoice_items as restrictive for insert to authenticated with check (check_section_permission(auth.uid(),'invoices','create') or check_section_permission(auth.uid(),'invoices','edit'));
create policy invoice_items_section_update on public.invoice_items as restrictive for update to authenticated using (check_section_permission(auth.uid(),'invoices','edit')) with check (check_section_permission(auth.uid(),'invoices','edit'));
create policy invoice_items_section_delete on public.invoice_items as restrictive for delete to authenticated using (check_section_permission(auth.uid(),'invoices','edit') or check_section_permission(auth.uid(),'invoices','delete'));
create policy quotation_items_section_insert on public.quotation_items as restrictive for insert to authenticated with check (check_section_permission(auth.uid(),'quotations','create') or check_section_permission(auth.uid(),'quotations','edit'));
create policy quotation_items_section_update on public.quotation_items as restrictive for update to authenticated using (check_section_permission(auth.uid(),'quotations','edit')) with check (check_section_permission(auth.uid(),'quotations','edit'));
create policy quotation_items_section_delete on public.quotation_items as restrictive for delete to authenticated using (check_section_permission(auth.uid(),'quotations','edit') or check_section_permission(auth.uid(),'quotations','delete'));
create policy sales_order_items_section_insert on public.sales_order_items as restrictive for insert to authenticated with check (check_section_permission(auth.uid(),'sales_orders','create') or check_section_permission(auth.uid(),'sales_orders','edit'));
create policy sales_order_items_section_update on public.sales_order_items as restrictive for update to authenticated using (check_section_permission(auth.uid(),'sales_orders','edit')) with check (check_section_permission(auth.uid(),'sales_orders','edit'));
create policy sales_order_items_section_delete on public.sales_order_items as restrictive for delete to authenticated using (check_section_permission(auth.uid(),'sales_orders','edit') or check_section_permission(auth.uid(),'sales_orders','delete'));
create policy purchase_order_items_section_insert on public.purchase_order_items as restrictive for insert to authenticated with check (check_section_permission(auth.uid(),'purchase_orders','create') or check_section_permission(auth.uid(),'purchase_orders','edit'));
create policy purchase_order_items_section_update on public.purchase_order_items as restrictive for update to authenticated using (check_section_permission(auth.uid(),'purchase_orders','edit')) with check (check_section_permission(auth.uid(),'purchase_orders','edit'));
create policy purchase_order_items_section_delete on public.purchase_order_items as restrictive for delete to authenticated using (check_section_permission(auth.uid(),'purchase_orders','edit') or check_section_permission(auth.uid(),'purchase_orders','delete'));
create policy purchase_order_items_section_select on public.purchase_order_items as restrictive for select to authenticated using (check_section_permission(auth.uid(),'purchase_orders','view'));
create policy quote_items_section_select on public.quote_items as restrictive for select to authenticated using (check_section_permission(auth.uid(),'sales_orders','view'));
