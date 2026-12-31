-- MVFIX — إحياء الـMVs الخمسة وإصلاح دوال التحديث.
--
-- الحالة المقاسة قبل: الخمسة كلهم ispopulated = f.
--   refresh_enterprise_mvs() → ERROR at line 3 (أول REFRESH CONCURRENTLY) ⇒ التلاتة اللي بعدها عمرهم ما اشتغلوا.
--   get_sales_summary_mv / get_ar_aging_mv / get_inventory_valuation_mv → كل واحدة بترمي «has not been populated».
--
-- الإصلاح:
--   ١) REFRESH عادي (بلا CONCURRENTLY) مرة واحدة عشان يبقوا populated.
--   ٢) دوال التحديث تفحص relispopulated لكل MV: عادي لو مش مليان، CONCURRENTLY لو مليان.
--   ٣) معالجة خطأ لكل MV لوحده — فشل واحدة مبيوقفش اللي بعدها، والنتيجة بترجع jsonb بالتفصيل.

begin;

-- ١) الإحياء الأولي — بفحص وجود، والـSKIPPED بيتطبع في اللوج مش بيعدي صامت.
--
-- تصحيح ٢٠٢٦-١٢-٣١: الخمسة كانوا بيتعملهم REFRESH بلا شرط. على قاعدة مبنية من
-- الصفر الـMVs مش موجودة (mv_sales_summary بينشئه 20270101000000_mvss اللي بييجي
-- بعد الملف ده)، فالحزمة كانت بترمي relation does not exist وتوقف بناء القاعدة.
-- دلوقتي: موجود ⇒ يتعمل refresh، مش موجود ⇒ SKIPPED في اللوج، وفشل واحدة مبيوقفش الباقي.
do $mvfix$
declare
  v_mv   text;
  v_done int := 0;
  v_skip int := 0;
  v_fail int := 0;
begin
  foreach v_mv in array array[
    'extensions.mv_sales_summary',
    'extensions.mv_ar_aging',
    'extensions.mv_inventory_valuation',
    'extensions.customer_stats_mv',
    'public.mv_dashboard_counts'
  ] loop
    if to_regclass(v_mv) is null then
      v_skip := v_skip + 1;
      raise notice 'MVFIX: SKIPPED % — غير موجود في هذا البناء', v_mv;
      continue;
    end if;
    begin
      execute format('refresh materialized view %s', v_mv);
      v_done := v_done + 1;
      raise notice 'MVFIX: REFRESHED %', v_mv;
    exception when others then
      v_fail := v_fail + 1;
      raise warning 'MVFIX: FAILED % — %', v_mv, sqlerrm;
    end;
  end loop;
  raise notice 'MVFIX: الإحياء — % refreshed · % skipped · % failed · من أصل 5', v_done, v_skip, v_fail;
end $mvfix$;

-- ٢) دالة التحديث الرئيسية
-- تصحيح ٢٠٢٦-١٢-٣١: الدالتين كانوا بيرجعوا void، فأي فشل كان بيتحول لتحذير وخلاص
-- والنتيجة عند المستدعي نجاح ظاهري. دلوقتي بيرجعوا jsonb فيه ok/refreshed/skipped/failed
-- وكل عرض بحالته، والتحذير بيقول صريح إن البيانات ما اتحدّثتش.
drop function if exists public.refresh_enterprise_mvs();
create function public.refresh_enterprise_mvs()
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'extensions', 'pg_temp'
as $function$
declare
  v_mv   text;
  v_ok   boolean;
  v_res  jsonb := '[]'::jsonb;
  v_done int := 0;
  v_skip int := 0;
  v_fail int := 0;
