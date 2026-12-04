-- Additive only: ensure every custom role has a row for every section the app knows about.
-- No grants are made here: new rows start as all-false so no behaviour changes until an
-- approved matrix (or an admin) turns a permission on. Nothing is deleted or updated.
-- Sections come from SECTION_LABELS in src/components/admin/UserPermissionsDialog.tsx.

insert into public.role_section_permissions
  (tenant_id, role_id, section, can_view, can_create, can_edit, can_delete)
select c.tenant_id, c.id, s.section, false, false, false, false
from public.custom_roles c
cross join (values
  ('dashboard'), ('customers'), ('invoices'), ('quotations'), ('sales_orders'),
  ('products'), ('inventory'), ('purchase_orders'), ('suppliers'), ('payments'),
  ('reports'), ('accounting'), ('expenses'), ('treasury'), ('employees'),
  ('attendance'), ('tasks'), ('settings')
) as s(section)
on conflict (role_id, section) do nothing;
