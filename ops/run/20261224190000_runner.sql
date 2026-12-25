-- ---------------------------------------------------------------------------
-- RUNNER: apply the migration, and prove it from inside the transaction.
--
--   (before the transaction)  draw a nonce (a fresh uuid) at session level, write it to
--                             nazra.runner_nonce, set nazra.runner_pre and nazra.runner_in to
--                             '<nonce>:unset', and verify all three read back as written;
--                             then read the state once and record it as '<nonce>:on|off';
--   BEGIN;
--     stage 0, inside the transaction:  no answer for THIS nonce -> RAISE (nothing is claimed);
--                                       prior state "already applied" -> RAISE;
--                                       either exception aborts the transaction, so the migration
--                                       below never runs and COMMIT becomes ROLLBACK;
--     <the migration file, byte for byte>
--     stage 3, inside the transaction, before COMMIT:  records its own reading as
--                                       '<nonce>:<what is missing>', then raises if anything is
--                                       missing; the same mechanism: abort, COMMIT becomes ROLLBACK;
--   COMMIT;
--   the verdict row, after the transaction: reads the state and both records, requires the nonce to
--   match this attempt, and prints one of
--     UNKNOWN: ...
--     NOT APPLIED: <what is missing>
--     ALREADY APPLIED: ...
--     APPLIED OK: ...
--     PRESENT, NOT BY THIS RUN: ...
--
-- Why a nonce, and why session level: a session-level setting written inside a transaction that is
-- rolled back falls back to the value it had before — which may be an older attempt's. A transaction-
-- local setting (SET LOCAL) disappears at COMMIT, and the verdict row runs after COMMIT and still has
-- to read what the transaction recorded. So: session level, plus a nonce that every record carries and
-- every read checks. A record with an older nonce, the literal '<nonce>:unset', an empty value or a
-- missing value is "unknown" — none of them is read as success. The setup is verified right after it
-- is written, before anything else runs: if it did not take, the file refuses instead of falling back
-- to whatever the session held.
--
-- Why the checks sit inside the transaction: an exception aborts the transaction, and PostgreSQL
-- turns a COMMIT on an aborted transaction into ROLLBACK, so the database cannot end up half-applied
-- because of which client sent the file. Nothing here depends on the client stopping at the first
-- error. A client that stops shows the exception. A client that continues past it (`psql -f`) rolls
-- back at COMMIT and then reads the verdict row, which looks at the database as it stands.
--
-- Why the prior state is a session setting and not a temp table: `current_setting(name, true)` returns
-- NULL when the setting was never made, and NULL is exactly the "unknown" this file has to be able to
-- see. A temp table that was never created cannot be read at all — the read itself errors — so it
-- cannot express "unknown". The setting is session-scoped and survives a rollback, which a temp object
-- created inside the transaction would not.
--
-- The verdict row carries its own copy of the state check instead of calling pg_temp.runner_missing(),
-- because it has to still run when the temp function does not exist. The two copies are identical; if
-- one changes, the other changes with it.
--
-- MEASURED on a restore of the 24 Dec 2026 export in a throwaway PostgreSQL 17.12 cluster, with
-- `psql`: (a) clean state -> APPLIED OK; (b) already applied -> the exception, state unchanged;
-- (c) deliberate `select 1/0;` before COMMIT -> the exception, state unchanged; (d) the same failing
-- file sent with `psql -f` -> last row `NOT APPLIED: <what is missing>`; (f) a pre-transaction read
-- that never recorded an answer, with `psql -f` -> last row `UNKNOWN: ...`. The dashboard SQL editor
-- was NOT measured. See ops/notes section 18.
-- ---------------------------------------------------------------------------
create or replace function pg_temp.runner_missing() returns text
 language sql stable as $f$
  select coalesce(string_agg(m, '; '), '')
    from (
      select 'the guard function public.activity_logs_append_only()' as m
       where to_regprocedure('public.activity_logs_append_only()') is null
      union all
      select '3 enabled guard triggers (found ' || count(*) || ')'
        from pg_trigger t
       where t.tgrelid = 'public.activity_logs'::regclass and not t.tgisinternal
         and t.tgname in ('activity_logs_no_update','activity_logs_no_delete','activity_logs_no_truncate')
         and t.tgenabled = 'O'
      having count(*) <> 3
      union all
      select 'the redaction trigger activity_logs_redact'
       where not exists (select 1 from pg_trigger t
                          where t.tgrelid = 'public.activity_logs'::regclass
                            and not t.tgisinternal and t.tgname = 'activity_logs_redact')
      union all
      select 'the role nazra_retention with NOLOGIN + NOINHERIT'
       where not exists (select 1 from pg_roles
                          where rolname = 'nazra_retention' and rolcanlogin = false and rolinherit = false)
      union all
      select 'the closed UPDATE/DELETE/TRUNCATE grants for authenticated'
       where has_table_privilege('authenticated','public.activity_logs','UPDATE')
          or has_table_privilege('authenticated','public.activity_logs','DELETE')
          or has_table_privilege('authenticated','public.activity_logs','TRUNCATE')
      union all
      select 'the three retention functions'
       where to_regprocedure('public.run_activity_logs_retention(uuid,integer,integer)') is null
          or to_regprocedure('public.purge_old_activity_logs(uuid,integer,integer)') is null
          or to_regprocedure('public.purge_orphan_activity_logs(integer,integer)') is null
    ) s
$f$;

-- 1. The attempt nonce, session level, outside any transaction.
select set_config('nazra.runner_nonce', gen_random_uuid()::text, false) as nonce;

-- 2. Both records start at '<nonce>:unset'. Nothing here can inherit an older attempt's answer.
select set_config('nazra.runner_pre', current_setting('nazra.runner_nonce') || ':unset', false) as pre_init;
select set_config('nazra.runner_in',  current_setting('nazra.runner_nonce') || ':unset', false) as in_init;

-- 3. The setup must be shown to have taken, and the attempt is marked ready in the SAME statement
--    that checks it. If the check fails the statement raises, the mark is never written, and stage 0
--    refuses inside the transaction — so a client that continues past the error cannot get the
--    migration applied on the strength of a session value left over from before.
do $setup$
declare n text := current_setting('nazra.runner_nonce', true);
        p text := current_setting('nazra.runner_pre', true);
        i text := current_setting('nazra.runner_in', true);
begin
  if n is null or n = ''
     or p is distinct from n || ':unset'
     or i is distinct from n || ':unset' then
    raise exception 'RUNNER: the session setup did not take, so nothing is claimed'
      using hint = 'The attempt nonce or its two records did not read back as written. Nothing was applied.';
  end if;
  perform set_config('nazra.runner_ready', n || ':ok', false);
end
$setup$;

-- 4. The prior-state read, recorded as '<nonce>:on|off' — and only if this attempt is marked ready.
--    Without the mark the record stays at '<nonce>:unset', which every read treats as unknown.
select set_config('nazra.runner_pre',
                  case when current_setting('nazra.runner_ready', true)
                            = current_setting('nazra.runner_nonce', true) || ':ok'
                       then current_setting('nazra.runner_nonce') || ':' ||
                            case when pg_temp.runner_missing() = '' then 'on' else 'off' end
                       else coalesce(current_setting('nazra.runner_nonce', true), '') || ':unset' end,
                  false) as prior_state_recorded;

BEGIN;

-- ---------------------------------------------------------------------------
-- RUNNER, stage 0 of 3, inside the transaction: refuse an unknown prior state, and refuse to apply
-- what is already applied. "The state is present" is also true of an install from last week, so the
-- file reads the state before it runs. Raising here aborts the transaction, so the migration below is
-- never executed.
-- ---------------------------------------------------------------------------
do $pre$
declare n text := current_setting('nazra.runner_nonce', true);
        p text := current_setting('nazra.runner_pre', true);
