do $$
begin
  if exists (select 1 from pg_extension where extname='pg_cron')
     and exists (select 1 from cron.job where jobname='refresh-enterprise-mvs') then
    perform cron.unschedule('refresh-enterprise-mvs');
  end if;
end $$;
