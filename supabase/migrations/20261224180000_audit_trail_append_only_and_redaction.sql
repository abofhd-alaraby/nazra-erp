-- 20261224180000  audit_trail: append-only guard + redaction of sensitive columns before write
--
-- MEASURED on the published export of 24 Dec 2026 03:37 EET (read-only session,
-- archive sha256 f4ccd6d7184314a7916201960ab4ffc73182ff715850e905ecfda91daa795f53),
-- restored into a throwaway PostgreSQL 17.12 cluster. Nothing in this file was measured
-- against the published database itself.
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
--   So on the published table the UPDATE and DELETE policies are tenant-scoped, not USING(false);
--   they are inert only because authenticated holds no UPDATE or DELETE grant. The repo at
--   c937f3ee carries the older shape, where UPDATE and DELETE are USING(false): the two
--   differ, and the published shape is the one that matters if a grant ever lands.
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
--   1. Redacts the 13 existing audit_trail rows that still carry a sensitive column, before the
--      guard exists. After step 3 an UPDATE can never run again, so this has to come first.
--   2. Append-only guard: no_update (BEFORE UPDATE row), no_delete (BEFORE DELETE row),
--      no_truncate (BEFORE TRUNCATE statement). It raises with a distinct SQLSTATE and a hint.
--   3. Rewrites purge_old_audit_records() to open the one dedicated delete path.
--   4. Redaction of sensitive columns in before_value / after_value on INSERT.
--   5. Company deletion: archive_tenant() — a soft delete that closes access and keeps history —
--      and removal of the client policy that allowed a hard DELETE on public.tenants.
--
-- OUT OF SCOPE, DELIBERATELY: public.activity_logs. It carries the same full-row copies in
-- old_values / new_values, and 13 of its rows carry the same sensitive columns, but it is not
-- touched here. It is a separate follow-up with its own retention decision and grants change.
--
-- ORDERING: after 20261216145000. No dependency on any pending package.

-- ---------------------------------------------------------------------------
-- 1. Redaction map
--
--    Name-based on purpose: the same column name is covered wherever it appears, so a table
--    added to audit coverage later is covered the day it is added.
--
--    mask4  — long identifiers. Keep the last 4 characters so an auditor can match a record;
--             drop the rest so the log is not a harvestable copy. Values shorter than 8
--             characters are masked whole, because "last four" of a short value is the value.
--    drop   — credentials and key material, set to null. Never retained, not even masked.
--    keep   — everything else: amounts, statuses, dates, document numbers, names, tax numbers,
--             phone, email, address, birth_date, ip_address. The audit exists to prove the
--             money trail and who changed a counterparty's data; masking those removes its
--             only value. Who may read them is the SELECT policy's job, asserted in step 6.
-- ---------------------------------------------------------------------------
create or replace function public.audit_redact_row(p_row jsonb)
 returns jsonb
 language plpgsql
 immutable
 set search_path to 'public'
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
  if not (p_row ?| array[
        'national_id','bank_account','iban','account_number','card_number',
        'secret_key','secret_encrypted','backup_codes','recovery_codes',
        'totp_secret','mfa_secret','otp_secret',
        'password','password_hash','api_key','access_token','refresh_token','private_key']) then
    return p_row;
  end if;

  foreach v_key in array array[
    'national_id','bank_account','iban','account_number','card_number'] loop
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

  foreach v_key in array array[
    'secret_key','secret_encrypted','backup_codes','recovery_codes',
    'totp_secret','mfa_secret','otp_secret',
    'password','password_hash','api_key','access_token','refresh_token','private_key'] loop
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
 set search_path to 'public'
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
   where a.before_value ?| array['national_id','bank_account','iban','account_number','card_number',
                                  'secret_key','secret_encrypted','backup_codes','recovery_codes',
                                  'totp_secret','mfa_secret','otp_secret']
      or a.after_value  ?| array['national_id','bank_account','iban','account_number','card_number',
                                  'secret_key','secret_encrypted','backup_codes','recovery_codes',
                                  'totp_secret','mfa_secret','otp_secret'];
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
 set search_path to 'public'
as $function$
begin
  -- The single dedicated path: public.purge_old_audit_records() sets this flag for its own
  -- transaction and runs as the table owner. Three things must all hold, and each is checked
  -- rather than assumed: the caller holds EXECUTE on the retention function, the caller is the
  -- table owner, and the retention function is owned by that same owner. A client can set the
  -- flag, but it fails all three. TRUNCATE never takes this branch.
  if tg_op = 'DELETE'
     and current_setting('nazra.audit_retention', true) = 'on'
     and has_function_privilege(current_user, 'public.purge_old_audit_records()', 'EXECUTE')
     and current_user = (select pg_get_userbyid(c.relowner)
                           from pg_class c
                          where c.oid = 'public.audit_trail'::regclass)
     and exists (select 1
                   from pg_proc p
                   join pg_class c on c.oid = 'public.audit_trail'::regclass
                  where p.oid = 'public.purge_old_audit_records()'::regprocedure
                    and pg_get_userbyid(p.proowner) = pg_get_userbyid(c.relowner))
  then
    return old;
  end if;

  raise exception 'audit_trail append-only: % مرفوض', tg_op
    using errcode = '42501',
          hint = 'audit_trail refuses UPDATE, DELETE and TRUNCATE. Retention runs only through '
                 'public.purge_old_audit_records(); deleting a company means public.archive_tenant().';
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
--    Body identical to the published one except for the flag around the DELETE.
--    The published body this replaces, as recorded from the 24 Dec restore:
--      BEGIN
--        DELETE FROM public.audit_trail WHERE created_at < now() - interval '180 days';
--      END;
--      prosrc sha256 = 674e6754063ccc204fbcb21eca4cb720fdc453dffa21e9eb9ce5d291b331f592
--      prosrc bytes  = 93
--    That is the hash a later reader compares against to prove this package did not regress
--    the function beyond the flag.
--    The global sweep with no tenant filter is unchanged on purpose: it is the published
--    behavior and changing it here would hide a decision. It is recorded as an open question.
-- ---------------------------------------------------------------------------
create or replace function public.purge_old_audit_records()
 returns void
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
begin
  perform set_config('nazra.audit_retention', 'on', true);
  delete from public.audit_trail where created_at < now() - interval '180 days';
  perform set_config('nazra.audit_retention', 'off', true);
