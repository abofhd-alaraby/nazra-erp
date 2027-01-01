-- rollback to the 365-day body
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