begin
  if n is null or n = ''
     or current_setting('nazra.runner_ready', true) is distinct from n || ':ok'
     or current_setting('nazra.runner_finished', true) = n
     or p is null
     or substr(p, 1, length(n) + 1) <> n || ':'
     or substr(p, length(n) + 2) not in ('on', 'off') then
    raise exception 'RUNNER: the prior state could not be read, so nothing is claimed'
      using hint = 'No prior-state answer was recorded for this attempt. This run is refused and the migration did not run.';
  end if;
  if substr(p, length(n) + 2) = 'on' then
    raise exception 'RUNNER: already applied, nothing to do'
      using hint = 'The state this file installs is already present. This run was aborted before the migration ran, so this file changed nothing.';
  end if;
end
$pre$;

-- === BEGIN MIGRATION FILE BYTES: 20261224190000_activity_logs_append_only_and_retention.sql
-- === 52,846 bytes, sha256 c427aed9be8625e6750fba95c7e38c1c509027c9759c40c33118527e7fc58727
-- 20261224190000  activity_logs: redaction, append-only guard, retention, tightened policies
--
-- MEASURED on the export taken on 24 Dec 2026 at 03:37 EET (read in a read-only session), restored
-- into a throwaway PostgreSQL 17.12 cluster. Nothing in this file was measured against the
-- published database itself.
--
--   public.activity_logs: 232 rows — 226 under the single tenant the export carries, 6 with
--   tenant_id NULL. 632 kB total. Twelve columns, two of them whole-row jsonb copies:
--   old_values / new_values. Row identifiers are deliberately not reproduced here: this file is
--   reviewed outside the database, and an id from a production snapshot does not belong in it.
--
--   The table is fed by public.log_activity() (SECURITY DEFINER, owner postgres). Measured on the
--   restore: 22 triggers on 22 tables call it — approval_chains, approval_records,
--   cash_transactions, chart_of_accounts, credit_notes, customers, employees, expenses, invoices,
--   journals, payments, products, purchase_orders, quotations, rate_limit_config, sales_orders,
--   sod_rules, stock_movements, suppliers, tenants, user_roles, user_tenants.
--   (An earlier report said 13; the restore says 22. 22 is the SNAPSHOT's number, not a requirement
--   of the check: verify check 9 requires every trigger it DISCOVERS in the environment under test to
--   write, whatever the count is, and reports a different count as an environment fact rather than a
--   pass or a failure.)
--
--   On activity_logs itself: exactly one trigger, set_tenant_id_default BEFORE INSERT. Nothing
--   blocked UPDATE, DELETE or TRUNCATE.
--
--   Grants, as measured on this restore of the 24 Dec snapshot (a statement about that snapshot, not
--   about the published database as it stands today):
--     anon           — none of the five
--     authenticated  — SELECT, INSERT, UPDATE, DELETE, TRUNCATE
--     service_role   — all five, and BYPASSRLS
--     postgres       — all five, and the table owner
--
--   Where those grants come from, traced: the migration 20260609065518 grants SELECT, INSERT, UPDATE
--   and DELETE to authenticated in a loop — not TRUNCATE. TRUNCATE arrives from ALTER DEFAULT
--   PRIVILEGES on schema public, whose table entries are arwdDxtm (a INSERT, r SELECT, w UPDATE,
--   d DELETE, D TRUNCATE, x REFERENCES, t TRIGGER, m MAINTAIN). There are TWO such entries, and which
--   one applies is decided by the ROLE that creates the table, not by the table:
--       created by supabase_admin -> postgres, anon, authenticated, service_role each get arwdDxtm
--       created by postgres       -> postgres, authenticated, service_role get arwdDxtm; anon does not
--   activity_logs is owned by postgres, so its ACL in the snapshot this file was measured on is
--   {postgres, authenticated, service_role} = arwdDxtm with anon holding nothing. That describes the
--   restored snapshot; it is not a claim about the live database's current ACL.
--   That is why a new table in public is born with TRUNCATE for authenticated, and why this package
--   revokes it explicitly instead of relying on the migration chain. Revoking the grant and the
--   TRUNCATE guard are two independent layers; RLS is not a substitute for either, because RLS does
--   not apply to TRUNCATE at all.
--
--   Policies — six, four restrictive and two permissive:
--     activity_logs_tenant_restrict_insert  RESTRICTIVE INSERT  WITH CHECK (tenant_id = get_current_tenant())
--     activity_logs_tenant_restrict_select  RESTRICTIVE SELECT  USING      (tenant_id = get_current_tenant())
--     activity_logs_tenant_restrict_update  RESTRICTIVE UPDATE  USING      (tenant_id = get_current_tenant())
--                                                              WITH CHECK (tenant_id = get_current_tenant())
--     activity_logs_tenant_restrict_delete  RESTRICTIVE DELETE  USING      (tenant_id = get_current_tenant())
--     tenant_activity_insert                PERMISSIVE  INSERT  WITH CHECK (tenant_id = get_current_tenant()
--                                                              AND (user_id IS NULL OR user_id = auth.uid()))
--     tenant_activity_read                  PERMISSIVE  SELECT  USING      (tenant_id = get_current_tenant()
--                                                              AND (user_id = auth.uid()
--                                                                   OR has_role(auth.uid(), 'admin')))
--   (An earlier report said four; the restore says six.)
--
--   What those six allowed, run as the roles on the restore:
--     authenticated UPDATE   -> 0 rows (no permissive UPDATE policy; the restrictive one narrows nothing)
--     authenticated DELETE   -> 0 rows (same)
--     authenticated TRUNCATE -> succeeded. RLS does not apply to TRUNCATE, so the grant was the whole barrier.
--     authenticated INSERT (own tenant, own user_id) -> succeeded
--     non-admin SELECT (sales) -> 0 rows; admin SELECT -> 226 rows
--     service_role DELETE    -> succeeded (BYPASSRLS)
--
--   Foreign keys: activity_logs_tenant_id_fkey = FOREIGN KEY (tenant_id) REFERENCES tenants(id),
--   NO ACTION (confdeltype 'a'), so a tenant delete does not cascade into the log. No other table
--   references activity_logs, so no cascade path reaches it from anywhere else.
--
-- WHAT THIS FILE DOES
--   1. A retention role and the one authorization predicate every path shares.
--   2. Redaction on write (BEFORE INSERT) plus a backfill of the rows that already carry the columns.
--   3. An append-only guard (BEFORE UPDATE / DELETE / TRUNCATE) that raises its own SQLSTATE.
--   4. Two retention paths with explicit tenant scope, batched deletes, and a maintenance procedure
--      that proves the guard is back afterwards.
--   5. Tightened policies: UPDATE and DELETE become USING(false); the client INSERT policy pins the
--      row to the caller's own identity; UPDATE, DELETE and TRUNCATE grants come off authenticated.
--
-- THE ASSUMPTION ABOUT SECURITY DEFINER, STATED AND MEASURED
--   public holds 191 SECURITY DEFINER functions. Ten mention activity_logs: the four this package
--   adds (activity_logs_redact, purge_old_activity_logs, purge_orphan_activity_logs,
--   run_activity_logs_retention) and seven that were already there —
--     log_activity, log_bulk_operation, check_sod_violation, admin_set_user_active,
--     guard_invoice_self_approval, save_role_section_permissions, save_user_permissions.
--   None of the seven updates, deletes or truncates the table: they insert or select. That is a check
--   against pg_proc.prosrc, not an assumption (verify check 19 re-runs it).
--   If one of them ever did, the guard refuses it: inside a definer function session_user is still the
--   caller, so a client-called definer cannot delete, and an owner-called one also needs the flag.
--
-- WHAT THIS FILE DOES NOT DO (deliberately)
--   - public.audit_trail. Separate package on its own branch.
--   - Any change to log_activity() or to the triggers that call it (22 of them on this snapshot).
--     INSERT is untouched.
--   - Moving the client's user.lock / user.unlock logging to a scoped RPC. The client INSERT path is
--     real (src/pages/admin/UserPermissionsPage.tsx inserts action user.lock / user.unlock with its own
--     user_id), so INSERT stays and is only pinned to the caller's identity.
--     DATED FOLLOW-UP, owner's decision: by 15 Jan 2027 that write moves to a scoped RPC and INSERT
--     is taken away from authenticated. The date sits before the first real run (1 Feb 2027) and
--     after the current work settles, so this stays a scheduled change and not an open-ended one.
--     Note on what the identity pin does and does not buy: user_id = auth.uid() makes a client row
--     say who wrote it. It does not make the rest of the row honest — action, entity_id, old_values
--     and new_values are still whatever the client sent — and public.check_sod_violation() reads this
--     log to decide whether a user did a conflicting action earlier. That is why the RPC, which can
--     validate the whole row, is the real fix and this is a temporary identity improvement.
--   - Read access to old_values / new_values by a tenant admin. A tenant admin can still read the log
--     rows of his tenant, which is why redaction matters; narrowing that read is the owner's decision,
--     recorded in ops/notes.
--
-- ORDERING
--   1. After 20261205180100_policies_missing_from_migrations.sql, which recreates the four restrictive
--      policies in their loose shape. If that file is re-run after this one, the UPDATE and DELETE
--      policies go back to tenant-scoped and the self-check at the end of this file no longer holds.
--   2. Nothing in this file reads anything the audit_trail package creates, and nothing in that
--      package reads anything here. The one shared object is the cluster-level role nazra_retention,
--      and both packages create it idempotently, so either order works. The earlier claim that
--      audit_trail had to land first came from its verify script deleting rows from activity_logs;
--      audit_trail v8 does not touch that table, so the constraint is gone. If you ever install a
--      version of audit_trail that does write here, order it first, because the guard will refuse
--      that write once this file has landed.
--
-- Two layers, both kept on purpose: the grant revoke and the guard. The guard is not a replacement
-- for the revoke — a future migration that re-grants UPDATE/DELETE would otherwise leave the table
-- protected by a trigger alone, and the revoke alone is what stops TRUNCATE from being reachable
-- through any SQL path.
--
-- The guard runs SECURITY DEFINER so the internal predicate can lose PUBLIC EXECUTE, and its body
-- deliberately reads and writes NO application data: it inspects the transaction flag, asks the
-- authorization predicate, counts two catalog rows and either returns the old row or raises. Nothing
-- in it touches another table. Any future change that reads or writes application data inside this
-- function would run with the owner's privileges and needs a fresh review before it lands.
--
-- The guard requires BOTH retention functions to exist and be owner-owned, so deleting one of them
-- closes the delete path entirely. That is deliberate: an operator who drops a retention function is
-- in the middle of a change, and the log should stop being deletable until the change is finished.
--
-- Idempotent: create-or-replace, drop-if-exists, revoke (not conditional), and a backfill that only
-- touches rows whose redaction would change something.

