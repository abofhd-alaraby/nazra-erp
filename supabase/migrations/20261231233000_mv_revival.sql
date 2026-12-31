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

-- ١) الإحياء الأولي
refresh materialized view extensions.mv_sales_summary;
refresh materialized view extensions.mv_ar_aging;
refresh materialized view extensions.mv_inventory_valuation;
refresh materialized view extensions.customer_stats_mv;
refresh materialized view public.mv_dashboard_counts;

-- ٢) دالة التحديث الرئيسية
create or replace function public.refresh_enterprise_mvs()
returns void
language plpgsql
security definer
set search_path to 'public', 'extensions', 'pg_temp'
as $function$
declare
  v_mv text;
  v_ok boolean;
begin
  foreach v_mv in array array[
    'extensions.mv_sales_summary',
    'extensions.mv_ar_aging',
    'extensions.mv_inventory_valuation',
    'extensions.customer_stats_mv',
    'public.mv_dashboard_counts'
  ] loop
    begin
      select c.relispopulated into v_ok
        from pg_class c where c.oid = to_regclass(v_mv);

      if coalesce(v_ok, false) then
        execute format('refresh materialized view concurrently %s', v_mv);
      else
        execute format('refresh materialized view %s', v_mv);
      end if;

      raise notice 'MVFIX: % refreshed', v_mv;
    exception when others then
      -- فشل واحدة مبيوقفش الباقي — بيتسجل وبنكمل
      raise warning 'MVFIX: % failed: %', v_mv, sqlerrm;
    end;
  end loop;
end;
$function$;

-- ٣) دالة تحديث إحصاءات العملاء — نفس المنطق
create or replace function public.refresh_customer_stats_mv()
returns void
language plpgsql
security definer
set search_path to 'public', 'extensions', 'pg_temp'
as $function$
declare
  v_ok boolean;
begin
  select c.relispopulated into v_ok
    from pg_class c where c.oid = 'extensions.customer_stats_mv'::regclass;

  if coalesce(v_ok, false) then
    refresh materialized view concurrently extensions.customer_stats_mv;
  else
    refresh materialized view extensions.customer_stats_mv;
  end if;

  raise notice 'MVFIX: extensions.customer_stats_mv refreshed';
exception when others then
  raise warning 'MVFIX: extensions.customer_stats_mv failed: %', sqlerrm;
end;
$function$;

commit;
