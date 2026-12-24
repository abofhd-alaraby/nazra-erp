-- ROLLBACK for 20261224180000_audit_trail_append_only_and_redaction.sql
--
-- Returns the database to the state measured on the 24 Dec 2026 03:37 export:
--   audit_trail    — one trigger left (set_tenant_id_default BEFORE INSERT), no guard,
--                    before_value / after_value written raw again.
--   activity_logs  — old_values / new_values written raw again.
--   purge_old_audit_records() — original body, no flag around the DELETE.
--
-- Safe to run whether or not the migration was applied (every step is IF EXISTS).
-- It does not touch rows: nothing is deleted, and no already-redacted value is
-- restored (the raw values are gone by design; re-read them from the source tables).

-- 1. guards
drop trigger if exists audit_trail_no_update   on public.audit_trail;
drop trigger if exists audit_trail_no_delete   on public.audit_trail;
drop trigger if exists audit_trail_no_truncate on public.audit_trail;

-- 2. redaction
drop trigger if exists audit_trail_redact   on public.audit_trail;
drop trigger if exists activity_logs_redact on public.activity_logs;

drop function if exists public.audit_trail_redact();
drop function if exists public.activity_logs_redact();
drop function if exists public.audit_redact_row(jsonb);
drop function if exists public.audit_trail_append_only();

-- 3. retention: original body, verbatim from the measured export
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

-- 4. self-check: back to exactly the measured shape
do $chk$
declare
  v_left text;
begin
  select string_agg(t.tgname, ', ') into v_left
    from pg_trigger t
   where not t.tgisinternal
     and t.tgrelid in ('public.audit_trail'::regclass, 'public.activity_logs'::regclass)
     and t.tgname in ('audit_trail_no_update','audit_trail_no_delete','audit_trail_no_truncate',
                      'audit_trail_redact','activity_logs_redact');
  if v_left is not null then
    raise exception 'ROLLBACK INCOMPLETE: trigger(s) still present: %', v_left;
  end if;

  if to_regprocedure('public.audit_redact_row(jsonb)') is not null
     or to_regprocedure('public.audit_trail_append_only()') is not null then
    raise exception 'ROLLBACK INCOMPLETE: guard/redaction function(s) still present';
  end if;

  raise notice 'ROLLBACK OK: audit_trail is back to set_tenant_id_default only; purge has no flag';
end
$chk$;