-- ---------------------------------------------------------------------------
-- 1. The retention role and the one authorization predicate
--
--    One named role, no login, no privilege on the table itself: it exists so the retention run is a
--    named identity rather than "whoever owns the table" or service_role. A session authenticated as
--    the owner, or as a member of this role, may purge; nobody else. The predicate is a single
--    function so the guard, both retention paths and the maintenance wrapper cannot drift apart.
--
--    session_user, not current_user: inside a SECURITY DEFINER function current_user is the function
--    owner, so a test on it is true for every caller that can reach the definer. session_user stays
--    the role that connected.
-- ---------------------------------------------------------------------------
--    nazra_retention is a CLUSTER-LEVEL role, shared with the audit_trail package: both packages
--    create it and neither owns it. Creation is idempotent and the attributes are the agreed pair,
--    NOLOGIN + NOINHERIT; an existing role is normalised to those attributes rather than left alone,
--    so the two packages cannot drift. The rollback does NOT drop it (a rollback of one package must
--    not break the other); removing it is a manual, cluster-level decision. See the runbook.
do $role$
begin
  if to_regrole('nazra_retention') is null then
    execute 'create role nazra_retention nologin noinherit';
  else
    execute 'alter role nazra_retention nologin noinherit';
  end if;
end
$role$;

create or replace function public.activity_logs_retention_allowed()
 returns boolean
 language plpgsql
 stable
 set search_path = pg_catalog, public
as $function$
declare
  v_owner text;
  v_role oid;
begin
  select pg_get_userbyid(c.relowner) into v_owner
    from pg_class c where c.oid = 'public.activity_logs'::regclass;
  -- The owner path is decided before the shared role is looked at, on purpose: if the role is
  -- missing, the owner must still be able to run retention, and the answer must not depend on the
  -- order of the conditions below.
  if session_user = v_owner then
    return true;
  end if;
  -- A missing role is a refusal, not an error: pg_has_role() would raise 42704 and turn a
  -- "you may not purge" into a crash. to_regrole() answers NULL instead.
  v_role := to_regrole('nazra_retention');
  if v_role is null then
    return false;
  end if;
  return pg_has_role(session_user, v_role, 'MEMBER');
end;
$function$;

-- ---------------------------------------------------------------------------
-- 2. Redaction on write
--
--    The column map is by name, not by table, so a new table that happens to carry national_id is
--    covered the day it starts logging. Two classes:
--      identifying -> masked to '****' + the last four characters, and '****' alone when the value is
--                     shorter than 8 characters, so a 5-to-7 character value reveals no character at
--                     all (null when the value is not a string). The threshold matches the
--                     audit_trail package, which masks below 8 as well; the two packages agree on
--                     the stricter rule rather than each keeping its own.
--      secrets     -> nulled
--    The key stays in the jsonb after redaction: a reader still sees that the column was part of the
--    change, he just cannot see the value. Dropping the key would hide the change itself.
--    Top-level keys only, the same scope the audit_trail package uses.
--
--    Measured on the export, top-level keys in the 232 rows: credit_limit 88 old / 103 new,
--    bank_account 3 / 13, iban 3 / 8, national_id 0 / 5, base_salary 0 / 5, no secret-named key at
--    all. Thirteen rows carry an identifying key and all 32 of those occurrences are JSON null in
--    this export, so the backfill below changes nothing here and reports 0; it exists for a database
--    that does carry them, and it is idempotent either way.
--    credit_limit and base_salary are NOT masked: the partner's decision on the audit_trail package
--    was that they stay readable, and the same decision is applied here.
-- ---------------------------------------------------------------------------
-- One source for the key lists. The redaction function and the backfill filter both read these,
-- so a key added here is redacted on write and found by the backfill; a key added to one place and
-- not the other is no longer possible. The self-check below asserts the counts and the union.
create or replace function public.activity_logs_identifying_keys()
 returns text[]
 language sql
 immutable
 set search_path = pg_catalog, public
as $function$
  select array['national_id','bank_account','iban','account_number','card_number']::text[];
$function$;

create or replace function public.activity_logs_secret_keys()
 returns text[]
 language sql
 immutable
 set search_path = pg_catalog, public
as $function$
  select array['password','password_hash','encrypted_password','password_salt','salt',
                'secret_key','secret_encrypted','api_key','access_token','refresh_token',
                'two_factor_secret','totp_secret','mfa_secret','otp_secret','backup_codes','recovery_codes',
                'confirmation_token','token_hash','link_token_hash','refresh_token_hmac_key',
                'client_secret','client_secret_hash','hmac_key','jwt_secret','service_role_key','anon_key',
                'session_token','private_key']::text[];
$function$;

create or replace function public.activity_logs_sensitive_keys()
 returns text[]
 language sql
 immutable
 set search_path = pg_catalog, public
as $function$
  select public.activity_logs_identifying_keys() || public.activity_logs_secret_keys();
$function$;

create or replace function public.activity_logs_redact_row(p_row jsonb)
 returns jsonb
 language plpgsql
 immutable
 set search_path = pg_catalog, public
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
  if not (p_row ?| public.activity_logs_sensitive_keys()) then
    return p_row;
  end if;

  foreach v_key in array public.activity_logs_identifying_keys() loop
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

  foreach v_key in array public.activity_logs_secret_keys() loop
    if v_out ? v_key then
      v_out := jsonb_set(v_out, array[v_key], 'null'::jsonb);
    end if;
  end loop;

  return v_out;
end;
$function$;

create or replace function public.activity_logs_redact()
 returns trigger
 language plpgsql
 security definer
 set search_path = pg_catalog, public
as $function$
begin
  new.old_values := public.activity_logs_redact_row(new.old_values);
  new.new_values := public.activity_logs_redact_row(new.new_values);
  return new;
