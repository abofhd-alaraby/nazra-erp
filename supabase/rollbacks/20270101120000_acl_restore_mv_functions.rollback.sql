-- =====================================================================
-- ACL rollback. This undoes the grants the fix added (service_role) and
-- returns both functions to the state they were in before it ran.
--
-- It does NOT re-grant EXECUTE to PUBLIC. Re-opening a function to every role
-- is not something a rollback should do silently: if you need the old state
-- back, run `grant execute on function public.<name>() to public;` yourself
-- and say so in the migration log.
-- =====================================================================
do $pre$
declare _missing text;
begin
  select string_agg(n, ', ') into _missing
  from (select 'public.get_inventory_valuation_mv()' as n
        union all select 'public.get_sales_summary_mv()') f
  where to_regprocedure(n) is null;
  if _missing is not null then
    raise exception 'ACL ROLLBACK ABORTED: الدوال دي مش موجودة: % — مفيش تغيير.', _missing;
  end if;
end $pre$;

revoke execute on function public.get_inventory_valuation_mv() from service_role;
revoke execute on function public.get_sales_summary_mv() from service_role;

do $post$
declare r record;
begin
  for r in
    select p.proname, coalesce(array_to_string(p.proacl, ' , '), '(default)') as acl
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname in ('get_inventory_valuation_mv', 'get_sales_summary_mv')
  loop
    raise notice 'ACL rollback: % → % · PUBLIC not re-granted (deliberate)', r.proname, r.acl;
  end loop;
end $post$;
