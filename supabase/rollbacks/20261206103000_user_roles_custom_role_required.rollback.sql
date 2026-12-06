-- rollback for 20261206103000_user_roles_custom_role_required.sql
drop trigger if exists trg_guard_user_roles_custom_role on public.user_roles;
drop function if exists public.guard_user_roles_custom_role();