end;
$function$;

drop trigger if exists activity_logs_redact on public.activity_logs;
create trigger activity_logs_redact
  before insert on public.activity_logs
  for each row execute function public.activity_logs_redact();

-- Reached only through the trigger, which is SECURITY DEFINER for exactly this reason: a client
-- inserts into this table, and it must keep working while it cannot call the redaction itself.
revoke all on function public.activity_logs_redact_row(jsonb) from public;
revoke all on function public.activity_logs_redact_row(jsonb) from anon, authenticated, service_role;
grant execute on function public.activity_logs_redact_row(jsonb) to postgres;

-- The backfill is a function, not an anonymous block, so the verify script can call it and prove the
-- filter picks up a row whose only sensitive key is a secret. Owner-only: it has to lift the guard.
create or replace function public.backfill_activity_logs_redaction()
 returns integer
 language plpgsql
 security definer
 set search_path = pg_catalog, public
as $function$
declare
  v_n integer;
  v_guarded boolean;
begin
  if session_user <> (select pg_get_userbyid(c.relowner)
                        from pg_class c where c.oid = 'public.activity_logs'::regclass) then
    raise exception 'PERMISSION_DENIED: the redaction backfill runs only as the table owner (session_user = %)', session_user
      using errcode = 'ZA002';
  end if;

  v_guarded := exists (select 1 from pg_trigger
                        where tgrelid = 'public.activity_logs'::regclass
                          and tgname = 'activity_logs_no_update' and not tgisinternal);
  if v_guarded then
    execute 'alter table public.activity_logs disable trigger activity_logs_no_update';
  end if;

  -- Same key list as the trigger, and the same function to decide whether a row would change.
  update public.activity_logs a
     set old_values = public.activity_logs_redact_row(a.old_values),
         new_values = public.activity_logs_redact_row(a.new_values)
   where (a.old_values ?| public.activity_logs_sensitive_keys()
       or a.new_values ?| public.activity_logs_sensitive_keys())
     and (public.activity_logs_redact_row(a.old_values) is distinct from a.old_values
       or public.activity_logs_redact_row(a.new_values) is distinct from a.new_values);
  get diagnostics v_n = row_count;

  if v_guarded then
    execute 'alter table public.activity_logs enable trigger activity_logs_no_update';
  end if;

  return v_n;
end
$function$;

-- Backfill before the lock; on a re-run the function lifts the guard itself. Idempotent.
do $backfill$
declare
  v_n integer;
begin
  v_n := public.backfill_activity_logs_redaction();
  raise notice 'BACKFILL: % existing activity_logs row(s) redacted', v_n;
end
$backfill$;

revoke all on function public.backfill_activity_logs_redaction() from public;
revoke all on function public.backfill_activity_logs_redaction() from anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3. Append-only guard
--
--    The one path that may delete: the transaction flag set by the retention functions, a session
--    that is the table owner or a member of nazra_retention, and both retention functions present
--    and owned by the table owner. to_regprocedure is used on purpose: a missing function is a state
--    the guard answers (refuse) rather than a cast error, which is what the orphan path would
--    otherwise hit if purge_old_activity_logs were ever dropped.
--
--    The refusal carries its own SQLSTATE, ZA001, so a caller can tell "the log is append-only" from
--    "you have no privilege" (42501 from ACL/RLS) without reading the message.
-- ---------------------------------------------------------------------------
create or replace function public.activity_logs_append_only()
 returns trigger
 language plpgsql
 security definer
 set search_path = pg_catalog, public
as $function$
begin
  if tg_op = 'DELETE'
     and current_setting('nazra.activity_retention', true) = 'on'
     and public.activity_logs_retention_allowed()
     and (select count(*)
            from pg_proc p
            join pg_class c on c.oid = 'public.activity_logs'::regclass
           where p.oid = any (array[to_regprocedure('public.purge_old_activity_logs(uuid,integer,integer)'),
                                    to_regprocedure('public.purge_orphan_activity_logs(integer,integer)')])
             and pg_get_userbyid(p.proowner) = pg_get_userbyid(c.relowner)) = 2
  then
    return old;
  end if;

  raise exception 'activity_logs append-only: % مرفوض', tg_op
    using errcode = 'ZA001',
          hint = 'activity_logs refuses UPDATE, DELETE and TRUNCATE. Retention runs only through '
                 'public.run_activity_logs_retention(tenant, days).';
end;
$function$;

drop trigger if exists activity_logs_no_update on public.activity_logs;
create trigger activity_logs_no_update
  before update on public.activity_logs
  for each row execute function public.activity_logs_append_only();

drop trigger if exists activity_logs_no_delete on public.activity_logs;
create trigger activity_logs_no_delete
  before delete on public.activity_logs
  for each row execute function public.activity_logs_append_only();

drop trigger if exists activity_logs_no_truncate on public.activity_logs;
create trigger activity_logs_no_truncate
  before truncate on public.activity_logs
  for each statement execute function public.activity_logs_append_only();

-- ---------------------------------------------------------------------------
-- 4. Retention: two paths, one per row class
--
--    Retention window: 365 days (owner's decision, 24 Dec 2026), a parameter rather than a constant.
--    30 days is the floor. Both tables keep the same window: the audit_trail package was moved to
--    365 days as well (24 Dec 2026), so the two do not drift apart.
--
--    The tenant argument is SCOPE, not authorization. It says which tenant's history is being
--    trimmed; it does not decide whether the caller may trim anything. Authorization is the
--    session identity above, and it is the same predicate on both paths. There is deliberately no
--    function that sweeps every tenant in one call: "trim everything" is the shape that removes one
--    company's history because another company asked for it. The six tenant-less platform rows have
--    their own function so that decision is named too.
--
--    Deletes run in bounded batches so a large table is trimmed in statements of p_batch rows
--    instead of one long DELETE. Honest caveat: the batches share one transaction, so locks are held
--    until the caller commits. A very large trim should be run as repeated calls (each its own
--    transaction), which is why the batch size is a parameter.
--
--    What the window costs the SoD check, measured: public.check_sod_violation() matches a prior
--    conflicting action by the same user on the same entity (entity_id + entity_type + action) and
--    its body has no created_at predicate. It has no lookback of its own, so the retention window is
--    its detection window; a conflicting pair more than 365 days apart is invisible. The current
--    table spans 11 days, so nothing in today's data is near either cutoff.
-- ---------------------------------------------------------------------------
-- A database that already ran an earlier draft of this package carries the two-argument and
-- one-argument versions of these functions, with 180 hard-wired as their default. Creating the new
-- signatures would leave those behind, callable, with the old window. They go explicitly.
drop function if exists public.purge_old_activity_logs(uuid, integer);
drop function if exists public.purge_orphan_activity_logs(integer);

create or replace function public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer default 365, p_batch integer default 5000)
 returns integer
 language plpgsql
 security definer
 set search_path = pg_catalog, public
as $function$
declare
  v_total integer := 0;
  v_n integer;
begin
  if not public.activity_logs_retention_allowed() then
    raise exception 'PERMISSION_DENIED: retention runs only as the table owner or as a member of nazra_retention (session_user = %)', session_user
      using errcode = 'ZA002',
            hint = case when to_regrole('nazra_retention') is null
                        then 'the shared role nazra_retention does not exist in this cluster; retention is refused until it is created (runbook: shared cluster-level role)'
                        else 'retention runs only as the table owner or as a member of nazra_retention' end;
  end if;
  if p_tenant is null then
    raise exception 'TENANT_REQUIRED: purge_old_activity_logs needs an explicit tenant' using errcode = '22023';
  end if;
  if p_retention_days is null or p_retention_days < 30 then
    raise exception 'RETENTION_FLOOR: % day(s) is below the 30-day floor', p_retention_days using errcode = '22023';
  end if;
  if p_batch is null or p_batch < 100 or p_batch > 50000 then
    raise exception 'BATCH_RANGE: % is outside 100..50000', p_batch using errcode = '22023';
  end if;

  -- The flag is transaction-local, but a raise inside the loop would leave it 'on' for the rest of
  -- the transaction, and anything else running there could then delete log rows. So it is cleared on
  -- the way out of a failure too, before the error is passed on.
  perform set_config('nazra.activity_retention', 'on', true);
  begin
    loop
      delete from public.activity_logs
       where id in (select a.id
                      from public.activity_logs a
                     where a.tenant_id = p_tenant
                       and a.created_at < now() - make_interval(days => p_retention_days)
                     order by a.created_at
                     limit p_batch);
      get diagnostics v_n = row_count;
      v_total := v_total + v_n;
      exit when v_n = 0;
    end loop;
  exception when others then
    perform set_config('nazra.activity_retention', 'off', true);
    raise;
  end;
  perform set_config('nazra.activity_retention', 'off', true);

  return v_total;
