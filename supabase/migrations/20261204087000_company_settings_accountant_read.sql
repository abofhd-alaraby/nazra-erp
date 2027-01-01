-- 20261204087000_company_settings_accountant_read.sql
-- The accountant prints invoices, which carry the company name and logo, so he needs
-- to read the company settings row. Read only; every write stays settings/edit (admin).
alter policy company_settings_section_select on public.company_settings
  using (
    public.check_section_permission(auth.uid(), 'settings', 'view')
    or public.has_role(auth.uid(), 'accountant'::public.app_role)
  );
