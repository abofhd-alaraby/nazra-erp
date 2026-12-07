-- Undo 20261208090000: remove the search_path that this migration pinned on
-- public.save_user_permission_changes(uuid, jsonb, jsonb).
--
-- The value alone does not say who wrote it. What keeps the dangerous case from happening is the
-- order of execution: this file only ever runs while it is still the newest word on the function,
-- and it acts on exactly one value, the one it pinned. Anything else is a state this file did not
-- create, and it stops instead of guessing. (In Arabic, as agreed: «القيمة لوحدها مش بتوضّح مين
-- كتبها. اللي بيمسك الحالة الخطر هو ترتيب التنفيذ.»)
--
-- No migration history is consulted, by design: the guard reads the function itself.
--
--   function absent                                   -> SKIPPED, no ALTER
--   proconfig null or empty (nothing pinned)          -> nothing to do, no ALTER
--   proconfig = {search_path=public, pg_temp}          -> RESET search_path
--   any other proconfig                                -> STOP with an error, no ALTER
--
-- The SELECT at the end prints proconfig on every path that gets that far, so the state after
-- running this file is visible rather than assumed.

do $rollback$
declare
  v_oid oid;
  v_cfg text[];
begin
  v_oid := to_regprocedure('public.save_user_permission_changes(uuid, jsonb, jsonb)');

  if v_oid is null then
    raise notice 'SKIPPED: public.save_user_permission_changes(uuid, jsonb, jsonb) does not exist';
    return;
  end if;

  select p.proconfig into v_cfg from pg_proc p where p.oid = v_oid;

  if v_cfg is null or cardinality(v_cfg) = 0 then
    raise notice 'NOTHING TO DO: search_path is not set on this function, so nothing is pinned';
    return;
  end if;

  if v_cfg = array['search_path=public, pg_temp'] then
    alter function public.save_user_permission_changes(uuid, jsonb, jsonb)
      reset search_path;
    raise notice 'RESET: removed the search_path pinned by 20261208090000';
    return;
  end if;

  raise exception 'STOPPED: unexpected proconfig on public.save_user_permission_changes(uuid, jsonb, jsonb): %', v_cfg
    using hint = 'This is not the value 20261208090000 pinned. Inspect the function before rolling anything back.';
end
$rollback$;

select p.proname,
       pg_get_function_identity_arguments(p.oid) as args,
       p.proconfig as config
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public'
   and p.proname = 'save_user_permission_changes';