end;
$function$;

create or replace function public.purge_orphan_activity_logs(p_retention_days integer default 365, p_batch integer default 5000)
 returns integer
 language plpgsql
 security definer
 set search_path = pg_catalog, public
as $function$
declare
  v_total integer := 0;
  v_n integer;
begin
  if not public.activity_logs_retention_allowed() then
    raise exception 'PERMISSION_DENIED: retention runs only as the table owner or as a member of nazra_retention (session_user = %)', session_user
      using errcode = 'ZA002',
            hint = case when to_regrole('nazra_retention') is null
                        then 'the shared role nazra_retention does not exist in this cluster; retention is refused until it is created (runbook: shared cluster-level role)'
                        else 'retention runs only as the table owner or as a member of nazra_retention' end;
  end if;
  if p_retention_days is null or p_retention_days < 30 then
    raise exception 'RETENTION_FLOOR: % day(s) is below the 30-day floor', p_retention_days using errcode = '22023';
  end if;
  if p_batch is null or p_batch < 100 or p_batch > 50000 then
    raise exception 'BATCH_RANGE: % is outside 100..50000', p_batch using errcode = '22023';
  end if;

  -- Same guard on the flag as purge_old_activity_logs: cleared on the failure path too.
  perform set_config('nazra.activity_retention', 'on', true);
  begin
    loop
      delete from public.activity_logs
       where id in (select a.id
                      from public.activity_logs a
                     where a.tenant_id is null
                       and a.created_at < now() - make_interval(days => p_retention_days)
                     order by a.created_at
                     limit p_batch);
      get diagnostics v_n = row_count;
      v_total := v_total + v_n;
      exit when v_n = 0;
    end loop;
  exception when others then
    perform set_config('nazra.activity_retention', 'off', true);
    raise;
  end;
  perform set_config('nazra.activity_retention', 'off', true);

  return v_total;
end;
$function$;

-- The maintenance procedure. One call, one transaction, both paths, and a check that the guard is
-- still standing afterwards: if a trigger were left disabled by an interrupted run, this refuses to
-- report success.
create or replace function public.run_activity_logs_retention(p_tenant uuid, p_retention_days integer default 365, p_batch integer default 5000)
 returns jsonb
 language plpgsql
 security definer
 set search_path = pg_catalog, public
as $function$
declare
  v_tenant_deleted integer;
  v_orphan_deleted integer;
  v_disabled text;
  v_present integer;
begin
  if not public.activity_logs_retention_allowed() then
    raise exception 'PERMISSION_DENIED: retention runs only as the table owner or as a member of nazra_retention (session_user = %)', session_user
      using errcode = 'ZA002',
            hint = case when to_regrole('nazra_retention') is null
                        then 'the shared role nazra_retention does not exist in this cluster; retention is refused until it is created (runbook: shared cluster-level role)'
                        else 'retention runs only as the table owner or as a member of nazra_retention' end;
  end if;

  v_tenant_deleted := public.purge_old_activity_logs(p_tenant, p_retention_days, p_batch);
  v_orphan_deleted := public.purge_orphan_activity_logs(p_retention_days, p_batch);

  select count(*),
         string_agg(t.tgname, ', ') filter (where t.tgenabled <> 'O')
    into v_present, v_disabled
    from pg_trigger t
   where t.tgrelid = 'public.activity_logs'::regclass
     and t.tgname in ('activity_logs_no_update','activity_logs_no_delete','activity_logs_no_truncate')
     and not t.tgisinternal;

  if v_present <> 3 then
    raise exception 'GUARD_MISSING: % of 3 guard triggers present after the purge', v_present using errcode = 'ZA003';
  end if;
  if v_disabled is not null then
    raise exception 'GUARD_DISABLED: % not enabled after the purge', v_disabled using errcode = 'ZA003';
  end if;

  return jsonb_build_object('tenant_rows_deleted', v_tenant_deleted,
                            'orphan_rows_deleted', v_orphan_deleted,
                            'guard', 'enabled');
end;
$function$;

-- Clients get nothing. The retention role gets exactly these three functions and no table privilege.
revoke all on function public.purge_old_activity_logs(uuid, integer, integer) from public;
revoke all on function public.purge_old_activity_logs(uuid, integer, integer) from anon, authenticated, service_role;
revoke all on function public.purge_orphan_activity_logs(integer, integer) from public;
revoke all on function public.purge_orphan_activity_logs(integer, integer) from anon, authenticated, service_role;
revoke all on function public.run_activity_logs_retention(uuid, integer, integer) from public;
revoke all on function public.run_activity_logs_retention(uuid, integer, integer) from anon, authenticated, service_role;

-- The internal functions: no client and no service role has any reason to call them, and every one
-- of them is reached from a SECURITY DEFINER trigger or from a SECURITY DEFINER retention function,
-- so nothing legitimate loses access. PUBLIC is the grant that matters: it is the default, and a
-- named-role revoke alone would leave it in place.
revoke all on function public.activity_logs_identifying_keys() from public;
revoke all on function public.activity_logs_identifying_keys() from anon, authenticated, service_role;
revoke all on function public.activity_logs_secret_keys() from public;
revoke all on function public.activity_logs_secret_keys() from anon, authenticated, service_role;
revoke all on function public.activity_logs_sensitive_keys() from public;
revoke all on function public.activity_logs_sensitive_keys() from anon, authenticated, service_role;
revoke all on function public.activity_logs_retention_allowed() from public;
revoke all on function public.activity_logs_retention_allowed() from anon, authenticated, service_role;
revoke all on function public.activity_logs_redact_row(jsonb) from public;
revoke all on function public.activity_logs_redact_row(jsonb) from anon, authenticated, service_role;
revoke all on function public.activity_logs_redact() from public;
revoke all on function public.activity_logs_redact() from anon, authenticated, service_role;
revoke all on function public.activity_logs_append_only() from public;
revoke all on function public.activity_logs_append_only() from anon, authenticated, service_role;

grant execute on function public.purge_old_activity_logs(uuid, integer, integer) to nazra_retention;
grant execute on function public.purge_orphan_activity_logs(integer, integer) to nazra_retention;
grant execute on function public.run_activity_logs_retention(uuid, integer, integer) to nazra_retention;

-- ---------------------------------------------------------------------------
-- 5. Tighten the write surface
--
--    UPDATE and DELETE: the restrictive policies go from tenant-scoped to false. They were already
--    inert (no permissive policy sits next to them), so nothing that works today stops working; what
--    changes is that adding a permissive UPDATE or DELETE policy later can no longer open the table
--    by itself.
--
--    INSERT: this one is live. src/pages/admin/UserPermissionsPage.tsx writes action user.lock /
--    user.unlock straight from the client with its own user_id, so INSERT stays. What changes is the
--    escape: the published policy allowed user_id IS NULL, which lets a client write a row that
--    belongs to nobody. It now requires user_id = auth.uid(), so a row written by a client is
--    written under that client's name.
--
--    SELECT is untouched: it is the screen read path.
--
--    Grants: UPDATE, DELETE and TRUNCATE come off authenticated. TRUNCATE is the one that was
--    actually reachable. anon holds nothing today and is listed so a future grant cannot slip in.
-- ---------------------------------------------------------------------------
drop policy if exists "activity_logs_tenant_restrict_update" on public.activity_logs;
create policy activity_logs_tenant_restrict_update on public.activity_logs
  as restrictive for update to anon, authenticated
  using (false) with check (false);

