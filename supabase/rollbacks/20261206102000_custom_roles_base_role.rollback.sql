-- rollback for 20261206102000_custom_roles_base_role.sql
alter table public.custom_roles drop column if exists base_role;
