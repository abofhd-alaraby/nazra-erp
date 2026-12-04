-- 20261204083000_narrow_viewer_role.sql
-- The مشاهد (viewer) custom role is what every new joiner gets by default, and it
-- held read on 17 sections, including suppliers, payments, treasury, accounting and
-- expenses. Because almost every RLS policy ends in check_section_permission, that
-- grant was what opened bank balances and supplier data to any new member.
-- Narrowed to read-only on: customers, quotations, sales_orders, invoices, products,
-- inventory, dashboard. Every financial and administrative section is removed, and
-- no write flag stays set.
begin;

update public.role_section_permissions rsp
   set can_view = case when rsp.section in
         ('customers','quotations','sales_orders','invoices','products','inventory','dashboard')
       then true else false end,
       can_create = false,
       can_edit = false,
       can_delete = false
  from public.custom_roles cr
 where cr.id = rsp.role_id
   and cr.name = 'مشاهد';

commit;