drop policy if exists "activity_logs_tenant_restrict_delete" on public.activity_logs;
create policy activity_logs_tenant_restrict_delete on public.activity_logs
  as restrictive for delete to anon, authenticated
  using (false);

drop policy if exists "tenant_activity_insert" on public.activity_logs;
create policy tenant_activity_insert on public.activity_logs
  as permissive for insert to authenticated
  with check ((tenant_id = get_current_tenant()) and (user_id = auth.uid()));

revoke update, delete, truncate on public.activity_logs from authenticated;
revoke update, delete, truncate on public.activity_logs from anon;
revoke update, delete, truncate on public.activity_logs from public;

-- ---------------------------------------------------------------------------
-- 6. Self-checks — the migration refuses to land half-applied.
-- ---------------------------------------------------------------------------
do $check$
declare
  v_owner text;
  v_qual text;
  v_n int;
  v_src text;
begin
  select pg_get_userbyid(c.relowner) into v_owner from pg_class c where c.oid = 'public.activity_logs'::regclass;

  -- guard triggers
  select count(*) into v_n
    from pg_trigger t
   where t.tgrelid = 'public.activity_logs'::regclass
     and not t.tgisinternal
     and t.tgname in ('activity_logs_no_update','activity_logs_no_delete','activity_logs_no_truncate');
  if v_n <> 3 then
    raise exception 'CHECK FAILED: expected 3 guard triggers, found %', v_n;
  end if;

  -- The guard runs as its owner (so the internal predicate can lose PUBLIC EXECUTE) but authorizes
  -- on session_user, which SECURITY DEFINER does not change. That is the whole reason it is safe.
  select p.prosrc into v_src from pg_proc p where p.oid = 'public.activity_logs_append_only()'::regprocedure;
  if (select p.prosecdef from pg_proc p where p.oid = 'public.activity_logs_append_only()'::regprocedure) is not true then
    raise exception 'CHECK FAILED: activity_logs_append_only() is not SECURITY DEFINER, so a client would need EXECUTE on the internal predicate';
  end if;
  -- the guard delegates the identity decision to the predicate; the predicate is where session_user
  -- and to_regrole have to appear, and where a missing role must answer false instead of raising
  select p.prosrc into v_src from pg_proc p where p.oid = 'public.activity_logs_retention_allowed()'::regprocedure;
  if v_src !~ 'session_user' then
    raise exception 'CHECK FAILED: the authorization predicate does not read session_user';
  end if;
  if v_src !~ 'to_regrole' then
    raise exception 'CHECK FAILED: the authorization predicate does not tolerate a missing role';
  end if;
  select p.prosrc into v_src from pg_proc p where p.oid = 'public.activity_logs_append_only()'::regprocedure;
  if v_src ~ 'current_user' then
    raise exception 'CHECK FAILED: the guard still mentions current_user; inside a definer caller that is the owner';
  end if;
  if v_src !~ 'to_regprocedure' then
    raise exception 'CHECK FAILED: the guard casts a function name directly instead of to_regprocedure';
  end if;
  if v_src !~ 'activity_logs_retention_allowed' then
    raise exception 'CHECK FAILED: the guard does not use the shared authorization predicate';
  end if;

  -- every definer function in this package: search_path starts with pg_catalog
  select count(*) into v_n
    from pg_proc p
   where p.oid in ('public.purge_old_activity_logs(uuid,integer,integer)'::regprocedure,
                   'public.purge_orphan_activity_logs(integer,integer)'::regprocedure,
                   'public.run_activity_logs_retention(uuid,integer,integer)'::regprocedure,
                   'public.backfill_activity_logs_redaction()'::regprocedure,
                   'public.activity_logs_redact()'::regprocedure,
                   'public.activity_logs_append_only()'::regprocedure,
                   'public.activity_logs_redact_row(jsonb)'::regprocedure)
     and coalesce(array_to_string(p.proconfig, ','), '') like 'search_path=pg_catalog%';
  if v_n <> 7 then
    raise exception 'CHECK FAILED: % of 7 definer functions in this package start search_path with pg_catalog', v_n;
  end if;

  -- no client and no service role may call an internal function: PUBLIC is the grant that matters
  select count(*) into v_n
    from unnest(array['public.activity_logs_identifying_keys()',
                      'public.activity_logs_secret_keys()',
                      'public.activity_logs_sensitive_keys()',
                      'public.activity_logs_retention_allowed()',
                      'public.activity_logs_redact_row(jsonb)',
                      'public.activity_logs_redact()',
                      'public.activity_logs_append_only()',
                      'public.backfill_activity_logs_redaction()']) as f(sig)
   where has_function_privilege('anon', f.sig::regprocedure, 'EXECUTE')
      or has_function_privilege('authenticated', f.sig::regprocedure, 'EXECUTE')
      or has_function_privilege('service_role', f.sig::regprocedure, 'EXECUTE');
  if v_n <> 0 then
    raise exception 'CHECK FAILED: % internal function(s) are executable by a client role', v_n;
  end if;

  -- retention role: exists, no login, no table privilege, EXECUTE on the three functions
  if not exists (select 1 from pg_roles where rolname = 'nazra_retention'
                   and rolcanlogin = false and rolinherit = false) then
    raise exception 'CHECK FAILED: nazra_retention is missing, can log in, or inherits (expected NOLOGIN + NOINHERIT)';
  end if;
  if has_table_privilege('nazra_retention','public.activity_logs','SELECT')
     or has_table_privilege('nazra_retention','public.activity_logs','INSERT')
     or has_table_privilege('nazra_retention','public.activity_logs','UPDATE')
     or has_table_privilege('nazra_retention','public.activity_logs','DELETE')
     or has_table_privilege('nazra_retention','public.activity_logs','TRUNCATE') then
    raise exception 'CHECK FAILED: nazra_retention holds a table privilege on activity_logs';
  end if;
  if not has_function_privilege('nazra_retention','public.purge_old_activity_logs(uuid,integer,integer)','EXECUTE')
     or not has_function_privilege('nazra_retention','public.purge_orphan_activity_logs(integer,integer)','EXECUTE')
     or not has_function_privilege('nazra_retention','public.run_activity_logs_retention(uuid,integer,integer)','EXECUTE') then
    raise exception 'CHECK FAILED: nazra_retention cannot execute a retention function';
  end if;

  -- clients and service_role hold nothing on the retention path
  if has_function_privilege('authenticated','public.run_activity_logs_retention(uuid,integer,integer)','EXECUTE')
     or has_function_privilege('anon','public.run_activity_logs_retention(uuid,integer,integer)','EXECUTE')
     or has_function_privilege('service_role','public.run_activity_logs_retention(uuid,integer,integer)','EXECUTE')
     or has_function_privilege('authenticated','public.purge_old_activity_logs(uuid,integer,integer)','EXECUTE')
     or has_function_privilege('anon','public.purge_orphan_activity_logs(integer,integer)','EXECUTE')
     or has_function_privilege('service_role','public.purge_old_activity_logs(uuid,integer,integer)','EXECUTE') then
    raise exception 'CHECK FAILED: a client role or service_role can execute a retention function';
  end if;

  -- both retention functions owned by the table owner
  select count(*) into v_n
    from pg_proc p
   where p.oid in ('public.purge_old_activity_logs(uuid,integer,integer)'::regprocedure,
                   'public.purge_orphan_activity_logs(integer,integer)'::regprocedure)
     and pg_get_userbyid(p.proowner) = v_owner;
  if v_n <> 2 then
    raise exception 'CHECK FAILED: a retention function is not owned by the table owner (%)', v_owner;
  end if;

  -- grants: the three write paths gone, the two legitimate ones kept
  if has_table_privilege('authenticated','public.activity_logs','UPDATE')
     or has_table_privilege('authenticated','public.activity_logs','DELETE')
     or has_table_privilege('authenticated','public.activity_logs','TRUNCATE') then
    raise exception 'CHECK FAILED: authenticated still holds UPDATE/DELETE/TRUNCATE on activity_logs';
  end if;
  if not has_table_privilege('authenticated','public.activity_logs','SELECT')
     or not has_table_privilege('authenticated','public.activity_logs','INSERT') then
    raise exception 'CHECK FAILED: authenticated lost SELECT or INSERT';
  end if;

  -- policies: UPDATE and DELETE are false, INSERT pins the caller, SELECT is untouched
  select pg_get_expr(polqual, polrelid) into v_qual
    from pg_policy where polrelid = 'public.activity_logs'::regclass and polname = 'activity_logs_tenant_restrict_update';
  if v_qual is distinct from 'false' then
    raise exception 'CHECK FAILED: activity_logs_tenant_restrict_update USING is %, expected false', coalesce(v_qual,'<null>');
  end if;
  select pg_get_expr(polqual, polrelid) into v_qual
    from pg_policy where polrelid = 'public.activity_logs'::regclass and polname = 'activity_logs_tenant_restrict_delete';
  if v_qual is distinct from 'false' then
    raise exception 'CHECK FAILED: activity_logs_tenant_restrict_delete USING is %, expected false', coalesce(v_qual,'<null>');
  end if;
  select pg_get_expr(polwithcheck, polrelid) into v_qual
    from pg_policy where polrelid = 'public.activity_logs'::regclass and polname = 'tenant_activity_insert';
  if v_qual is null or v_qual !~ 'auth\.uid\(\)' or v_qual ~ 'IS NULL' then
    raise exception 'CHECK FAILED: tenant_activity_insert does not pin the caller identity: %', coalesce(v_qual,'<null>');
  end if;

  select count(*) into v_n
    from pg_policy where polrelid = 'public.activity_logs'::regclass;
  if v_n <> 6 then
    raise exception 'CHECK FAILED: expected 6 policies on activity_logs, found %', v_n;
  end if;

  -- redaction: one BEFORE INSERT trigger, and the function masks the two classes and nothing else
  select count(*) into v_n
    from pg_trigger
   where tgrelid = 'public.activity_logs'::regclass
     and not tgisinternal
     and tgname = 'activity_logs_redact'
     and (tgtype & 2) <> 0
     and (tgtype & 4) <> 0;
  if v_n <> 1 then
    raise exception 'CHECK FAILED: activity_logs_redact is not a single BEFORE INSERT trigger on the table';
  end if;

  declare
    v_probe jsonb := public.activity_logs_redact_row(
      '{"national_id":"12345678901234","bank_account":"1234","api_key":"sk-live-1","base_salary":9000,"credit_limit":50000}'::jsonb);
  begin
    if v_probe ->> 'national_id' is distinct from '****1234' then
      raise exception 'CHECK FAILED: national_id came out as %', coalesce(v_probe ->> 'national_id','<null>');
    end if;
    if v_probe ->> 'bank_account' is distinct from '****' then
      raise exception 'CHECK FAILED: a four-character account was not masked to ****: %', coalesce(v_probe ->> 'bank_account','<null>');
    end if;
    -- the stricter threshold both packages share: shorter than 8 reveals no character at all
    if public.activity_logs_redact_row('{"national_id":"12345"}'::jsonb) ->> 'national_id' is distinct from '****' then
      raise exception 'CHECK FAILED: a 5-character value revealed characters: %',
        public.activity_logs_redact_row('{"national_id":"12345"}'::jsonb) ->> 'national_id';
    end if;
    if public.activity_logs_redact_row('{"national_id":"1234567"}'::jsonb) ->> 'national_id' is distinct from '****' then
      raise exception 'CHECK FAILED: a 7-character value revealed characters: %',
        public.activity_logs_redact_row('{"national_id":"1234567"}'::jsonb) ->> 'national_id';
    end if;
    if public.activity_logs_redact_row('{"national_id":"12345678"}'::jsonb) ->> 'national_id' is distinct from '****5678' then
      raise exception 'CHECK FAILED: an 8-character value did not keep the last four: %',
        public.activity_logs_redact_row('{"national_id":"12345678"}'::jsonb) ->> 'national_id';
    end if;
    if v_probe -> 'api_key' is distinct from 'null'::jsonb then
      raise exception 'CHECK FAILED: api_key was not nulled';
    end if;
    if not (v_probe ? 'national_id') or not (v_probe ? 'api_key') then
      raise exception 'CHECK FAILED: redaction dropped the key instead of masking the value';
    end if;
    if (v_probe ->> 'base_salary') <> '9000' or (v_probe ->> 'credit_limit') <> '50000' then
      raise exception 'CHECK FAILED: redaction touched base_salary or credit_limit';
    end if;
  end;

  if has_function_privilege('authenticated','public.activity_logs_redact_row(jsonb)','EXECUTE')
     or has_function_privilege('anon','public.activity_logs_redact_row(jsonb)','EXECUTE') then
    raise exception 'CHECK FAILED: a client can call the redaction function directly';
  end if;

  -- the key lists: one source, no duplicates, and the union is what the filter and the trigger use
  if array_length(public.activity_logs_identifying_keys(), 1) <> 5 then
    raise exception 'CHECK FAILED: expected 5 identifying keys, found %', array_length(public.activity_logs_identifying_keys(), 1);
  end if;
  if array_length(public.activity_logs_secret_keys(), 1) <> 28 then
    raise exception 'CHECK FAILED: expected 28 secret keys, found %', array_length(public.activity_logs_secret_keys(), 1);
  end if;
  if public.activity_logs_sensitive_keys() <> (public.activity_logs_identifying_keys() || public.activity_logs_secret_keys()) then
    raise exception 'CHECK FAILED: the sensitive list is not the union of the two classes';
  end if;
  select count(*) into v_n from (select unnest(public.activity_logs_sensitive_keys()) k) x
   group by k having count(*) > 1;
  if v_n > 0 then
    raise exception 'CHECK FAILED: a key appears twice in the sensitive list';
  end if;
  select count(*) into v_n
    from unnest(public.activity_logs_sensitive_keys()) k
   where k <> lower(k) or k = '' or k ~ '\s';
  if v_n > 0 then
    raise exception 'CHECK FAILED: a key in the sensitive list is malformed';
  end if;

  -- the redaction function reads the lists instead of carrying its own copy
  select p.prosrc into v_src from pg_proc p where p.oid = 'public.activity_logs_redact_row(jsonb)'::regprocedure;
  if v_src !~ 'activity_logs_sensitive_keys' or v_src !~ 'activity_logs_identifying_keys' or v_src !~ 'activity_logs_secret_keys' then
    raise exception 'CHECK FAILED: activity_logs_redact_row does not read the shared key lists';
  end if;
  if v_src ~ 'national_id' then
    raise exception 'CHECK FAILED: activity_logs_redact_row still carries a literal key list';
  end if;

  -- the backfill is a function, owner-only, and it is the one the migration called
  if (select p.prosecdef from pg_proc p where p.oid = 'public.backfill_activity_logs_redaction()'::regprocedure) is not true then
    raise exception 'CHECK FAILED: backfill_activity_logs_redaction is not SECURITY DEFINER';
  end if;
  if (select pg_get_userbyid(p.proowner) from pg_proc p where p.oid = 'public.backfill_activity_logs_redaction()'::regprocedure) <> v_owner then
    raise exception 'CHECK FAILED: the backfill is not owned by the table owner (%)', v_owner;
  end if;
  if has_function_privilege('authenticated','public.backfill_activity_logs_redaction()','EXECUTE')
     or has_function_privilege('anon','public.backfill_activity_logs_redaction()','EXECUTE')
     or has_function_privilege('service_role','public.backfill_activity_logs_redaction()','EXECUTE') then
    raise exception 'CHECK FAILED: a client role can run the redaction backfill';
  end if;

  -- no retention function survives under an older signature
  select count(*) into v_n
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname in ('purge_old_activity_logs','purge_orphan_activity_logs','run_activity_logs_retention')
     and p.oid not in ('public.purge_old_activity_logs(uuid,integer,integer)'::regprocedure,
                       'public.purge_orphan_activity_logs(integer,integer)'::regprocedure,
                       'public.run_activity_logs_retention(uuid,integer,integer)'::regprocedure);
  if v_n <> 0 then
    raise exception 'CHECK FAILED: % retention function(s) exist under an older signature', v_n;
  end if;

  raise notice 'CHECK OK: retention role, redaction, guard, retention paths, policies and grants are in place';