end;
$function$;

-- ---------------------------------------------------------------------------
-- 5. Redaction on write
-- ---------------------------------------------------------------------------
drop trigger if exists audit_trail_redact on public.audit_trail;
create trigger audit_trail_redact
  before insert on public.audit_trail
  for each row execute function public.audit_trail_redact();

-- Reached only through the SECURITY DEFINER wrapper above; take it away from clients.
revoke all on function public.audit_redact_row(jsonb) from public;
revoke all on function public.audit_redact_row(jsonb) from anon, authenticated;
grant execute on function public.audit_redact_row(jsonb) to postgres, service_role;

-- ---------------------------------------------------------------------------
-- 6. Company deletion
--
--    The published path that reaches audit_trail is a client DELETE on public.tenants, allowed by
--    the permissive policy "Platform admins can delete tenants"
--    (EXISTS (SELECT 1 FROM platform_admins WHERE user_id = auth.uid())), cascading through
--    audit_trail_tenant_id_fkey ON DELETE CASCADE. There is no companies table and no function
--    that deletes a tenant. platform_admins holds no rows today, so that path is already
--    unreachable in practice — but it is the path the guard would abort, so it is closed here
--    rather than left as a trap.
--
--    Replacement: a soft delete that keeps the history and closes access. Suspending a tenant
--    through the existing toggle_tenant_status() only flips tenants.is_active, and nothing in
--    RLS or get_current_tenant() reads that column, so it does not block anyone — and that
--    function cannot even run as published: it calls is_platform_admin() with no argument, while
--    the deployed signature is is_platform_admin(_user_id uuid). archive_tenant() below is the
--    path that works: it flips tenants.is_active and also deactivates the tenant's members'
--    profiles, which is_active_member() and get_current_tenant() do enforce (ACCOUNT_INACTIVE).
-- ---------------------------------------------------------------------------
drop policy if exists "Platform admins can delete tenants" on public.tenants;

create or replace function public.archive_tenant(p_tenant uuid)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare
  v_members int := 0;
begin
  -- Two callers, both named: a platform admin (the product path) and the table owner (the
  -- deploy/admin path, the same escape the retention flag uses). Nothing else.
  if not (public.is_platform_admin(auth.uid())
          or current_user = (select pg_get_userbyid(c.relowner)
                               from pg_class c
                              where c.oid = 'public.tenants'::regclass)) then
    raise exception 'PERMISSION_DENIED: not a platform admin' using errcode = '42501';
  end if;

  if not exists (select 1 from public.tenants t where t.id = p_tenant) then
    raise exception 'TENANT_NOT_FOUND' using errcode = '22023';
  end if;

  update public.tenants
     set is_active = false, updated_at = now()
   where id = p_tenant and is_active;

  update public.profiles p
     set is_active = false
    from public.user_tenants ut
   where ut.tenant_id = p_tenant
     and p.id = ut.user_id
     and p.is_active;
  get diagnostics v_members = row_count;

  insert into public.platform_audit_logs (admin_id, action, target_type, target_id, details)
  values (auth.uid(), 'archive_tenant', 'tenant', p_tenant::text,
          jsonb_build_object('members_deactivated', v_members,
                             'audit_rows_kept', (select count(*) from public.audit_trail
                                                  where tenant_id = p_tenant)));

  return jsonb_build_object('tenant_id', p_tenant, 'members_deactivated', v_members);
end;
$function$;

revoke all on function public.archive_tenant(uuid) from public, anon;
grant execute on function public.archive_tenant(uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 7. Self-checks — refuse to finish on a half-applied or mis-owned state
-- ---------------------------------------------------------------------------
do $chk$
declare
  v_missing text;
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
  if public.audit_redact_row('{"national_id":"29001011234567","name":"x"}'::jsonb) ->> 'national_id'
       is distinct from '****4567' then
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
     or has_function_privilege('anon', 'public.purge_old_audit_records()', 'EXECUTE') then
    raise exception 'CHECK FAILED: purge_old_audit_records is executable by a client role; '
                    'the retention path would be open to every logged-in user';
  end if;

  if not exists (select 1
                   from pg_proc p
                   join pg_class c on c.oid = 'public.audit_trail'::regclass
                  where p.oid = 'public.purge_old_audit_records()'::regprocedure
                    and pg_get_userbyid(p.proowner) = pg_get_userbyid(c.relowner)) then
    raise exception 'CHECK FAILED: purge_old_audit_records and audit_trail have different owners; '
                    'the retention path would stop working at the first retention run';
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

  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                  where n.nspname = 'public' and p.proname = 'archive_tenant') then
    raise exception 'CHECK FAILED: public.archive_tenant(uuid) is missing';
  end if;

  raise notice 'CHECK OK: guard, backfill, redaction and the archive path are in place';
end
$chk$;
