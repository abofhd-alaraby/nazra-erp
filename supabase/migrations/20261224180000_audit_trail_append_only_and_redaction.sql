-- 20261224180000  audit_trail: append-only guard + redaction of sensitive columns before write
--
-- MEASURED on the published export of 24 Dec 2026 03:37 EET (read-only session,
-- archive sha256 f4ccd6d7184314a7916201960ab4ffc73182ff715850e905ecfda91daa795f53):
--
--   audit_trail carries exactly one trigger: set_tenant_id_default BEFORE INSERT.
--   Nothing blocks UPDATE, DELETE or TRUNCATE. 204 rows today.
--   Grants: authenticated = SELECT only. service_role and postgres = every privilege,
--   and service_role bypasses RLS. Four policies exist on the table, tenant-scoped,
--   including UPDATE and DELETE: inert today, but they open the moment a future
--   GRANT lands.
--
--   The pattern already exists on public.migration_log:
--     migration_log_append_only()  — raises on every call, never returns NULL
--     migration_log_no_update / migration_log_no_delete / migration_log_no_truncate
--   This file copies that pattern to audit_trail, trigger for trigger.
--
-- WHAT THIS FILE DOES
--   1. Append-only guard on public.audit_trail: no_update (BEFORE UPDATE, row),
--      no_delete (BEFORE DELETE, row), no_truncate (BEFORE TRUNCATE, statement).
--      The guard raises; it never returns NULL to silently swallow the write.
--   2. Redaction of sensitive columns inside before_value / after_value, applied by a
--      BEFORE INSERT trigger. The log keeps who changed what and when; it stops being
--      a second permanent copy of national IDs, bank accounts and IBANs.
--   3. The same redaction on public.activity_logs (old_values / new_values), because
--      that table is written by log_activity() from 20+ tables — including employees,
--      suppliers and customers — and it is the log the admin screens actually read.
--      Without this block the same identifiers stay in plain text one table over.
--
-- ONE CONSEQUENCE, DELIBERATE
--   public.purge_old_audit_records() deletes audit rows older than 180 days and would
--   now raise. It is rewritten here to open exactly one dedicated path: a
--   transaction-local flag that the guard honours only when the DELETE runs as the
--   table owner, inside that SECURITY DEFINER function. TRUNCATE is never allowed,
--   and no other caller can use the path.
--
-- ORDERING: after 20261216145000. No dependency on any pending package.

-- ---------------------------------------------------------------------------
-- 1. Append-only guard — same shape as migration_log_append_only()
-- ---------------------------------------------------------------------------
create or replace function public.audit_trail_append_only()
 returns trigger
 language plpgsql
 set search_path to 'public'
as $function$
begin
  -- The single dedicated path: public.purge_old_audit_records() sets this flag for its
  -- own transaction and runs as the table owner. A client can set the same flag, but
  -- current_user is then its own role, not the owner, so the DELETE is still refused.
  -- TRUNCATE never takes this branch.
  if tg_op = 'DELETE'
     and current_setting('nazra.audit_retention', true) = 'on'
     and current_user = (select pg_get_userbyid(c.relowner)
                           from pg_class c
                          where c.oid = 'public.audit_trail'::regclass)
  then
    return old;
  end if;

  raise exception 'audit_trail append-only: % مرفوض', tg_op;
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
-- 2. Retention keeps its one path
--    Body identical to the measured version except for the flag around the DELETE.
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
-- 3. Redaction map
--
--    Name-based on purpose: the column list is the same wherever it appears, so a
--    table added to audit coverage later is covered the day it is added, with no
--    second file to remember.
--
--    mask4  — long identifiers. Keep the last 4 characters so an auditor can match a
--             specific record; drop the rest so the log is not a harvestable copy.
--             national_id, bank_account, iban, account_number, card_number
--    drop   — credentials and key material. Never retained, not even masked: a stored
--             secret is an attack surface, and the log has no use for it.
--             secret_key, secret_encrypted, password, password_hash, api_key,
--             access_token, refresh_token, private_key
--    keep   — everything else, including amounts, statuses, dates, document numbers,
--             names, tax numbers, phone, email, address, birth_date and ip_address.
--             The audit exists to prove the money trail and the change of a
--             counterparty's contact data; masking those removes its only value.
--             The full per-column reasoning is in the package report.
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
        'secret_key','secret_encrypted','password','password_hash','api_key',
        'access_token','refresh_token','private_key']) then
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
        if length(v_txt) <= 4 then
          v_out := jsonb_set(v_out, array[v_key], to_jsonb('****'::text));
        else
          v_out := jsonb_set(v_out, array[v_key], to_jsonb('****' || right(v_txt, 4)));
        end if;
      end if;
    end if;
  end loop;

  foreach v_key in array array[
    'secret_key','secret_encrypted','password','password_hash','api_key',
    'access_token','refresh_token','private_key'] loop
    if v_out ? v_key then
      v_out := jsonb_set(v_out, array[v_key], 'null'::jsonb);
    end if;
  end loop;

  return v_out;
