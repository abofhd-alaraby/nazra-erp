-- Rollback for 20261205000200_harden_audit_trail_grants.sql: restores what authenticated held before.
-- anon held nothing before, so nothing is granted to it. service_role and postgres are not touched.
grant select, insert, update, delete, truncate, references, trigger on public.audit_trail to authenticated;

do $$
begin
  if current_setting('server_version_num')::int >= 170000 then
    execute 'grant maintain on public.audit_trail to authenticated';
  end if;
end
$$;

-- Recreates tenant_audit_insert with the text it has in the database today, taken from the migration
-- that created it: 20260609065518_713926f3-1afc-4c76-8b6e-63fbee74d2c2.sql line 253. The policy is
-- PERMISSIVE (the default) and no AS clause was specified, so none is written back.
drop policy if exists tenant_audit_insert on public.audit_trail;
create policy tenant_audit_insert on public.audit_trail for insert to authenticated
  with check (tenant_id = public.get_current_tenant() and auth.uid() is not null);
