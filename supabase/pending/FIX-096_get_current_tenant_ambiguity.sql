-- FIX-096 (PENDING, NOT APPLIED, DESIGN FOR REVIEW): get_current_tenant() must not choose silently when a user has more than one default membership.
-- Live definition saved before any change: /downloads/get_current_tenant-LIVE-before.txt (md5 8d2b5bdc38b00c73ce85b4d1cb97c2a3, 2026-12-04 15:04 EET).
-- Today the unique partial index user_tenants_one_default_per_user makes count > 1 impossible; this guard only matters if that index is removed.
-- Blast radius (measured, read-only): referenced in 676 RLS policy expressions (pg_policy), 70 function bodies (public+private), 6 column defaults.
-- Any error here would break all of them: apply only in the FIX-092 window with the posting smoke test straight after.
CREATE OR REPLACE FUNCTION public.get_current_tenant()
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_tenant uuid;
  v_count integer;
begin
  if auth.uid() is not null and not public.is_active_member(auth.uid()) then
    raise exception 'ACCOUNT_INACTIVE' using errcode = '42501',
      hint = 'الحساب موقوف. راجع مدير النظام.';
  end if;

  select count(*), min(ut.tenant_id::text)::uuid into v_count, v_tenant
  from public.user_tenants ut
  where ut.user_id = auth.uid() and ut.is_default = true;

  if v_count > 1 then
    raise exception 'TENANT_AMBIGUOUS' using errcode = 'P0001',
      hint = 'More than one default tenant for this user.';
  end if;

  return v_tenant;
end
$function$;
-- Rollback: re-create the saved live definition above.
-- Tests before apply (BEGIN..ROLLBACK, test tenant): one default -> same tenant as before; zero rows -> null (as before); suspended user -> 42501 (as before);
-- two defaults (index dropped inside the transaction) -> TENANT_AMBIGUOUS; posting smoke test after.
