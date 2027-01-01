-- Money values are a field permission, not a new gate.
--
-- Decided by Mohamed through main: أمين المخزن (storekeeper) and مشاهد (read-only
-- observer) lose amounts; admin, accountant and sales keep them. Nothing is deleted:
-- a role with no row here keeps seeing money, which is why only these two roles get rows.
--
-- customers.money covers the balance card, credit limit, aging, promises, last payments,
-- the statement tab, the collection tab and the list's balance and totals columns.
-- invoices.money / total_amount / paid_amount / remaining cover the invoice rows and the
-- invoices list. The invoice screens already read total_amount and paid_amount through
-- canViewField, so those rows are what switch the existing financial summary off.

insert into public.role_field_permissions (role_id, section, field_name, can_view, can_edit, tenant_id)
select r.id, s.section, s.field_name, false, false, r.tenant_id
from public.custom_roles r
cross join (values
  ('customers', 'money'),
  ('invoices',  'money'),
  ('invoices',  'total_amount'),
  ('invoices',  'paid_amount'),
  ('invoices',  'remaining')
) as s(section, field_name)
where r.name in ('أمين مخزن', 'مشاهد')
  and not exists (
    select 1 from public.role_field_permissions x
    where x.role_id = r.id and x.section = s.section and x.field_name = s.field_name
  );
