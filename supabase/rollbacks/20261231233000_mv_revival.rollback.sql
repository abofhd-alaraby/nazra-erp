-- MVFIX rollback — يرجّع دالتي التحديث للأصل.
-- **الـMVs بتفضل populated** — الرجوع مش بيرجّعهم فاضيين.
--
-- بعد الرجوع، الـmaterialized views تفضل **قابلة للقراءة**، ومحتواها **من وقت
-- تطبيق الحزمة** — مش من وقت الرجوع، ومش بيتجدد. الأصل كانوا `WITH NO DATA`
-- وأي قراءة منهم بترمي `has not been populated`. فالرجوع بيسيب قاعدة **بتقرا**
-- مكان قاعدة **بترفض القراءة**، والفرق ده مقصود ومكتوب، مش سهو.
--
-- دي مش مساواة بالأصل. اختبار السلسلة بيسجلها كفرق معروف، مش بيقبلها كنجاح.
--
-- **لقطة المنح — من قراءة، مش من اليد.** الأمر اللي طلّعها، على البناء المرجعي
-- (استرجاع ٢٨ ديسمبر، قاعدة `postgres`، قبل تطبيق الحزمة):
--
--   select p.proname, pg_get_userbyid(p.proowner), p.proacl
--   from pg_proc p join pg_namespace n on n.oid = p.pronamespace
--   where n.nspname = 'public'
--     and p.proname in ('refresh_enterprise_mvs','refresh_customer_stats_mv');
--
--   refresh_customer_stats_mv | postgres | {postgres=X/postgres,service_role=X/postgres}
--   refresh_enterprise_mvs    | postgres | {postgres=X/postgres,service_role=X/postgres}
--
-- يعني: المالك postgres · service_role بيقدر ينفّذ · PUBLIC **مش** مقدر ·
-- authenticated **مش** مقدر. والمنح تحت مكتوبة من السطرين دول، مش من الذاكرة.
-- ورجوع الدوال بيرجّع الفشل من أول MV تاني (CONCURRENTLY على غير مليان).
begin;
-- لازم drop قبل الإنشاء: الترحيل غيّر نوع الإرجاع (void → jsonb)،
-- وCREATE OR REPLACE بيرفض تغيير نوع الإرجاع. الإسقاط بيشيل الصلاحيات معاه،
-- فبترجع صريحة تحت (الأصل: postgres + service_role، ومن غير PUBLIC).
drop function if exists public.refresh_enterprise_mvs();
CREATE OR REPLACE FUNCTION public.refresh_enterprise_mvs()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  REFRESH MATERIALIZED VIEW CONCURRENTLY extensions.mv_sales_summary;
  REFRESH MATERIALIZED VIEW CONCURRENTLY extensions.mv_ar_aging;
  REFRESH MATERIALIZED VIEW CONCURRENTLY extensions.mv_inventory_valuation;
END;
$function$;
revoke all on function public.refresh_enterprise_mvs() from public;
revoke all on function public.refresh_enterprise_mvs() from authenticated;
grant execute on function public.refresh_enterprise_mvs() to service_role;
-- لازم drop قبل الإنشاء: الترحيل غيّر نوع الإرجاع (void → jsonb)،
-- وCREATE OR REPLACE بيرفض تغيير نوع الإرجاع. الإسقاط بيشيل الصلاحيات معاه،
-- فبترجع صريحة تحت (الأصل: postgres + service_role، ومن غير PUBLIC).
drop function if exists public.refresh_customer_stats_mv();
CREATE OR REPLACE FUNCTION public.refresh_customer_stats_mv()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  REFRESH MATERIALIZED VIEW CONCURRENTLY extensions.customer_stats_mv;
END;
$function$;
revoke all on function public.refresh_customer_stats_mv() from public;
revoke all on function public.refresh_customer_stats_mv() from authenticated;
grant execute on function public.refresh_customer_stats_mv() to service_role;
commit;
