-- Undo 20261208090000: drop the pinned search_path from save_user_permission_changes.
--
-- Conditional on purpose: a rollback must never undo work that a later migration owns. Same guard
-- shape as the v6 acl package's rollback, so the two behave the same way under the same conditions.
--
--   * supabase_migrations.schema_migrations is absent        -> SKIPPED, no ALTER
--   * the function itself is absent                          -> SKIPPED, no ALTER
--   * the highest applied version is above 20261208090000    -> SKIPPED, no ALTER
--   * otherwise                                              -> reset search_path
--
-- btrim() and the 1-18 digit filter are load-bearing, not decoration: a version stored with padding
-- would otherwise be skipped by the comparison and a newer migration's work wiped, and a 19-digit
-- value would raise "bigint out of range" instead of being skipped.
--
-- The SELECT at the end prints proconfig on every path, the skipped ones included, so what this
-- file did is visible in the result instead of assumed.

do $rollback$
declare
  v_max bigint;
begin
  if to_regclass('supabase_migrations.schema_migrations') is null then
    raise notice 'SKIPPED: supabase_migrations.schema_migrations is absent, nothing to compare against';
    return;
  end if;

  if to_regprocedure('public.save_user_permission_changes(uuid, jsonb, jsonb)') is null then
    raise notice 'SKIPPED: public.save_user_permission_changes(uuid, jsonb, jsonb) does not exist';
    return;
  end if;

  select max(btrim(version)::bigint)
    into v_max
    from supabase_migrations.schema_migrations
   where btrim(version) ~ '^[0-9]{1,18}$';

  if v_max is not null and v_max > 20261208090000 then
    raise notice 'SKIPPED: applied version % is newer than 20261208090000, leaving search_path alone', v_max;
    return;
  end if;

  alter function public.save_user_permission_changes(uuid, jsonb, jsonb)
    reset search_path;

  raise notice 'RESET: search_path removed from public.save_user_permission_changes';
end
$rollback$;

select p.proname,
       pg_get_function_identity_arguments(p.oid) as args,
       p.proconfig as config
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public'
   and p.proname = 'save_user_permission_changes';
