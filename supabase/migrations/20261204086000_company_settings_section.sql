-- 20261204086000_company_settings_section.sql
-- Additive: RESTRICTIVE policies only. company_settings had no section gate, so any
-- member of the tenant (including a sales user and the default viewer role) could read
-- the company's settings row. Reads now need settings/view, writes settings/edit.
create policy company_settings_section_select on public.company_settings
  as restrictive for select to authenticated
  using (public.check_section_permission(auth.uid(), 'settings', 'view'));

create policy company_settings_section_insert on public.company_settings
  as restrictive for insert to authenticated
  with check (public.check_section_permission(auth.uid(), 'settings', 'edit'));

create policy company_settings_section_update on public.company_settings
  as restrictive for update to authenticated
  using (public.check_section_permission(auth.uid(), 'settings', 'edit'))
  with check (public.check_section_permission(auth.uid(), 'settings', 'edit'));

create policy company_settings_section_delete on public.company_settings
  as restrictive for delete to authenticated
  using (public.check_section_permission(auth.uid(), 'settings', 'edit'));
