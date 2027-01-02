-- =====================================================================
-- Repo sync: public.has_role(uuid, app_role, uuid)
-- المنشورة فيها overload بتلات بارامترات؛ المستودع فيه نسخة البارامترين بس،
-- فأي بناء من الصفر بيرمي: function public.has_role(uuid, app_role, uuid) does not exist.
-- النص منقول من المنشورة بايت ببايت (149 / acab0982). النسخة بارامترين ما بتتلمسش:
-- توقيع مختلف = دالة مختلفة في Postgres.
-- =====================================================================
do $pre$
declare _len int; _md5 text; _two_len int; _two_md5 text;
begin
  select length(p.prosrc), md5(p.prosrc) into _len, _md5
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname='public' and p.proname='has_role'
     and pg_get_function_identity_arguments(p.oid) like '%_tenant_id%';
  if _len is not null and (_len is distinct from 149 or _md5 is distinct from 'acab098200bc93280a4278e4dcc2f907') then
    raise exception 'HASROLE ABORTED: النسخة التلات بارامترات موجودة بنص مختلف (% حرف / %).', _len, _md5;
  end if;
  select length(p.prosrc), md5(p.prosrc) into _two_len, _two_md5
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname='public' and p.proname='has_role'
     and pg_get_function_identity_arguments(p.oid) not like '%_tenant_id%';
  raise notice 'HASROLE preflight: 3-arg=%, 2-arg=% حرف / % (لازم يفضل زي ما هو)',
    coalesce(_len::text,'مش موجودة'), _two_len, _two_md5;
end $pre$;

CREATE OR REPLACE FUNCTION public.has_role(_user_id uuid, _role app_role, _tenant_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.user_roles
    WHERE user_id = _user_id
      AND role = _role
      AND tenant_id = _tenant_id
  );
$function$;

do $post$
declare _len int; _md5 text; _two_len int; _two_md5 text;
begin
  select length(p.prosrc), md5(p.prosrc) into _len, _md5
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname='public' and p.proname='has_role'
     and pg_get_function_identity_arguments(p.oid) like '%_tenant_id%';
  if _len is distinct from 149 or _md5 is distinct from 'acab098200bc93280a4278e4dcc2f907' then
    raise exception 'HASROLE POST-CHECK FAILED: % حرف / %', _len, _md5;
  end if;
  select length(p.prosrc), md5(p.prosrc) into _two_len, _two_md5
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname='public' and p.proname='has_role'
     and pg_get_function_identity_arguments(p.oid) not like '%_tenant_id%';
  if _two_len is distinct from 166 or _two_md5 is distinct from '047c1f2514c6e5a690dbf0771b60867d' then
    raise exception 'HASROLE POST-CHECK FAILED: النسخة بارامترين اتغيّرت (% / %)', _two_len, _two_md5;
  end if;
  raise notice 'HASROLE post-check: 3-arg=% / % · 2-arg سليمة % / %', _len, _md5, _two_len, _two_md5;
end $post$;
