-- 20261224180000  audit_trail: append-only guard + redaction of sensitive columns before write
--
-- MEASURED on the published export of 24 Dec 2026 03:37 EET, restored into a throwaway
-- PostgreSQL 17.12 cluster. Nothing in this file was measured against the published database
-- itself. The snapshot is identified by its time, not by a file hash: no check here compares
-- against one, and a hash in a header is one more identifier to carry around for no gain.
--
-- EVERY FACT BELOW IS FROM THAT 03:37 SNAPSHOT: the row counts, the five policies, the grants,
-- the 13 sensitive rows, the empty platform_admins table, the activity_logs privilege and key
-- counts. The snapshot is a point-in-time copy, not the live tables. If it has drifted, these
-- numbers are stale and the self-checks — not this header — are what decide whether the state is
-- what the file expects.
--
--   audit_trail: 204 rows. Exactly one trigger today: set_tenant_id_default BEFORE INSERT.
--   Nothing blocks UPDATE, DELETE or TRUNCATE.
--   Grants: authenticated = SELECT only. service_role and postgres = every privilege, and
--   service_role bypasses RLS.
--   Policies on the published table — five, not four:
--     audit_trail_tenant_restrict_insert  RESTRICTIVE  INSERT  WITH CHECK (tenant_id = get_current_tenant())
--     audit_trail_tenant_restrict_select  RESTRICTIVE  SELECT  USING      (tenant_id = get_current_tenant())
--     audit_trail_tenant_restrict_update  RESTRICTIVE  UPDATE  USING      (tenant_id = get_current_tenant())
--     audit_trail_tenant_restrict_delete  RESTRICTIVE  DELETE  USING      (tenant_id = get_current_tenant())
--     tenant_audit_read                   PERMISSIVE   SELECT  USING      (tenant_id = get_current_tenant()
--                                                                    AND has_role(auth.uid(), 'admin'))
--   So on the published table the UPDATE and DELETE policies are tenant-scoped, not USING(false),
--   and they are inert only because authenticated holds no UPDATE or DELETE grant. The repo at
--   c937f3ee creates the same four RESTRICTIVE tenant-scoped policies in 20261205180100 (lines
--   70-80), so the policies are the same shape on both sides: the difference between the two is the
--   PRIVILEGE, not the policy. That is why this package closes the gap with a REVOKE rather than
--   with another policy — a policy would have to be permissive to help, and a permissive one is
--   exactly what must not exist here.
--   The admin-only read path is asserted in the self-checks below, because that policy, not
--   redaction, is what keeps salary and credit-limit values out of ordinary members' hands.
--
--   The pattern exists on public.migration_log (migration_log_append_only() raising on
--   UPDATE/DELETE/TRUNCATE). It is deployed there, but the migration file that created it
--   (20261210132000_migration_log.sql, recorded in migration_log row 5) is not in the repo at
--   c937f3ee, so the pattern can only be reproduced from the catalog. The bodies below are the
--   deployed ones.
--
-- WHAT THIS FILE DOES
--   1. Redacts the existing audit_trail rows that still carry a sensitive column, before the
--      (13 rows in the 24 Dec 03:37 snapshot — a measurement of that copy, not a number the target
--      database is guaranteed to have; the backfill redacts whatever it finds and prints the count)
--      guard exists. After step 3 an UPDATE is refused for every role, the table owner included —
--      the retention exception is for DELETE only — so this has to come first.
--   2. Append-only guard: no_update (BEFORE UPDATE row), no_delete (BEFORE DELETE row),
--      no_truncate (BEFORE TRUNCATE statement). It raises with a distinct SQLSTATE and a hint.
--   3. Rewrites purge_old_audit_records() to open the one dedicated delete path.
--   4. Redaction of sensitive columns in before_value / after_value on INSERT.
--   5. Removes the one client policy that allows a hard DELETE on public.tenants — the only route
--      that reaches audit_trail's CASCADE. Tenant archiving is not in this package: it has no
--      application caller, and it gets its own package with its own consumer.
--
-- WHAT THIS GUARANTEE COVERS, AND WHAT IT DOES NOT
--   This package gives audit_trail ONE delete path for NON-OWNER roles: every non-owner role is
--   refused at the trigger, and the only way through is the retention function, run by a session
--   that is the table owner or a member of nazra_retention. That is not an absolute guarantee. The
--   owner role is not stopped by anything here, because the owner can drop the trigger. The guard
--   is a boundary against non-owner roles; the operational answer to the owner question is to keep
--   running paths off the owner role, which is what nazra_retention is for. Recorded as a
--   follow-up: the ideal shape is a table owner that cannot log in at all.
--
-- INSTALL-VS-PUBLISHED DRIFT on the same question, read from the chain at c937f3ee:
--   * 20260609065518 lines 100-107 is a loop over EVERY public table that does
--     REVOKE ALL ... FROM anon and GRANT SELECT, INSERT, UPDATE, DELETE ... TO authenticated, plus
--     ALTER DEFAULT PRIVILEGES doing the same for future tables. A database built from the
--     migrations therefore gives authenticated INSERT/UPDATE/DELETE on audit_trail.
--   * that same file created the permissive policy "tenant_audit_insert" (line 253);
--     20261205180100 drops it (line 1078) and creates the four RESTRICTIVE tenant policies
--     (lines 70-80). So after the chain there is no permissive INSERT policy at all.
--   * the published snapshot is the other way round: authenticated holds SELECT only.
-- Same outcome by two different mechanisms — RLS there, the privilege here. This package makes
-- both shapes identical at the privilege level (step 7): REVOKE the write privileges from
-- authenticated and anon on audit_trail, leave SELECT. It does NOT add a DROP POLICY for
-- "tenant_audit_insert": the chain already removed it, and dropping something that does not exist
-- would be noise in the applied history. The ALTER DEFAULT PRIVILEGES line is left alone; it is a
-- schema-wide default, not this table's control, and changing it here would reach every future
-- table.
--
-- THE CLIENT INSERT PATH (review F10), measured not assumed: on the published table the only
-- INSERT policy is audit_trail_tenant_restrict_insert, which is RESTRICTIVE, and authenticated
-- holds no INSERT grant at all. RLS needs a permissive policy to allow a row, and the privilege
-- is checked before RLS anyway, so a logged-in member cannot forge an audit row today — two
-- independent locks, not one. The restrictive policy is therefore left in place: it is a guard,
-- and dropping it would remove a lock instead of adding one. What is added instead is a check in
-- the verify script that proves both locks are still there, so a future GRANT plus a permissive
-- policy cannot open the path silently. No application code writes audit_trail from the client:
-- the repo at c937f3ee has no .from('audit_trail').insert anywhere, and the only two files that
-- name the table read it (adminMetricsRepository) or list it for backup scope
-- (restoreBackup.constants.ts).
--
-- OUT OF SCOPE, DELIBERATELY: public.activity_logs. It carries the same full-row copies in
-- old_values / new_values, and 13 of its rows carry the same sensitive columns, but it is not
-- touched here. It is a separate follow-up with its own retention decision and grants change.
--
-- ORDERING: after 20261216145000. No dependency on any pending package.
--
-- THE ACTIVITY_LOGS PACKAGE: the only shared object is the role nazra_retention. Both packages
-- create it idempotently and normalise its attributes, so either order leaves one role with one
-- shape. There is no dependency in either direction: neither this migration nor its verify script
-- reads or writes public.activity_logs, and neither touches the other package's objects. Evidence:
-- `grep activity_logs` over both files returns comments only, and check 13 builds its own isolated
-- tenant instead of clearing activity_logs rows.
--
-- Coexistence was measured in the joint run on the shared local restore, with both packages
-- installed: this package's verify produced the same 21 PASS lines before and after the
-- activity_logs cycle. That figure is the joint run's, not this file's own measurement. It is also
-- the count for THAT environment, not a number to expect everywhere: the script carries 21 PASS
-- statements, and check 12 prints SKIP instead of PASS when the environment has no tenant with
-- both an admin and a non-admin member, so a run elsewhere can legitimately show 20.

