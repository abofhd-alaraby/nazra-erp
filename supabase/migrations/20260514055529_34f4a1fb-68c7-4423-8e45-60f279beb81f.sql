-- The schedule below only makes sense where the platform ships pg_cron. A database without it is
-- still a valid build: the job is a platform concern, not a schema object, so the file notices and
-- moves on instead of aborting.
DO $cron_ext$
BEGIN
  CREATE EXTENSION IF NOT EXISTS pg_cron WITH SCHEMA extensions;
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE 'pg_cron unavailable here (%): the refresh job is not scheduled', SQLERRM;
END
$cron_ext$;

-- Remove any prior schedule with the same name (idempotent)
DO $$
BEGIN
  PERFORM cron.unschedule(jobid)
  FROM cron.job
  WHERE jobname = 'refresh-mv-dashboard-counts';
EXCEPTION WHEN OTHERS THEN NULL;
END $$;

DO $cron_job$
BEGIN
  PERFORM cron.schedule(
    'refresh-mv-dashboard-counts',
    '*/5 * * * *',
    'SELECT public.refresh_mv_dashboard_counts();'
  );
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE 'cron.schedule unavailable here (%): refresh-mv-dashboard-counts not scheduled', SQLERRM;
END
$cron_job$;