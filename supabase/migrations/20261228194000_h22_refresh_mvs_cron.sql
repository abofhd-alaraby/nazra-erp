-- H22-v1c: refresh the enterprise MVs hourly (main decision 2026-12-28 14:33).
-- WHY: the four MVs (mv_ar_aging, mv_sales_summary, mv_inventory_valuation, customer_stats_mv)
--      were EMPTY (0 rows) while invoices held 12,045,502.59 EGP. refresh_enterprise_mvs()
--      existed but was never scheduled, so get_*_mv() returned zero rows with no error.
-- NOTE: get_ar_aging_mv / get_sales_summary_mv / get_inventory_valuation_mv have NO caller in the
--      application today. If no screen uses them after 6 months of real operation, drop them
--      together with their functions.
-- NOTE: removing this schedule stops the refresh; the MVs then freeze at their last content and
--      look healthy. Deleting the job is not the same as dropping the MVs.
do $$
begin
  if not exists (select 1 from pg_extension where extname='pg_cron') then
    raise notice 'H22-v1c skipped: pg_cron not installed on this database';
    return;
  end if;
  if to_regprocedure('public.refresh_enterprise_mvs()') is null then
    raise notice 'H22-v1c skipped: public.refresh_enterprise_mvs() missing';
    return;
  end if;
  if exists (select 1 from cron.job where jobname='refresh-enterprise-mvs') then
    perform cron.unschedule('refresh-enterprise-mvs');
  end if;
  perform cron.schedule('refresh-enterprise-mvs', '7 * * * *', 'select public.refresh_enterprise_mvs()');
  raise notice 'H22-v1c: refresh-enterprise-mvs scheduled hourly at :07';
end $$;
