-- FIX-044 gap found by re-measurement: goods_receipt_items and delivery_note_items had only a
-- tenant-wide SELECT policy, so a viewer read receipt lines that goods_receipts/delivery_notes hide.
-- Additive RESTRICTIVE policies copy the parent table's section check. No role gains anything.
create policy goods_receipt_items_section_select on public.goods_receipt_items as restrictive for select to authenticated
  using (check_section_permission(auth.uid(),'inventory','view') and (has_role(auth.uid(),'admin'::app_role) or has_role(auth.uid(),'accountant'::app_role) or has_role(auth.uid(),'warehouse'::app_role)));
create policy delivery_note_items_section_select on public.delivery_note_items as restrictive for select to authenticated
  using (check_section_permission(auth.uid(),'sales_orders','view') or check_section_permission(auth.uid(),'inventory','view'));