begin
  foreach v_mv in array array[
    'extensions.mv_sales_summary',
    'extensions.mv_ar_aging',
    'extensions.mv_inventory_valuation',
    'extensions.customer_stats_mv',
    'public.mv_dashboard_counts'
  ] loop
    if to_regclass(v_mv) is null then
      v_skip := v_skip + 1;
      v_res := v_res || jsonb_build_object('mv', v_mv, 'status', 'skipped', 'reason', 'not_found');
      raise notice 'MVFIX: SKIPPED % — غير موجود في هذا البناء', v_mv;
      continue;
    end if;
    begin
      select c.relispopulated into v_ok from pg_class c where c.oid = to_regclass(v_mv);
      if coalesce(v_ok, false) then
        execute format('refresh materialized view concurrently %s', v_mv);
      else
        execute format('refresh materialized view %s', v_mv);
      end if;
      v_done := v_done + 1;
      v_res := v_res || jsonb_build_object('mv', v_mv, 'status', 'refreshed');
    exception when others then
      v_fail := v_fail + 1;
      v_res := v_res || jsonb_build_object('mv', v_mv, 'status', 'failed', 'error', sqlerrm);
      raise warning 'MVFIX: FAILED % — % · البيانات في العرض ده ما اتحدّثتش', v_mv, sqlerrm;
    end;
  end loop;

  if v_fail > 0 or v_skip > 0 then
    raise warning 'MVFIX: لم يتم تحديث % عرض · % عرض متخطّى · % اتحدّث — العروض دي فيها بيانات قديمة',
      v_fail, v_skip, v_done;
  end if;

  return jsonb_build_object(
    'ok', (v_fail = 0 and v_skip = 0),
    'refreshed', v_done, 'skipped', v_skip, 'failed', v_fail,
    'detail', v_res);
end;
$function$;
-- إعادة المنح بعد الإنشاء: الإنشاء بلا drop مش بيلمس ACL، لكن أي drop
-- بيرجّعه للافتراضي (PUBLIC execute). اللقطة من البناء المرجعي (استرجاع
-- ٢٨ ديسمبر، قبل الحزمة):
--   refresh_enterprise_mvs | {postgres=X/postgres,service_role=X/postgres}
revoke all on function public.refresh_enterprise_mvs() from public;
revoke all on function public.refresh_enterprise_mvs() from anon;
revoke all on function public.refresh_enterprise_mvs() from authenticated;
grant execute on function public.refresh_enterprise_mvs() to service_role;


drop function if exists public.refresh_customer_stats_mv();
create function public.refresh_customer_stats_mv()
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'extensions', 'pg_temp'
as $function$
declare
  v_ok boolean;
begin
  if to_regclass('extensions.customer_stats_mv') is null then
    raise warning 'MVFIX: SKIPPED extensions.customer_stats_mv — غير موجود في هذا البناء';
    return jsonb_build_object('ok', false, 'status', 'skipped', 'reason', 'not_found');
  end if;

  select c.relispopulated into v_ok from pg_class c where c.oid = 'extensions.customer_stats_mv'::regclass;
  if coalesce(v_ok, false) then
    refresh materialized view concurrently extensions.customer_stats_mv;
  else
    refresh materialized view extensions.customer_stats_mv;
  end if;

  raise notice 'MVFIX: extensions.customer_stats_mv refreshed';
  return jsonb_build_object('ok', true, 'status', 'refreshed');
exception when others then
  raise warning 'MVFIX: FAILED extensions.customer_stats_mv — % · البيانات ما اتحدّثتش', sqlerrm;
  return jsonb_build_object('ok', false, 'status', 'failed', 'error', sqlerrm);
end;
$function$;
-- إعادة المنح بعد الإنشاء: الإنشاء بلا drop مش بيلمس ACL، لكن أي drop
-- بيرجّعه للافتراضي (PUBLIC execute). اللقطة من البناء المرجعي (استرجاع
-- ٢٨ ديسمبر، قبل الحزمة):
--   refresh_customer_stats_mv | {postgres=X/postgres,service_role=X/postgres}
revoke all on function public.refresh_customer_stats_mv() from public;
revoke all on function public.refresh_customer_stats_mv() from anon;
revoke all on function public.refresh_customer_stats_mv() from authenticated;
grant execute on function public.refresh_customer_stats_mv() to service_role;


commit;
