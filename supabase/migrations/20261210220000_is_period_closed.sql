-- 20261210220000_is_period_closed.sql · sha256(lines 2..N) = a3335736fe6dff0852c0bad3537c269883bbc29bee94fe8c42cb23e151c0fb13
--
-- repo_sync: public.is_period_closed(uuid,date) — الجسم منقول بايت ببايت من القاعدة المنشورة (pg_get_functiondef + prosrc، قراءة بس، 2026-12-10).
--
-- مفيش أي تغيير سلوكي في الملف ده: الجسم نفسه اللي شغّال على المنشورة.
-- بلوك الإثبات في الآخر بيرفض لو md5(prosrc) أو octet_length اختلفوا، وبيطبع proacl
-- وhas_function_privilege قبل أي نداء. الملف ده مش بيدّعي أي سلوك دور، بس بيقوله صريح.
BEGIN;

CREATE OR REPLACE FUNCTION public.is_period_closed(_tenant_id uuid, _date date)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.fiscal_periods
    WHERE tenant_id IS NOT DISTINCT FROM _tenant_id
      AND _date BETWEEN start_date AND end_date
      AND (is_closed = true OR status <> 'open')
  )
$function$;

do $v$
declare v text; n int; acl text; ex boolean;
begin
  select md5(p.prosrc), octet_length(p.prosrc),
         coalesce(array_to_string(p.proacl, ' | '), '<default: PUBLIC EXECUTE>'),
         has_function_privilege('public.is_period_closed(uuid,date)', 'EXECUTE')
    into v, n, acl, ex
    from pg_proc p where p.oid = 'public.is_period_closed(uuid,date)'::regprocedure;
  raise notice 'ACL %: current_user=% session_user=% has_function_privilege=% proacl=%', 'public.is_period_closed(uuid,date)', current_user, session_user, ex, acl;
  if v is distinct from 'cacf33b53445fbccd8d4a1261ebfb164' then
    raise exception 'VERIFY public.is_period_closed(uuid,date): md5(prosrc) = % (expected cacf33b53445fbccd8d4a1261ebfb164)', coalesce(v, 'MISSING');
  end if;
  if n is distinct from 212 then
    raise exception 'VERIFY public.is_period_closed(uuid,date): octet_length = % (expected 212)', n;
  end if;
  raise notice 'VERIFY ok: public.is_period_closed(uuid,date) body == published (md5 %, % bytes)', v, n;
end
$v$;

COMMIT;