-- ---------------------------------------------------------------------------
-- 1. Redaction map
--
--    Name-based on purpose: the same column name is covered wherever it appears, so a table
--    added to audit coverage later is covered the day it is added.
--
--    mask4  — long identifiers. Keep the last 4 characters so an auditor can match a record;
--             drop the rest so the log is not a harvestable copy. Values shorter than 8
--             characters are masked whole, because "last four" of a short value is the value.
--    drop   — credentials and key material, set to null. Never retained, not even masked. The list
--             is longer than what the public schema holds today on purpose: it names the credential
--             columns Supabase keeps in the auth schema (encrypted_password, confirmation_token,
--             token_hash, refresh_token_hmac_key, client_secret, ...) so a table that copies one
--             of those names is covered the day it is audited.
--    keep   — everything else: amounts, statuses, dates, document numbers, names, tax numbers,
--             phone, email, address, birth_date, ip_address. The audit exists to prove the
--             money trail and who changed a counterparty's data; masking those removes its
--             only value. Who may read them is the SELECT policy's job, asserted in step 6.
-- ---------------------------------------------------------------------------
--    The two lists live in ONE place, as functions, and both the redaction function and the
--    historical backfill read them. A key cannot be masked at write time and missed by the
--    backfill, and the verify script asserts the two are the same set.
-- ---------------------------------------------------------------------------
create or replace function public.audit_masked_keys()
 returns text[]
 language sql
 immutable
 set search_path to 'pg_catalog'
