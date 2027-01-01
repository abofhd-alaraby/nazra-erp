-- FIX-057 (2b/3): the restore log must not be editable by ordinary members.
-- The table only had permissive policies, so any member of the tenant could rewrite
-- the log rows of a restore (who/when/what). Updates are now restricted to admins.
drop policy if exists restore_snapshots_admin_update_only on public.restore_snapshots;
create policy restore_snapshots_admin_update_only
  on public.restore_snapshots
  as restrictive
  for update
  using (public.has_role(auth.uid(), 'admin'::public.app_role));

-- The table's only permissive UPDATE policy is `false`, so nobody could write the log
-- at all. The app records the restored file name on the snapshot row it just created,
-- so admins of the tenant get exactly that one path; everyone else stays blocked.
drop policy if exists restore_snapshots_admin_update on public.restore_snapshots;
create policy restore_snapshots_admin_update
  on public.restore_snapshots
  for update
  using (
    public.has_role(auth.uid(), 'admin'::public.app_role)
    and tenant_id = public.get_current_tenant()
  )
  with check (
    public.has_role(auth.uid(), 'admin'::public.app_role)
    and tenant_id = public.get_current_tenant()
  );
