-- 2026-12-04  user_permission_overrides in the migrations
--
-- The table existed only in supabase/repairs/user_permission_overrides.sql, so a
-- database built from migrations alone had no per-user override storage and the
-- Users & Permissions screen had nowhere to save. Additive: creates the table and
-- its indexes only when they are missing, matching the live table exactly.
-- No column, index, policy or row is dropped.

create table if not exists public.user_permission_overrides (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null default public.get_current_tenant(),
  user_id     uuid not null,
  section     text not null,
  can_view    boolean,
  can_create  boolean,
  can_edit    boolean,
  can_delete  boolean,
  created_at  timestamptz default now(),
  updated_at  timestamptz default now(),
  created_by  uuid,
  unique (tenant_id, user_id, section)
);

create index if not exists idx_upo_user on public.user_permission_overrides (user_id, tenant_id);

alter table public.user_permission_overrides enable row level security;

do $$
begin
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='user_permission_overrides' and policyname='upo_select_self_or_admin') then
    create policy upo_select_self_or_admin on public.user_permission_overrides
      for select to authenticated
      using (user_id = auth.uid() or public.has_role(auth.uid(), 'admin'::public.app_role));
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='user_permission_overrides' and policyname='upo_write_admin') then
    create policy upo_write_admin on public.user_permission_overrides
      for all to authenticated
      using (public.has_role(auth.uid(), 'admin'::public.app_role) and tenant_id = public.get_current_tenant())
      with check (public.has_role(auth.uid(), 'admin'::public.app_role) and tenant_id = public.get_current_tenant());
  end if;
end $$;
