-- 20261224190000  activity_logs: rollback for the append-only guard and the retention path
--
-- Restores the state measured on the 24 Dec export, in the same order the package changed it:
--   1. the three guard triggers and their function go;
--   2. both retention functions go;
--   3. the UPDATE and DELETE policies go back to their tenant-scoped shape;
--   4. UPDATE, DELETE and TRUNCATE go back to authenticated.
--
-- What this script does NOT do: bring back rows that a retention run already deleted. A DELETE
-- through purge_old_activity_logs() is real, and rolling the package back does not undo it. If the
-- package has run its retention, restore those rows from the backup archive instead.
--
-- Measured pre-state it restores to (24 Dec export, PostgreSQL 17.12):
--   relacl: postgres=arwdDxtm, authenticated=arwdDxtm, service_role=arwdDxtm  (anon: none)
--   activity_logs_tenant_restrict_update  RESTRICTIVE UPDATE to anon, authenticated
--       USING (tenant_id = get_current_tenant()) WITH CHECK (tenant_id = get_current_tenant())
--   activity_logs_tenant_restrict_delete  RESTRICTIVE DELETE to anon, authenticated
--       USING (tenant_id = get_current_tenant())
--
-- Idempotent: drop-if-exists, create-or-replace, grant (not conditional). Re-runnable.

\set ON_ERROR_STOP on

-- ---------------------------------------------------------------------------
-- 1. Guard
-- ---------------------------------------------------------------------------
drop trigger if exists activity_logs_no_update on public.activity_logs;
drop trigger if exists activity_logs_no_delete on public.activity_logs;
drop trigger if exists activity_logs_no_truncate on public.activity_logs;
drop function if exists public.activity_logs_append_only();

-- ---------------------------------------------------------------------------
-- 2. Retention path
-- ---------------------------------------------------------------------------
drop function if exists public.purge_old_activity_logs(uuid, integer);
drop function if exists public.purge_orphan_activity_logs(integer);

-- ---------------------------------------------------------------------------
-- 3. Policies back to the measured shape
-- ---------------------------------------------------------------------------
drop policy if exists "activity_logs_tenant_restrict_update" on public.activity_logs;
create policy activity_logs_tenant_restrict_update on public.activity_logs
  as restrictive for update to anon, authenticated
  using ((tenant_id = get_current_tenant()))
  with check ((tenant_id = get_current_tenant()));

drop policy if exists "activity_logs_tenant_restrict_delete" on public.activity_logs;
create policy activity_logs_tenant_restrict_delete on public.activity_logs
  as restrictive for delete to anon, authenticated
  using ((tenant_id = get_current_tenant()));

-- ---------------------------------------------------------------------------
-- 4. Grants back
-- ---------------------------------------------------------------------------
grant all on public.activity_logs to authenticated;

-- ---------------------------------------------------------------------------
-- 5. Confirm the rollback landed
-- ---------------------------------------------------------------------------
do $check$
declare
  v_n int;
begin
  select count(*) into v_n
    from pg_trigger
   where tgrelid = 'public.activity_logs'::regclass
     and not tgisinternal
     and tgname in ('activity_logs_no_update','activity_logs_no_delete','activity_logs_no_truncate');
  if v_n <> 0 then
    raise exception 'ROLLBACK FAILED: % guard trigger(s) still attached', v_n;
  end if;

  select count(*) into v_n
    from pg_proc
   where proname in ('activity_logs_append_only','purge_old_activity_logs','purge_orphan_activity_logs');
  if v_n <> 0 then
    raise exception 'ROLLBACK FAILED: % package function(s) still present', v_n;
  end if;

  if not has_table_privilege('authenticated','public.activity_logs','UPDATE')
     or not has_table_privilege('authenticated','public.activity_logs','DELETE')
     or not has_table_privilege('authenticated','public.activity_logs','TRUNCATE') then
    raise exception 'ROLLBACK FAILED: authenticated did not get UPDATE/DELETE/TRUNCATE back';
  end if;

  if (select pg_get_expr(polqual,polrelid) from pg_policy
       where polrelid = 'public.activity_logs'::regclass and polname = 'activity_logs_tenant_restrict_update')
     is distinct from '(tenant_id = get_current_tenant())' then
    raise exception 'ROLLBACK FAILED: the UPDATE policy is not back to its tenant-scoped shape';
  end if;

  raise notice 'ROLLBACK OK: guard, retention functions, policies and grants are back to the 24 Dec state';
end
$check$;