end;
$function$;

-- audit_trail: before_value / after_value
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

drop trigger if exists audit_trail_redact on public.audit_trail;
create trigger audit_trail_redact
  before insert on public.audit_trail
  for each row execute function public.audit_trail_redact();

-- activity_logs: old_values / new_values (same map, same function)
create or replace function public.activity_logs_redact()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
begin
  new.old_values := public.audit_redact_row(new.old_values);
  new.new_values := public.audit_redact_row(new.new_values);
  return new;
end;
$function$;

drop trigger if exists activity_logs_redact on public.activity_logs;
create trigger activity_logs_redact
  before insert on public.activity_logs
  for each row execute function public.activity_logs_redact();

-- The redaction function is only ever reached through the two trigger wrappers, which
-- are SECURITY DEFINER for exactly this reason: `authenticated` holds INSERT on
-- public.activity_logs, and a client that inserts there must keep working. EXECUTE is
-- taken away from clients; the wrappers run as the owner and keep it.
revoke all on function public.audit_redact_row(jsonb) from public;
revoke all on function public.audit_redact_row(jsonb) from anon, authenticated;
grant execute on function public.audit_redact_row(jsonb) to postgres, service_role;

-- ---------------------------------------------------------------------------
-- 4. Self-checks — refuse to finish on a half-applied state
-- ---------------------------------------------------------------------------
do $chk$
declare
  v_missing text;
begin
  select string_agg(want.tbl || '.' || want.tgname, ', ')
    into v_missing
    from (values
            ('audit_trail',   'audit_trail_no_update',   'UPDATE'),
            ('audit_trail',   'audit_trail_no_delete',   'DELETE'),
            ('audit_trail',   'audit_trail_no_truncate', 'TRUNCATE'),
            ('audit_trail',   'audit_trail_redact',      'INSERT'),
            ('activity_logs', 'activity_logs_redact',    'INSERT')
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

  if public.audit_redact_row('{"national_id":"29001011234567","name":"x"}'::jsonb) ->> 'national_id'
       is distinct from '****4567' then
    raise exception 'CHECK FAILED: redaction does not mask national_id as expected';
  end if;

  if public.audit_redact_row('{"bank_account":"123","name":"x"}'::jsonb) ->> 'bank_account'
       is distinct from '****' then
    raise exception 'CHECK FAILED: redaction does not mask a short value as expected';
  end if;

  if public.audit_redact_row('{"name":"x","total_amount":10}'::jsonb)
       is distinct from '{"name":"x","total_amount":10}'::jsonb then
    raise exception 'CHECK FAILED: redaction altered a row with no sensitive column';
  end if;

  raise notice 'CHECK OK: append-only guard + redaction in place';
end
$chk$;
