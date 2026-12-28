-- H22-v1b: schedule ops_check() every 15 minutes.
-- Separate migration per main's decision 2026-12-28 14:29.
-- Fix 14:30: must NOT fail install when pg_cron or ops_check() is absent (a DB built from
-- migrations alone has no pg_cron). Skip quietly with a NOTICE instead of raising.
do $$
begin
  if not exists (select 1 from pg_extension where extname='pg_cron') then
    raise notice 'H22-v1b skipped: pg_cron not installed on this database';
    return;
  end if;
  if to_regprocedure('public.ops_check()') is null then
    raise notice 'H22-v1b skipped: public.ops_check() missing - apply H22-v1 first';
    return;
  end if;
  if exists (select 1 from cron.job where jobname='ops_check') then
    perform cron.unschedule('ops_check');
  end if;
  perform cron.schedule('ops_check', '*/15 * * * *', 'select public.ops_check()');
  raise notice 'H22-v1b: ops_check scheduled every 15 minutes';
end $$;
