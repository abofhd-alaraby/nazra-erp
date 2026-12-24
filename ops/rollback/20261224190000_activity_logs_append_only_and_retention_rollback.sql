-- 20261224190000  activity_logs: rollback for redaction, the append-only guard and the retention paths
--
-- Restores the state measured on the 24 Dec export, in the same order the package changed it:
--   1. the redaction trigger and its two functions go;
--   2. the three guard triggers and their function go;
--   3. the maintenance wrapper, both retention paths and the shared authorization predicate go;
--   4. the retention role goes;
--   5. the UPDATE and DELETE policies go back to their tenant-scoped shape, and the client INSERT
--      policy goes back to the shape that also allowed user_id IS NULL;
--   6. UPDATE, DELETE and TRUNCATE go back to authenticated.
--
-- READ THIS BEFORE RUNNING IT: the end state of this script is the measured state, and the measured
-- state is NOT safe. It hands authenticated UPDATE, DELETE and TRUNCATE on the log again, and it
-- reopens the client INSERT policy to rows with no author. It exists so the package can be undone on
-- a test database, not so it can be used as a resting place in production.
--
-- What this script does NOT do:
--   - bring back rows a retention run already deleted. A DELETE through the retention paths is real,
--     and rolling the package back does not undo it. Restore those rows from the backup archive.
--   - unmask a value the redaction trigger already stored. Redaction overwrites the jsonb in place, so
--     the original is gone from the row; the backup archive is the only copy.
--
-- Measured pre-state it restores to (24 Dec export, PostgreSQL 17.12):
--   relacl: postgres=arwdDxtm, authenticated=arwdDxtm, service_role=arwdDxtm  (anon: none)
--   activity_logs_tenant_restrict_update  RESTRICTIVE UPDATE to anon, authenticated
--       USING (tenant_id = get_current_tenant()) WITH CHECK (tenant_id = get_current_tenant())
--   activity_logs_tenant_restrict_delete  RESTRICTIVE DELETE to anon, authenticated
--       USING (tenant_id = get_current_tenant())
--   tenant_activity_insert                PERMISSIVE  INSERT to authenticated
--       WITH CHECK (tenant_id = get_current_tenant() AND (user_id IS NULL OR user_id = auth.uid()))
--
-- Idempotent: drop-if-exists, create-or-replace, grant (not conditional). Re-runnable.

\set ON_ERROR_STOP on

-- ---------------------------------------------------------------------------
-- 1. Redaction
-- ---------------------------------------------------------------------------
drop trigger if exists activity_logs_redact on public.activity_logs;
drop function if exists public.activity_logs_redact();
drop function if exists public.activity_logs_redact_row(jsonb);

-- ---------------------------------------------------------------------------
-- 2. Guard
-- ---------------------------------------------------------------------------
drop trigger if exists activity_logs_no_update on public.activity_logs;
drop trigger if exists activity_logs_no_delete on public.activity_logs;
drop trigger if exists activity_logs_no_truncate on public.activity_logs;
drop function if exists public.activity_logs_append_only();

-- ---------------------------------------------------------------------------
-- 3. Retention paths and the shared predicate
-- ---------------------------------------------------------------------------
drop function if exists public.run_activity_logs_retention(uuid, integer, integer);
drop function if exists public.purge_old_activity_logs(uuid, integer, integer);
drop function if exists public.purge_orphan_activity_logs(integer, integer);
drop function if exists public.activity_logs_retention_allowed();

-- ---------------------------------------------------------------------------
-- 4. The retention role (its grants went with the functions)
-- ---------------------------------------------------------------------------
do $role$
begin
  if exists (select 1 from pg_roles where rolname = 'nazra_retention') then
    execute 'drop role nazra_retention';
  end if;
end
$role$;

-- ---------------------------------------------------------------------------
-- 5. Policies back to the measured shape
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

drop policy if exists "tenant_activity_insert" on public.activity_logs;
create policy tenant_activity_insert on public.activity_logs
  as permissive for insert to authenticated
  with check (((tenant_id = get_current_tenant()) AND ((user_id IS NULL) OR (user_id = auth.uid()))));

-- ---------------------------------------------------------------------------
-- 6. Grants back
-- ---------------------------------------------------------------------------
grant all on public.activity_logs to authenticated;

-- ---------------------------------------------------------------------------
-- 7. Confirm the rollback landed
-- ---------------------------------------------------------------------------
do $check$
declare
  v_n int;
  v_qual text;
begin
  select count(*) into v_n
    from pg_trigger
   where tgrelid = 'public.activity_logs'::regclass
     and not tgisinternal
     and tgname in ('activity_logs_no_update','activity_logs_no_delete','activity_logs_no_truncate',
                    'activity_logs_redact');
  if v_n <> 0 then
    raise exception 'ROLLBACK FAILED: % package trigger(s) still attached', v_n;
  end if;

  -- schema-qualified on purpose: a same-named function in another schema is not this package's
  select count(*) into v_n
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname in ('activity_logs_append_only','activity_logs_redact','activity_logs_redact_row',
                       'activity_logs_retention_allowed','purge_old_activity_logs',
                       'purge_orphan_activity_logs','run_activity_logs_retention');
  if v_n <> 0 then
    raise exception 'ROLLBACK FAILED: % package function(s) still present in public', v_n;
  end if;

  if exists (select 1 from pg_roles where rolname = 'nazra_retention') then
    raise exception 'ROLLBACK FAILED: the retention role still exists';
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

  select pg_get_expr(polwithcheck,polrelid) into v_qual from pg_policy
   where polrelid = 'public.activity_logs'::regclass and polname = 'tenant_activity_insert';
  if v_qual is null or v_qual !~ 'IS NULL' then
    raise exception 'ROLLBACK FAILED: tenant_activity_insert is not back to the shape that allowed user_id IS NULL: %',
      coalesce(v_qual,'<null>');
  end if;

  raise notice 'ROLLBACK OK: redaction, guard, retention paths, role, policies and grants are back to the 24 Dec state — which is not a safe resting state (authenticated holds UPDATE/DELETE/TRUNCATE again)';
end
$check$;
