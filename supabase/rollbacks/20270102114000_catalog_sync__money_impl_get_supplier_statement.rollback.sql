-- Rollback for catalog sync: public._money_impl_get_supplier_statement(_supplier_id uuid, _date_from date, _date_to date)
-- Drops the signature this migration created. The repository had no definition
-- for it before, so dropping restores the previous state. On a database where
-- the function is live, dropping it breaks the caller.
do $pre$
declare _len int; _md5 text;
begin
  select length(p.prosrc), md5(p.prosrc) into _len, _md5
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = '_money_impl_get_supplier_statement'
     and pg_get_function_identity_arguments(p.oid) = '_supplier_id uuid, _date_from date, _date_to date';
  if _len is null then raise notice 'SYNC rollback: _money_impl_get_supplier_statement مش موجودة — مفيش تغيير.'; return; end if;
  if _len is distinct from 1702 or _md5 is distinct from '17321a83d959180fd5d7ca8dbffa0e50' then
    raise exception 'SYNC ROLLBACK ABORTED: _money_impl_get_supplier_statement بنص مختلف (% / %).', _len, _md5;
  end if;
end $pre$;
drop function if exists public._money_impl_get_supplier_statement(_supplier_id uuid, _date_from date, _date_to date);
do $post$ begin raise notice 'SYNC rollback: public._money_impl_get_supplier_statement(_supplier_id uuid, _date_from date, _date_to date) اتشالت'; end $post$;