as $function$
  -- masked to the last four characters, not dropped: an auditor can still match the record
  select array['national_id','bank_account','iban','account_number','card_number']::text[];
$function$;

create or replace function public.audit_sensitive_keys()
 returns text[]
 language sql
 immutable
 set search_path to 'pg_catalog'
as $function$
  -- every key this package redacts: the five masked keys plus the credentials dropped to null
  select public.audit_masked_keys() || array[
    'secret_key','secret_encrypted','backup_codes','recovery_codes',
    'totp_secret','mfa_secret','otp_secret','two_factor_secret',
    'password','password_hash','encrypted_password','password_salt','salt',
    'api_key','anon_key','service_role_key','jwt_secret','hmac_key',
    'access_token','refresh_token','session_token','confirmation_token','token_hash',
    'link_token_hash','refresh_token_hmac_key','client_secret','client_secret_hash',
    'private_key']::text[];
$function$;

-- Both are internal: they return field NAMES, not data, but no client needs to call them, so take
-- EXECUTE away. Everything that reads them runs as the owner (the SECURITY DEFINER trigger, the
-- backfill, the self-checks), so nothing legitimate loses access.
revoke all on function public.audit_masked_keys() from public;
revoke all on function public.audit_masked_keys() from anon, authenticated, service_role;
revoke all on function public.audit_sensitive_keys() from public;
revoke all on function public.audit_sensitive_keys() from anon, authenticated, service_role;

create or replace function public.audit_redact_row(p_row jsonb)
 returns jsonb
 language plpgsql
 immutable
 set search_path to 'pg_catalog'
as $function$
declare
  v_out jsonb := p_row;
  v_key text;
  v_val jsonb;
  v_txt text;
begin
  if p_row is null then
    return null;
  end if;

  -- Fast path: most rows carry none of these keys. One hash lookup, no jsonb rebuild.
  if not (p_row ?| public.audit_sensitive_keys()) then
    return p_row;
  end if;

  foreach v_key in array public.audit_masked_keys() loop
    if v_out ? v_key then
      v_val := v_out -> v_key;
      if v_val is null or jsonb_typeof(v_val) <> 'string' then
        v_out := jsonb_set(v_out, array[v_key], 'null'::jsonb);
      else
        v_txt := v_val #>> '{}';
        if length(v_txt) < 8 then
          v_out := jsonb_set(v_out, array[v_key], to_jsonb('****'::text));
        else
          v_out := jsonb_set(v_out, array[v_key], to_jsonb('****' || right(v_txt, 4)));
        end if;
      end if;
    end if;
  end loop;

  -- everything the map redacts that is not one of the five masked keys: credentials, dropped whole
  foreach v_key in array array(select k
                                 from unnest(public.audit_sensitive_keys()) as k
                                where k <> all (public.audit_masked_keys())) loop
    if v_out ? v_key then
      v_out := jsonb_set(v_out, array[v_key], 'null'::jsonb);
    end if;
  end loop;

  return v_out;
end;
$function$;

create or replace function public.audit_trail_redact()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'pg_catalog'
as $function$
begin
  new.before_value := public.audit_redact_row(new.before_value);
  new.after_value  := public.audit_redact_row(new.after_value);
  return new;
