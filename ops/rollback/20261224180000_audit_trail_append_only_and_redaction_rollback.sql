-- ROLLBACK for 20261224180000_audit_trail_append_only_and_redaction.sql
--
-- Returns the database to the shape measured on the 24 Dec 2026 03:37 export:
--   audit_trail    — one trigger left (set_tenant_id_default BEFORE INSERT), no guard,
--                    before_value / after_value written raw again.
--   tenants        — the client DELETE policy is back.
--   purge_old_audit_records() — the original body (same statements; keyword case and the
--                    search_path spelling are normalised, so this is equivalent to the
--                    published body, not byte-identical to it).
--   audit_redact_row(), audit_trail_redact(), audit_trail_append_only(), audit_sensitive_keys(),
--   audit_masked_keys() — dropped. The nazra_retention role is NOT dropped and not altered: it is a
--   cluster-level object shared with the activity_logs package.
--
-- NOT reversed here, on purpose: the revoke of the write privileges on audit_trail (including the
-- one from PUBLIC). Restoring a write privilege nobody needs is not a rollback anyone wants; if a
-- later review decides otherwise it is its own migration.
--
-- Also not reversed, because this package never did them: it adds no DROP POLICY for
-- "tenant_audit_insert" (the migration chain at c937f3ee already drops it in 20261205180100), so
-- there is nothing to restore there. The only policy this package drops is
-- "Platform admins can delete tenants", and that one is recreated in step 3.
--
-- NOT reversible: the redaction of the historical rows. Once a value is masked, the original is
-- gone from audit_trail; it has to be re-read from the source table if it is still there. This
-- rollback does not pretend otherwise and touches no row.
--
-- Safe to run whether or not the migration was applied (every step is IF EXISTS).

-- 1. guards
drop trigger if exists audit_trail_no_update   on public.audit_trail;
drop trigger if exists audit_trail_no_delete   on public.audit_trail;
drop trigger if exists audit_trail_no_truncate on public.audit_trail;

-- 2. redaction
--    Order matters: the key-list functions are read by audit_redact_row, so they go last.
drop trigger if exists audit_trail_redact on public.audit_trail;
drop function if exists public.audit_trail_redact();
drop function if exists public.audit_redact_row(jsonb);
drop function if exists public.audit_sensitive_keys();
drop function if exists public.audit_masked_keys();
drop function if exists public.audit_trail_append_only();

-- 3. company deletion: restore the client DELETE policy the package removed
drop policy if exists "Platform admins can delete tenants" on public.tenants;
create policy "Platform admins can delete tenants"
  on public.tenants
  for delete
  using (
    exists (select 1 from public.platform_admins
             where platform_admins.user_id = auth.uid())
  );

-- 4. retention: original body
create or replace function public.purge_old_audit_records()
 returns void
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
BEGIN
  DELETE FROM public.audit_trail WHERE created_at < now() - interval '180 days';
END;
$function$;

-- 5. the retention role and the grant this package added
--    nazra_retention itself is NOT touched: it is a cluster-level object shared with the
--    activity_logs package, and dropping it would break that package's retention while it is still
--    installed. What IS withdrawn is the EXECUTE this package granted on THIS function: restoring
--    the old body does not remove a grant, so leaving it would leave a privilege on a function in
--    its old state. Only this function's grant is touched; the role and every activity_logs grant
--    stay exactly as they are.
do $grant$
begin
  if to_regprocedure('public.purge_old_audit_records()') is not null
     and to_regrole('nazra_retention') is not null then
    execute 'revoke execute on function public.purge_old_audit_records() from nazra_retention';
    raise notice 'rollback: EXECUTE on purge_old_audit_records() withdrawn from nazra_retention (the role itself is left in place)';
  else
    raise notice 'rollback: nothing to withdraw (function or role absent); the role itself is left in place';
  end if;
end
$grant$;

-- 6. self-check: back to the measured shape
do $chk$
declare
  v_left text;
begin
  select string_agg(t.tgname, ', ') into v_left
    from pg_trigger t
   where not t.tgisinternal
     and t.tgrelid = 'public.audit_trail'::regclass
     and t.tgname in ('audit_trail_no_update','audit_trail_no_delete','audit_trail_no_truncate',
                      'audit_trail_redact');
  if v_left is not null then
    raise exception 'ROLLBACK INCOMPLETE: trigger(s) still present: %', v_left;
  end if;

  -- the retention function has to come back, fully qualified: without it the guard has no path at
  -- all and every DELETE on audit_trail would be refused, including the retention's own
  if to_regprocedure('public.purge_old_audit_records()') is null then
    raise exception 'ROLLBACK INCOMPLETE: public.purge_old_audit_records() is missing';
  end if;

  if to_regprocedure('public.audit_redact_row(jsonb)') is not null
     or to_regprocedure('public.audit_trail_append_only()') is not null
     or to_regprocedure('public.audit_sensitive_keys()') is not null
     or to_regprocedure('public.audit_masked_keys()') is not null then
    raise exception 'ROLLBACK INCOMPLETE: a package function is still present';
  end if;

  if not exists (select 1 from pg_policy
                  where polrelid = 'public.tenants'::regclass
                    and polname = 'Platform admins can delete tenants'
                    and polcmd = 'd') then
    raise exception 'ROLLBACK INCOMPLETE: the tenant DELETE policy was not restored';
  end if;

  raise notice 'ROLLBACK OK: audit_trail is back to set_tenant_id_default only, the tenant DELETE policy is back, purge has no flag';
end
$chk$;
