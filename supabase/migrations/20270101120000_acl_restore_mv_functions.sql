-- =====================================================================
-- ACL restore: get_inventory_valuation_mv / get_sales_summary_mv
--
-- A migration that did `drop function` + `create function` reset both
-- functions' ACL to the Postgres default, which for a function is
-- EXECUTE to PUBLIC — silently undoing 20261204089000_revoke_public_execute.
--
-- This restores the intended shape: no PUBLIC, no anon; authenticated and
-- service_role may execute. It is safe whether or not PUBLIC is currently
-- granted: revoking from a role that does not hold the grant is a no-op.
-- No begin/commit inside the file.
-- =====================================================================
do $pre$
declare _missing text;
begin
  select string_agg(n, ', ') into _missing
  from (select 'public.get_inventory_valuation_mv()' as n
        union all select 'public.get_sales_summary_mv()') f
  where to_regprocedure(n) is null;
  if _missing is not null then
    raise exception 'ACL FIX ABORTED: الدوال دي مش موجودة: % — مفيش تغيير.', _missing;
  end if;
  raise notice 'ACL preflight: الدالتين موجودتين.';
end $pre$;

revoke execute on function public.get_inventory_valuation_mv() from public;
revoke execute on function public.get_inventory_valuation_mv() from anon;
grant  execute on function public.get_inventory_valuation_mv() to authenticated;
grant  execute on function public.get_inventory_valuation_mv() to service_role;

revoke execute on function public.get_sales_summary_mv() from public;
revoke execute on function public.get_sales_summary_mv() from anon;
grant  execute on function public.get_sales_summary_mv() to authenticated;
grant  execute on function public.get_sales_summary_mv() to service_role;

do $post$
declare r record; _bad int := 0;
begin
  for r in
    select p.proname, coalesce(array_to_string(p.proacl, ' , '), '(default)') as acl,
           exists (select 1 from unnest(p.proacl) a where a::text like '=X/%') as public_exec
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname in ('get_inventory_valuation_mv', 'get_sales_summary_mv')
  loop
    if r.public_exec then
      raise exception 'ACL POST-CHECK FAILED: % لسه PUBLIC execute', r.proname;
      _bad := _bad + 1;
    end if;
    raise notice 'ACL post-check: % → %', r.proname, r.acl;
  end loop;
end $post$;