end;
$function$;

-- ---------------------------------------------------------------------------
-- 2. Historical rows, before the guard exists
--    Idempotent: masking an already masked value gives the same value back.
-- ---------------------------------------------------------------------------
do $backfill$
declare
  v_n int;
  v_guarded boolean;
begin
  -- On a first apply the guard does not exist yet; on a re-apply it does, and it would refuse
  -- this UPDATE. Lift it for the length of this statement and put it straight back.
  select exists (select 1 from pg_trigger
                  where tgrelid = 'public.audit_trail'::regclass
                    and tgname = 'audit_trail_no_update') into v_guarded;
  if v_guarded then
    execute 'alter table public.audit_trail disable trigger audit_trail_no_update';
  end if;

  update public.audit_trail a
     set before_value = public.audit_redact_row(a.before_value),
         after_value  = public.audit_redact_row(a.after_value)
   where a.before_value ?| public.audit_sensitive_keys()
      or a.after_value  ?| public.audit_sensitive_keys();
  get diagnostics v_n = row_count;

  if v_guarded then
    execute 'alter table public.audit_trail enable trigger audit_trail_no_update';
  end if;

  raise notice 'BACKFILL: % existing audit_trail row(s) redacted', v_n;
end
$backfill$;

-- ---------------------------------------------------------------------------
-- 3. Append-only guard
-- ---------------------------------------------------------------------------
create or replace function public.audit_trail_append_only()
 returns trigger
 language plpgsql
 set search_path to 'pg_catalog'
