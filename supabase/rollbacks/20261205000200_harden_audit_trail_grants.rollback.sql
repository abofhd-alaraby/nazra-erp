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
