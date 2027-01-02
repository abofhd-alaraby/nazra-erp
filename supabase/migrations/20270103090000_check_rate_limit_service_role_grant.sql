-- =====================================================================
-- check_rate_limit — منح EXECUTE لـservice_role
-- السبب المقيس: المنشورة عندها `{postgres=X/postgres,service_role=X/postgres}`
--   (`svc=true · auth=false`)، وبعض ميجريشنات المستودع بتمنح `authenticated` بس.
--   فبناء نضيف من المستودع بيطلع فيه حارس معدل بيرمي 42501 جوه دوال الحافة اللي
--   بتناديه بعميل الخدمة — والحارس بيسقط للسكوت.
-- المنح idempotent: على المنشورة هو موجود أصلًا فمفيش تغيير.
-- لا يمنح `authenticated` ولا `anon` — الحد بيتنادى من السيرفر مش من المتصفح.
-- =====================================================================
grant execute on function public.check_rate_limit(uuid, text) to service_role;

do $v$
begin
  if not has_function_privilege('service_role','public.check_rate_limit(uuid,text)','execute') then
    raise exception 'V_VERIFY_FAILED: service_role لسه مش قادر ينفّذ check_rate_limit';
  end if;
  if has_function_privilege('anon','public.check_rate_limit(uuid,text)','execute') then
    raise exception 'V_VERIFY_FAILED: anon بقى ينفّذ check_rate_limit';
  end if;
  raise notice 'V_OK: service_role ينفّذ · anon لأ';
end
$v$;
