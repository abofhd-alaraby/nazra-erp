-- 20261229190000_schedule_dispatch_domain_events
--
-- الوظيفة المجدولة الرابعة موجودة على لايف ومش في الملفات:
--   dispatch-domain-events | */5 * * * * | select public.nz_dispatch_events(50)
--
-- الدالة `nz_dispatch_events` نفسها موجودة في البناء، بس محدش بيشغّلها.
-- يعني على أي تثبيت جديد الأحداث (domain_events) بتتكدس ومحدش بيوزّعها:
-- موجود ومش موصول، تاني.
--
-- cron.schedule بالاسم idempotent: لو الوظيفة موجودة بيتحدّث جدولها.

do $do$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('dispatch-domain-events', '*/5 * * * *', 'select public.nz_dispatch_events(50)');
  else
    raise warning 'pg_cron مش مثبت: الوظيفة dispatch-domain-events مش متجدولة على القاعدة دي، والأحداث مش هتتوزّع';
  end if;
end
$do$;
