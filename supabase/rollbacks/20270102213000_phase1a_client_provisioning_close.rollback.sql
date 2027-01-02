-- تراجع 20270102213000_phase1a_client_provisioning_close.sql
-- بيرجّع provision_tenant لنص المنشورة بالظبط وبمنحها القديم (authenticated +
-- service_role)، وبيشيل platform_provision_tenant.

drop function if exists public.platform_provision_tenant(uuid, text, text, text, integer);

CREATE OR REPLACE FUNCTION public.provision_tenant(_company_name text, _owner_full_name text DEFAULT NULL::text, _slug text DEFAULT NULL::text, _trial_days integer DEFAULT 14)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if auth.uid() is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501';
  end if;
  return private.provision_tenant_core(auth.uid(), _company_name, _owner_full_name, _slug, _trial_days);
end
$function$;

revoke all on function public.provision_tenant(text, text, text, integer) from public, anon;
grant execute on function public.provision_tenant(text, text, text, integer) to authenticated, service_role;

do $rb$
begin
  if not has_function_privilege('authenticated', 'public.provision_tenant(text,text,text,integer)', 'EXECUTE') then
    raise exception 'ROLLBACK_20270102213000: المنح القديم مرجعش';
  end if;
  if to_regprocedure('public.platform_provision_tenant(uuid,text,text,text,integer)') is not null then
    raise exception 'ROLLBACK_20270102213000: platform_provision_tenant لسه موجودة';
  end if;
  raise notice 'ROLLBACK_20270102213000: رجع provision_tenant للمنشورة، وplatform_provision_tenant اتشالت';
end
$rb$;