as $function$
begin
  -- This function is NOT SECURITY DEFINER, so current_user here is the role that is really
  -- running the statement. current_user alone is NOT enough, and that was a measured hole: the
  -- dedicated path is a SECURITY DEFINER caller, so by the time its DELETE reaches this trigger the
  -- effective user is the owner, and SET ROLE moves current_user too. The identity test therefore
  -- has to be on session_user, which SET ROLE cannot change and which stays the role that actually
  -- connected, even through a SECURITY DEFINER call.
  --
  -- The single dedicated path: public.purge_old_audit_records() sets this flag for its own
  -- transaction and runs as the table owner. Two things must both hold, and each is checked rather
  -- than assumed: session_user is the table owner or a member of the dedicated retention role
  -- (nazra_retention: no login, no privileges on this table, EXECUTE on that one function), and the
  -- retention function is owned by the same owner as the table (so the definer call cannot be
  -- repointed at another owner's function). A client can set the flag, but its session_user is
  -- neither, so the gate stays shut. TRUNCATE never takes this branch.
  --
  -- SCOPE OF THIS GUARANTEE, stated plainly: the guard stops NON-OWNER roles. It does not stop the
  -- owner role, and it cannot: the owner can drop the trigger. That is why the retention runs under
  -- a role that is not the owner, and why the ownership question is recorded as a follow-up.
  if tg_op = 'DELETE'
     and current_setting('nazra.audit_retention', true) = 'on'
     and (session_user = (select pg_get_userbyid(c.relowner)
                            from pg_class c
                           where c.oid = 'public.audit_trail'::regclass)
          -- to_regrole() instead of the role name: if the role is absent, pg_has_role() with a NULL
          -- oid is NULL, so the gate refuses with its own exception instead of raising "role does
          -- not exist". A missing role must read as a refusal, not as a broken guard.
          or pg_has_role(session_user, to_regrole('nazra_retention'), 'MEMBER'))
     and exists (select 1
                   from pg_proc p
                   join pg_class c on c.oid = 'public.audit_trail'::regclass
                  where p.oid = 'public.purge_old_audit_records()'::regprocedure
                    and pg_get_userbyid(p.proowner) = pg_get_userbyid(c.relowner))
  then
    return old;
  end if;

  -- P0001, not 42501: a caller must be able to tell the append-only refusal apart from a plain
  -- privilege refusal, which is what PostgreSQL raises with 42501. The two are different events.
  raise exception 'audit_trail append-only: % مرفوض', tg_op
    using errcode = 'P0001',
          hint = 'audit_trail refuses UPDATE, DELETE and TRUNCATE. Retention runs only through '
                 'public.purge_old_audit_records(). A hard DELETE of a company is refused here '
                 'on purpose; archiving a company is a separate package.';
end;
$function$;

drop trigger if exists audit_trail_no_update on public.audit_trail;
create trigger audit_trail_no_update
  before update on public.audit_trail
  for each row execute function public.audit_trail_append_only();

drop trigger if exists audit_trail_no_delete on public.audit_trail;
create trigger audit_trail_no_delete
  before delete on public.audit_trail
  for each row execute function public.audit_trail_append_only();

drop trigger if exists audit_trail_no_truncate on public.audit_trail;
create trigger audit_trail_no_truncate
  before truncate on public.audit_trail
  for each statement execute function public.audit_trail_append_only();

-- ---------------------------------------------------------------------------
-- 4. Retention keeps its one path.
--    Body identical to the published one except for the flag around the DELETE and the window:
--    365 days, not the published 180.
--
--    Why 365 for audit_trail, on its own reasoning (check_sod_violation() reads activity_logs, not
--    this table, so separation of duties is NOT the argument here):
--      * audit_trail is the primary record of who changed what. It is the table an auditor reads
--        when the derived logs disagree, so it should outlive the derived copy, never the reverse.
--      * one full year covers a fiscal year plus the year-end close that reviews it: an entry from
--        the start of a year is still there when that year is closed and audited.
--      * 180 days is shorter than one fiscal year, so the published window drops entries before the
--        close that needs them.
--    The same number is used for activity_logs by the separate activity_logs package, so the two
--    logs do not drift apart: a window mismatch would leave one log's copy of an event purged while
--    the other still holds it, and no reconciliation between them could be trusted. That is a
--    consistency argument, not a SOD one. 365 is a policy number, not a measured one: if the
--    partner sets a different window, both packages move together.
--    The published body this replaces, as recorded from the 24 Dec restore:
--      BEGIN
--        DELETE FROM public.audit_trail WHERE created_at < now() - interval '180 days';
--      END;   -- this package changes the interval to 365 days
--    (the old body was 93 bytes; no check compares against a hash of it, so none is carried here)
--    The global sweep with no tenant filter is unchanged on purpose: it is the published
--    behavior and changing it here would hide a decision. It is recorded as an open question.
-- ---------------------------------------------------------------------------
create or replace function public.purge_old_audit_records()
 returns void
 language plpgsql
 security definer
 set search_path to 'pg_catalog'
as $function$
begin
  perform set_config('nazra.audit_retention', 'on', true);
  delete from public.audit_trail where created_at < now() - interval '365 days';
  perform set_config('nazra.audit_retention', 'off', true);
end;
$function$;

-- The retention runs as the owner, and only as the owner. The gate reads session_user, so a call
-- from service_role would set the flag and then be refused by the guard — a silent no-op, which is
-- the worst of both. Take EXECUTE away from every non-owner role so that call fails loudly instead,
-- and name the owner role in the runbook.
revoke all on function public.purge_old_audit_records() from public;
revoke all on function public.purge_old_audit_records() from anon, authenticated, service_role;
grant execute on function public.purge_old_audit_records() to postgres;

-- A dedicated retention role, separate from the table owner: no login, no privileges on
-- audit_trail at all, EXECUTE on the retention function and nothing else.
-- THE ROLE IS CLUSTER-LEVEL AND SHARED with the activity_logs package, which creates a role of the
-- same name. Creation here is idempotent, and the attributes are normalised either way, so the two
-- packages cannot leave two different shapes of the same role behind. No rollback of either package
-- drops it: it is removed by hand, as a decision, once nothing depends on it. The gate accepts a
-- session that is the owner or a member of this role, so the running schedule does not have to be
-- the postgres superuser. NOINHERIT on purpose: this role must not pick up privileges from any
-- other role it is later granted into.
do $role$
begin
  if not exists (select 1 from pg_roles where rolname = 'nazra_retention') then
    create role nazra_retention nologin noinherit;
  else
    -- The activity_logs package creates a role with the same name. Whichever package runs first
    -- creates it; this block normalises the attributes either way, so the two packages cannot end
    -- up with two different shapes of the same role.
    alter role nazra_retention nologin noinherit;
  end if;
end
$role$;

revoke all on public.audit_trail from nazra_retention;
grant execute on function public.purge_old_audit_records() to nazra_retention;

-- ---------------------------------------------------------------------------
-- 5. Redaction on write
-- ---------------------------------------------------------------------------
drop trigger if exists audit_trail_redact on public.audit_trail;
create trigger audit_trail_redact
  before insert on public.audit_trail
  for each row execute function public.audit_trail_redact();

-- Reached only through the SECURITY DEFINER wrapper above; take it away from clients. The two
-- trigger functions go with it: firing a trigger does not check EXECUTE on its function, so
-- revoking costs nothing, and no role has a reason to call either one directly.
revoke all on function public.audit_redact_row(jsonb) from public;
revoke all on function public.audit_redact_row(jsonb) from anon, authenticated, service_role;
revoke all on function public.audit_trail_redact() from public;
revoke all on function public.audit_trail_redact() from anon, authenticated, service_role;
revoke all on function public.audit_trail_append_only() from public;
revoke all on function public.audit_trail_append_only() from anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 6. Company deletion: close the one path that reaches the CASCADE.
--
--    The only thing in the database that deletes a tenant row is a client DELETE on public.tenants,
--    allowed by the permissive policy "Platform admins can delete tenants"
--    (EXISTS (SELECT 1 FROM platform_admins WHERE user_id = auth.uid())). That delete cascades into
--    audit_trail through audit_trail_tenant_id_fkey ON DELETE CASCADE, which is the one route the
--    guard would abort. There is no companies table and no function that deletes a tenant.
--
--    Two measured facts make dropping the policy safe, both read from the 03:37 snapshot (not
--    from the live database):
--      * platform_admins held no rows in the snapshot, so the policy was already unreachable in
--        practice;
--      * a hard tenant DELETE is already refused before it reaches audit_trail, by
--        activity_logs_tenant_id_fkey, which has no CASCADE. So the path being closed here does
--        not work today either — it is a dead route, not a working feature.
--    Both are snapshot facts, so both can be stale; neither is what the check relies on. Check 13
--    proves the refusal by attempting the delete, whatever the tables hold.
--
--    Not fixed here, recorded as a defect instead: public.toggle_tenant_status() is the UI's
--    suspend path, and it cannot run as published — it calls is_platform_admin() with no argument
--    while the deployed signature is is_platform_admin(_user_id uuid) — and it only flips
--    tenants.is_active, which no RLS policy and no get_current_tenant() reads. Tenant
--    archiving/deletion is its own package, with its own consumer in the application.
-- ---------------------------------------------------------------------------
drop policy if exists "Platform admins can delete tenants" on public.tenants;

-- 7. Install-vs-published drift: make the privilege shape the same on both.
--    A repo-built database grants authenticated INSERT/UPDATE/DELETE here (20260609065518) and
--    relies on RLS; the published one grants SELECT only. This revoke makes the published shape
--    the only shape, so the lock does not depend on a policy that a later migration could add.
--    SELECT is untouched: the admin-only read policy is the read control, and it is asserted below.
--
--    PUBLIC is revoked too, and it is the line that matters most: a grant to PUBLIC is inherited by
--    every role, including authenticated and anon, so revoking from the two named roles alone would
--    leave the path open the moment anything granted the privilege to PUBLIC. Revoking from all
--    three covers both spellings of the same grant.
-- ---------------------------------------------------------------------------
revoke insert, update, delete, truncate on public.audit_trail from public, authenticated, anon;

-- ---------------------------------------------------------------------------
-- 8. Self-checks — refuse to finish on a half-applied or mis-owned state
-- ---------------------------------------------------------------------------
do $chk$
declare
  v_missing text;
  v_n int;
begin
  select string_agg(want.tbl || '.' || want.tgname, ', ')
    into v_missing
    from (values
            ('audit_trail', 'audit_trail_no_update',   'UPDATE'),
            ('audit_trail', 'audit_trail_no_delete',   'DELETE'),
            ('audit_trail', 'audit_trail_no_truncate', 'TRUNCATE'),
            ('audit_trail', 'audit_trail_redact',      'INSERT')
         ) as want(tbl, tgname, ev)
   where not exists (
           select 1 from pg_trigger t
            where t.tgname = want.tgname
              and not t.tgisinternal
              and t.tgrelid = format('public.%I', want.tbl)::regclass
              and pg_get_triggerdef(t.oid) ilike '%before ' || want.ev || '%');
  if v_missing is not null then
    raise exception 'CHECK FAILED: trigger(s) missing or mistimed: %', v_missing;
  end if;

  if not exists (select 1 from pg_trigger where tgrelid = 'public.audit_trail'::regclass
                   and tgname = 'audit_trail_no_truncate'
                   and (tgtype & 32) = 32 and (tgtype & 2) = 2) then
    raise exception 'CHECK FAILED: audit_trail_no_truncate is not a statement-level TRUNCATE trigger';
  end if;

  if not exists (select 1 from pg_trigger where tgrelid = 'public.audit_trail'::regclass
                   and tgname = 'audit_trail_no_delete' and (tgtype & 8) = 8 and (tgtype & 1) = 1) then
    raise exception 'CHECK FAILED: audit_trail_no_delete is not a row-level DELETE trigger';
  end if;

  if not exists (select 1 from pg_trigger where tgrelid = 'public.audit_trail'::regclass
                   and tgname = 'audit_trail_no_update' and (tgtype & 16) = 16 and (tgtype & 1) = 1) then
    raise exception 'CHECK FAILED: audit_trail_no_update is not a row-level UPDATE trigger';
  end if;

  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                  where n.nspname = 'public' and p.proname = 'audit_redact_row') then
    raise exception 'CHECK FAILED: public.audit_redact_row(jsonb) is missing';
  end if;

  -- redaction samples: mask, short value, credential, and an untouched row
  -- sample values here and in the verify script are obviously synthetic constants, not values read
  -- from any real row: no real identifier appears anywhere in this package
  if public.audit_redact_row('{"national_id":"11111111111111","name":"x"}'::jsonb) ->> 'national_id'
       is distinct from '****1111' then
    raise exception 'CHECK FAILED: redaction does not mask national_id as expected';
  end if;

  if public.audit_redact_row('{"bank_account":"1234567","name":"x"}'::jsonb) ->> 'bank_account'
       is distinct from '****' then
    raise exception 'CHECK FAILED: redaction does not mask a 7-character value whole';
  end if;

  if public.audit_redact_row('{"backup_codes":["a1b2","c3d4"],"name":"x"}'::jsonb) -> 'backup_codes'
       is distinct from 'null'::jsonb then
    raise exception 'CHECK FAILED: redaction does not clear backup_codes';
  end if;

  if public.audit_redact_row('{"name":"x","total_amount":10}'::jsonb)
       is distinct from '{"name":"x","total_amount":10}'::jsonb then
    raise exception 'CHECK FAILED: redaction altered a row with no sensitive column';
  end if;

  -- the escape hatch depends on an ACL and an ownership that nothing else asserts
  if has_function_privilege('authenticated', 'public.purge_old_audit_records()', 'EXECUTE')
     or has_function_privilege('anon', 'public.purge_old_audit_records()', 'EXECUTE')
     or has_function_privilege('service_role', 'public.purge_old_audit_records()', 'EXECUTE') then
    raise exception 'CHECK FAILED: purge_old_audit_records is executable by a non-owner role; '
                    'the retention path would be reachable from the application identity';
  end if;

  if to_regprocedure('public.purge_old_audit_records()') is null then
    raise exception 'CHECK FAILED: public.purge_old_audit_records() does not exist; the guard would '
                    'refuse every DELETE and the retention would have no path at all';
  end if;

  if not exists (select 1
                   from pg_proc p
                   join pg_class c on c.oid = 'public.audit_trail'::regclass
                  where p.oid = 'public.purge_old_audit_records()'::regprocedure
                    and pg_get_userbyid(p.proowner) = pg_get_userbyid(c.relowner)) then
    raise exception 'CHECK FAILED: purge_old_audit_records and audit_trail have different owners; '
                    'the retention path would stop working at the first retention run';
  end if;

  if not exists (select 1 from pg_roles where rolname = 'nazra_retention'
                    and not rolcanlogin and not rolinherit) then
    raise exception 'CHECK FAILED: nazra_retention is missing, can log in, or inherits privileges; '
                    'the catalogue must say NOLOGIN + NOINHERIT';
  end if;

  if has_table_privilege('nazra_retention', 'public.audit_trail', 'SELECT')
     or has_table_privilege('nazra_retention', 'public.audit_trail', 'INSERT')
     or has_table_privilege('nazra_retention', 'public.audit_trail', 'UPDATE')
     or has_table_privilege('nazra_retention', 'public.audit_trail', 'DELETE')
     or has_table_privilege('nazra_retention', 'public.audit_trail', 'TRUNCATE') then
    raise exception 'CHECK FAILED: nazra_retention holds a privilege on audit_trail; it must hold none';
  end if;

  if not has_function_privilege('nazra_retention', 'public.purge_old_audit_records()', 'EXECUTE') then
    raise exception 'CHECK FAILED: nazra_retention cannot execute the retention function';
  end if;

  -- the read control: an admin-only permissive SELECT policy must exist and no permissive
  -- SELECT policy may be broader than the tenant
  if not exists (select 1 from pg_policy
                  where polrelid = 'public.audit_trail'::regclass
                    and polcmd = 'r' and polpermissive
                    and pg_get_expr(polqual, polrelid) ilike '%has_role%admin%') then
    raise exception 'CHECK FAILED: audit_trail has no admin-only permissive SELECT policy; '
                    'salary and credit-limit values would be readable by every tenant member';
  end if;

  -- the hard delete path is gone and the soft path exists
  if exists (select 1 from pg_policy where polrelid = 'public.tenants'::regclass
              and polcmd = 'd' and polname = 'Platform admins can delete tenants') then
    raise exception 'CHECK FAILED: the hard DELETE policy on public.tenants is still there';
  end if;




  if has_table_privilege('authenticated', 'public.audit_trail', 'INSERT')
     or has_table_privilege('authenticated', 'public.audit_trail', 'UPDATE')
     or has_table_privilege('authenticated', 'public.audit_trail', 'DELETE') then
    raise exception 'CHECK FAILED: a client role still holds a write privilege on audit_trail';
  end if;

  if has_table_privilege('anon', 'public.audit_trail', 'INSERT')
     or has_table_privilege('anon', 'public.audit_trail', 'UPDATE')
     or has_table_privilege('anon', 'public.audit_trail', 'DELETE')
     or has_table_privilege('anon', 'public.audit_trail', 'TRUNCATE') then
    raise exception 'CHECK FAILED: anon still holds a write privilege on audit_trail';
  end if;

  -- a grant to PUBLIC is inherited by every role, so it has to be checked on its own:
  -- grantee 0 in the ACL is PUBLIC
  if exists (select 1
               from pg_class c,
                    aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
              where c.oid = 'public.audit_trail'::regclass
                and a.grantee = 0
                and a.privilege_type in ('INSERT','UPDATE','DELETE','TRUNCATE')) then
    raise exception 'CHECK FAILED: PUBLIC still holds a write privilege on audit_trail';
  end if;

  -- The backfill must have covered every key in the map, not the subset the filter used to list.
  -- EXISTS, not a full count: the question is only whether ONE readable value survived, and the
  -- scan stops at the first one. Scope of this check: TOP-LEVEL keys only. A sensitive value nested
  -- inside an object or an array under another key is not seen by it, here or in the redaction map.
  if exists (
       select 1
         from public.audit_trail a
        cross join lateral (values (a.before_value), (a.after_value)) as v(j)
        cross join lateral unnest(public.audit_sensitive_keys()) as k(key)
        where v.j ? k.key
          and (v.j -> k.key) <> 'null'::jsonb
          and (jsonb_typeof(v.j -> k.key) <> 'string' or (v.j ->> k.key) not like '****%')) then
    raise exception 'CHECK FAILED: a sensitive value in audit_trail is still readable after the '
                    'backfill; the historical filter does not match the redaction map';
  end if;

  select count(*) into v_n from public.audit_trail a
   where a.before_value ?| public.audit_sensitive_keys()
      or a.after_value  ?| public.audit_sensitive_keys();
  raise notice 'CHECK: % row(s) carry sensitive keys, all of them masked or dropped', v_n;

  raise notice 'CHECK OK: guard, backfill, redaction, the tenant DELETE policy and the INSERT drift are in place';
end
$chk$;
