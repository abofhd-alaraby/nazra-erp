-- FIX-001 chunk 3 — three decided rows, plus the attachment write gate.
--
-- Measured before this change (real session per role, test tenant):
--   customers: admin 11, accountant 11, sales 11, warehouse 11, hr 11, viewer 11
--   attachments: every member of the tenant could insert a row; the screen already
--   refuses (B2) but the database allowed it.
--
-- Decided by Mohamed through main:
--   1. sales loses delete on quotations and sales_orders, keeps create and edit.
--   2. warehouse gains create on invoices so he can raise a return note.
--   3. hr loses read on customers: no customers section, never works with a customer.
--   Not touched, waiting on him: viewer's read on invoices/orders/quotes/products/stock,
--   and warehouse's read on invoices.
--
-- Additive: no policy is dropped. The two role rows are updated, and two restrictive
-- policies are added so the permissive ones keep their existing effect.

-- 1. sales: create and edit stay, delete goes.
update public.role_section_permissions p
set can_delete = false
from public.custom_roles r
where r.id = p.role_id
  and r.name = 'موظف مبيعات'
  and p.section in ('quotations', 'sales_orders')
  and p.can_delete is distinct from false;

-- 2. warehouse: invoices create, so the return note is his to raise.
update public.role_section_permissions p
set can_create = true
from public.custom_roles r
where r.id = p.role_id
  and r.name = 'أمين مخزن'
  and p.section = 'invoices'
  and p.can_create is distinct from true;

-- 3. customers read follows the customers section. The permissive
--    "Authenticated can view customers" policy stays as it is; this ANDs on top.
drop policy if exists customers_section_select on public.customers;
create policy customers_section_select on public.customers
  as restrictive for select to authenticated
  using (public.check_section_permission(auth.uid(), 'customers', 'view'));

-- 4. attachments: the database now agrees with the screen. Insert follows the section
--    that owns the entity the file hangs off; personal profile documents stay with the
--    person who owns them, and admin passes everything.
drop policy if exists attachments_section_insert on public.attachments;
create policy attachments_section_insert on public.attachments
  as restrictive for insert to authenticated
  with check (
    public.has_role(auth.uid(), 'admin'::app_role)
    or (entity_type = 'profile' and entity_id = auth.uid())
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
