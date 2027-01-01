-- H22-v1e: audit retention 365d -> 1825d (5 years), per Mohamed's decision 2026-12-28.
-- Retention is 5 years, matching his decision of 28 Dec 2026.
-- This function is deliberately NOT scheduled and has NO trigger: deletion is a human decision,
-- not an automatic job. Running it by hand is the only way it ever executes.
create or replace function public.purge_old_audit_records()
returns void
language plpgsql
security definer
set search_path to 'pg_catalog'
as $function$
begin
  perform set_config('nazra.audit_retention', 'on', true);
  delete from public.audit_trail where created_at < now() - interval '1825 days';
  perform set_config('nazra.audit_retention', 'off', true);
end;
$function$;