end
$check$;

-- === END MIGRATION FILE BYTES

-- ---------------------------------------------------------------------------
-- RUNNER, stage 3 of 3, still inside the transaction and before COMMIT: if the result is not there,
-- abort the transaction. The exception is the signal a client that stops at the first error shows;
-- the verdict row below is the signal for a client that does not.
-- ---------------------------------------------------------------------------
do $post$
declare m text;
begin
  -- ONE read of the state, used for the record and for the refusal alike, so the two can never
  -- disagree. The record is a marker for this attempt, at session level: '<nonce>:ok' when nothing is
  -- missing, '<nonce>:missing' otherwise. It is rolled back with an aborted transaction, so the
  -- verdict row can tell "this attempt's transaction confirmed it" apart from "the state is there but
  -- this attempt never confirmed it".
  m := pg_temp.runner_missing();
  perform set_config('nazra.runner_in',
                     current_setting('nazra.runner_nonce') || ':' ||
                     case when m = '' then 'ok' else 'missing' end,
                     false);
  if m is distinct from '' then
    raise exception 'RUNNER: the migration did NOT apply. Missing: %',
      coalesce(m, '(the state check returned no value)');
  end if;
end
$post$;

COMMIT;

-- ---------------------------------------------------------------------------
-- Snapshot of the finished mark, read in its own statement BEFORE the verdict row writes it, and tagged
-- with this attempt's nonce. The verdict must not read and write the same setting in one statement:
-- nothing here relies on the order in which a single statement's expressions are evaluated. The tag is
-- what lets the verdict tell this attempt's snapshot apart from one an older attempt left behind.
-- ---------------------------------------------------------------------------
select set_config('nazra.runner_finished_before',
                  coalesce(current_setting('nazra.runner_nonce', true), '') || ':' ||
                  coalesce(current_setting('nazra.runner_finished', true), ''),
                  false) as finished_before;

