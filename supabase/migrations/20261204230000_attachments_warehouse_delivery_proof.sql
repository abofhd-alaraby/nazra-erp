-- The storekeeper uploads proof of delivery (a photo or a signed receipt) onto the
-- customer or the invoice. He must not get the customers section itself: that would let
-- him create and edit customers, far more than he needs.
--
-- So the exception lives in the attachment policy, not in his section grants: أمين المخزن
-- may insert an attachment whose entity_type is 'customer' or 'invoice', inside his own
-- company (the permissive insert policy already requires tenant_id = get_current_tenant()
-- and uploaded_by = auth.uid()). Everything else about him is unchanged.
--
-- Branch scoping is not possible here: attachments carry no branch column.

drop policy if exists attachments_section_insert on public.attachments;
create policy attachments_section_insert on public.attachments
  as restrictive for insert to authenticated
  with check (
    public.has_role(auth.uid(), 'admin'::app_role)
    or (entity_type = 'profile' and entity_id = auth.uid())
    -- proof of delivery: the storekeeper, on the customer or the invoice only
    or (public.has_role(auth.uid(), 'warehouse'::app_role) and entity_type in ('customer', 'invoice'))
    or public.check_section_permission(auth.uid(), case entity_type
         when 'customer' then 'customers'
         when 'supplier' then 'suppliers'
         when 'invoice' then 'invoices'
         when 'quotation' then 'quotations'
         when 'sales_order' then 'sales_orders'
         when 'expense' then 'expenses'
         when 'payment' then 'payments'
         when 'journal' then 'accounting'
         when 'employee' then 'employees'
       end, 'create')
    or public.check_section_permission(auth.uid(), case entity_type
         when 'customer' then 'customers'
         when 'supplier' then 'suppliers'
         when 'invoice' then 'invoices'
         when 'quotation' then 'quotations'
         when 'sales_order' then 'sales_orders'
         when 'expense' then 'expenses'
         when 'payment' then 'payments'
         when 'journal' then 'accounting'
         when 'employee' then 'employees'
       end, 'edit')
  );
