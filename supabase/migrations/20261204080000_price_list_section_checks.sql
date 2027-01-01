-- 20261204080000_price_list_section_checks.sql
-- Additive: RESTRICTIVE policies only, no policy is replaced and no data is touched.
-- price_lists and price_list_items had one PERMISSIVE tenant policy plus the generated
-- RESTRICTIVE tenant isolation policies, so every member of the tenant could read, insert,
-- update and delete selling prices. That is the direct fraud path: any signed-in member
-- could rewrite what a customer is charged.
-- The four commands are now gated on the products section (a price list is product pricing):
--   select -> products/view, insert -> products/create,
--   update -> products/edit, delete -> products/delete.
-- check_section_permission returns true for admin, so admin keeps full access.

create policy price_lists_section_select on public.price_lists
  as restrictive for select to authenticated
  using (public.check_section_permission(auth.uid(), 'products', 'view'));

create policy price_lists_section_insert on public.price_lists
  as restrictive for insert to authenticated
  with check (public.check_section_permission(auth.uid(), 'products', 'create'));

create policy price_lists_section_update on public.price_lists
  as restrictive for update to authenticated
  using (public.check_section_permission(auth.uid(), 'products', 'edit'))
  with check (public.check_section_permission(auth.uid(), 'products', 'edit'));

create policy price_lists_section_delete on public.price_lists
  as restrictive for delete to authenticated
  using (public.check_section_permission(auth.uid(), 'products', 'delete'));

create policy price_list_items_section_select on public.price_list_items
  as restrictive for select to authenticated
  using (public.check_section_permission(auth.uid(), 'products', 'view'));

create policy price_list_items_section_insert on public.price_list_items
  as restrictive for insert to authenticated
  with check (public.check_section_permission(auth.uid(), 'products', 'create'));

create policy price_list_items_section_update on public.price_list_items
  as restrictive for update to authenticated
  using (public.check_section_permission(auth.uid(), 'products', 'edit'))
  with check (public.check_section_permission(auth.uid(), 'products', 'edit'));

create policy price_list_items_section_delete on public.price_list_items
  as restrictive for delete to authenticated
  using (public.check_section_permission(auth.uid(), 'products', 'delete'));