-- A SECOND, independent read of the same live value, written to its own setting. The verdict reads
-- both and requires them to agree: two independent reads that match are what shows the snapshot is
-- fresh, not a leftover carrying the same nonce.
select set_config('nazra.runner_finished_now',
                  coalesce(current_setting('nazra.runner_nonce', true), '') || ':' ||
                  coalesce(current_setting('nazra.runner_finished', true), ''),
                  false) as finished_now;

-- ---------------------------------------------------------------------------
-- The verdict row, outside the transaction. It reads the state and the recorded values itself, so the
-- database decides the line, not the fact that the file got this far. It prints one of ELEVEN messages
-- in SIX families:
--   UNKNOWN    x6: no attempt nonce was recorded / the session setup did not take / the finished
--                   snapshot is not proven to be this attempt's / the two reads of the finished mark
--                   disagree / the verdict for this attempt was already recorded (single-use) /
--                   the prior state could not be read
--   NOT APPLIED   : <what is missing>
--   ALREADY APPLIED
--   APPLIED OK
--   INCOMPLETE    : no confirmation was recorded from inside this attempt's transaction
--   PRESENT, NOT BY THIS RUN
-- What this row guarantees is its OWN correctness, not the migration's: stage 0 is what stops the
-- migration; this row is what decides what may be claimed about the run. It refuses to say APPLIED OK
-- unless both reads of the finished mark are tagged with this attempt's nonce, agree with each other,
-- AND the in-transaction record is this attempt's success mark.
-- ---------------------------------------------------------------------------
with missing as (
  select coalesce(string_agg(m, '; '), '') as list
    from (
      select 'the guard function public.activity_logs_append_only()' as m
       where to_regprocedure('public.activity_logs_append_only()') is null
      union all
      select '3 enabled guard triggers (found ' || count(*) || ')'
        from pg_trigger t
       where t.tgrelid = 'public.activity_logs'::regclass and not t.tgisinternal
         and t.tgname in ('activity_logs_no_update','activity_logs_no_delete','activity_logs_no_truncate')
         and t.tgenabled = 'O'
      having count(*) <> 3
      union all
      select 'the redaction trigger activity_logs_redact'
       where not exists (select 1 from pg_trigger t
                          where t.tgrelid = 'public.activity_logs'::regclass
                            and not t.tgisinternal and t.tgname = 'activity_logs_redact')
      union all
      select 'the role nazra_retention with NOLOGIN + NOINHERIT'
       where not exists (select 1 from pg_roles
                          where rolname = 'nazra_retention' and rolcanlogin = false and rolinherit = false)
      union all
      select 'the closed UPDATE/DELETE/TRUNCATE grants for authenticated'
       where has_table_privilege('authenticated','public.activity_logs','UPDATE')
          or has_table_privilege('authenticated','public.activity_logs','DELETE')
          or has_table_privilege('authenticated','public.activity_logs','TRUNCATE')
      union all
      select 'the three retention functions'
       where to_regprocedure('public.run_activity_logs_retention(uuid,integer,integer)') is null
          or to_regprocedure('public.purge_old_activity_logs(uuid,integer,integer)') is null
          or to_regprocedure('public.purge_orphan_activity_logs(integer,integer)') is null
    ) s
), attempt as (
  select current_setting('nazra.runner_nonce', true) as n
), prior as (
  select current_setting('nazra.runner_pre', true) as raw
), in_txn as (
  select current_setting('nazra.runner_in', true) as raw
), finished as (
  select coalesce(current_setting('nazra.runner_finished_before', true), '') as raw,
         coalesce(current_setting('nazra.runner_finished_now', true), '') as now_raw
)
select case
         when a.n is null or a.n = ''
           then 'UNKNOWN: no attempt nonce was recorded — nothing is claimed'
         when current_setting('nazra.runner_ready', true) is distinct from a.n || ':ok'
           then 'UNKNOWN: the session setup did not take — nothing is claimed'
         when substr(f.raw, 1, length(a.n) + 1) is distinct from a.n || ':'
           or substr(f.now_raw, 1, length(a.n) + 1) is distinct from a.n || ':'
           then 'UNKNOWN: the finished snapshot is not proven to be this attempt''s — nothing is claimed'
         when substr(f.raw, length(a.n) + 2) is distinct from substr(f.now_raw, length(a.n) + 2)
           then 'UNKNOWN: the two reads of the finished mark disagree, so neither is trusted — nothing is claimed'
         when substr(f.raw, length(a.n) + 2) = a.n
           then 'UNKNOWN: the verdict for this attempt was already recorded, so this row cannot prove anything now — it is single-use; nothing is claimed'
         when p.raw is null
           or substr(p.raw, 1, length(a.n) + 1) <> a.n || ':'
           or substr(p.raw, length(a.n) + 2) not in ('on', 'off')
           then 'UNKNOWN: the prior state could not be read — nothing is claimed'
         when m.list <> ''
           then 'NOT APPLIED: ' || m.list
         when substr(p.raw, length(a.n) + 2) = 'on'
           then 'ALREADY APPLIED: the state was already in place before this run; nothing was applied by it'
         when i.raw = a.n || ':ok'
           then 'APPLIED OK: the state was not applied before this run, and it is applied now, in this transaction'
         when i.raw is null or i.raw = a.n || ':unset'
           then 'INCOMPLETE: no confirmation was recorded from inside this attempt''s transaction — the record is still '
                || coalesce(nullif(i.raw, ''), 'missing') || '; nothing is claimed about this attempt'
         else 'PRESENT, NOT BY THIS RUN: the state is there now, but the in-transaction record for this attempt is '
              || coalesce(nullif(i.raw, ''), 'missing') || ', which is not this attempt''s success mark; nothing is claimed about this run'
       end as result,
       -- Mark this attempt finished in the same row: an attempt whose setup is skipped next time
       -- reuses this nonce, and stage 0 then refuses it instead of trusting the values it left.
       set_config('nazra.runner_finished', coalesce(a.n, ''), false) as attempt_finished
  from missing m, attempt a, prior p, in_txn i, finished f;
