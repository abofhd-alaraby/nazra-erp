-- POSTKEYFAIL — rollback for 20261230235500_posting_account_raise.sql
-- Restores every function from private.postkeyfail_backup, drops the new resolver
-- helper and the two bookkeeping tables. Run in one transaction (psql -1).
--
-- It restores exactly what the package touched: resolve_posting_account, plus the
-- bookkeeping tables and the argument-name helper. No other function was modified,
-- so nothing else is restored.
-- Expects the package to have been applied at least once (the backup table exists).

do $pf$
begin
  if to_regclass('private.postkeyfail_backup') is null then
    raise exception 'POSTKEYFAIL_ROLLBACK: private.postkeyfail_backup does not exist — the package was never applied here, nothing to roll back';
  end if;
  if not exists (select 1 from private.postkeyfail_backup) then
    raise exception 'POSTKEYFAIL_ROLLBACK: backup table is empty, refusing to guess what to restore';
  end if;
end $pf$;

do $rb$
declare
  r record;
  n int := 0;
begin
  for r in select fn, def from private.postkeyfail_backup order by fn loop
    execute r.def;
    n := n + 1;
  end loop;
  raise notice 'POSTKEYFAIL_ROLLBACK: restored % function(s)', n;
end $rb$;

drop function if exists public.resolve_posting_account_or(uuid, text[]);
drop function if exists private.postkeyfail_argname(text, int);

comment on function public.resolve_posting_account(uuid, text) is null;

do $ck$
declare
  v_def text;
begin
  select pg_get_functiondef(p.oid) into v_def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'resolve_posting_account';

  if v_def like '%POSTING_ACCOUNT_MISSING%' then
    raise exception 'POSTKEYFAIL_ROLLBACK_CHECK: resolve_posting_account still raises after restore';
  end if;
  if to_regprocedure('public.resolve_posting_account_or(uuid,text[])') is not null then
    raise exception 'POSTKEYFAIL_ROLLBACK_CHECK: resolve_posting_account_or still exists';
  end if;
  raise notice 'POSTKEYFAIL_ROLLBACK_CHECK: restored to the pre-package behaviour (silent NULL)';
end $ck$;

drop table if exists private.postkeyfail_backup;
drop table if exists private.postkeyfail_log;
