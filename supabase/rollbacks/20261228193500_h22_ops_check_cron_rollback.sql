-- rollback: only acts when pg_cron exists AND the job is present.
-- NOTE: cron.unschedule raises on a missing job, so it is guarded by exists().
-- NOTE: cron.unschedule works; `delete from cron.job` does NOT (permission denied for table job on this DB).
-- NOTE: removing the schedule stops the check. Alerts already open STAY open and must be closed by hand.
do $$
begin
  if exists (select 1 from pg_extension where extname='pg_cron')
     and exists (select 1 from cron.job where jobname='ops_check') then
    perform cron.unschedule('ops_check');
  end if;
end $$;
