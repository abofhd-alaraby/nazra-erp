-- Decision ق-2 (approved 2026-12-06): link a custom role to the base app_role it is built on.
-- Nullable: a custom role with no base_role is simply not compatibility-checked.
-- Backfill only where the current data is unambiguous (exactly one app_role in use with that custom role).
-- Rollback: supabase/rollbacks/20261206102000_custom_roles_base_role.rollback.sql

alter table public.custom_roles add column if not exists base_role public.app_role;

update public.custom_roles cr
   set base_role = sub.role
  from (
        select custom_role_id, min(role::text)::public.app_role as role, count(distinct role) as n
          from public.user_roles
         where custom_role_id is not null
         group by custom_role_id
       ) sub
 where cr.id = sub.custom_role_id
   and sub.n = 1
   and cr.base_role is null;

comment on column public.custom_roles.base_role is
  'The base app_role this custom role is built on (decision ق-2). NULL = not linked, no compatibility check.';
