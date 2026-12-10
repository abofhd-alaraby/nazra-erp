-- 20261210240000_is_tenant_member.sql · sha256(lines 2..N) = cf686db09d9304c727502e9709424ce726ce1c30bf89d9ae8f730056b2824ef4
--
-- repo_sync: public.is_tenant_member(uuid,uuid) — الجسم منقول بايت ببايت من القاعدة المنشورة (pg_get_functiondef + prosrc، قراءة بس، 2026-12-10).
--
-- مفيش أي تغيير سلوكي في الملف ده: الجسم نفسه اللي شغّال على المنشورة.
-- بلوك الإثبات في الآخر بيرفض لو md5(prosrc) أو octet_length اختلفوا، وبيطبع proacl
-- وhas_function_privilege قبل أي نداء. الملف ده مش بيدّعي أي سلوك دور، بس بيقوله صريح.
BEGIN;

CREATE OR REPLACE FUNCTION public.is_tenant_member(_user_id uuid, _tenant_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    declare
      v_caller uuid := auth.uid();
    begin
      if v_caller is not null
         and _user_id is distinct from v_caller
         and _tenant_id is distinct from public.get_current_tenant()
         and not public.is_platform_admin(v_caller) then
        raise exception 'TENANT_MEMBERSHIP_QUERY_FORBIDDEN: الاستعلام عن عضوية مستخدم في شركة تانية'
          using errcode = '42501';
      end if;

      return exists (
        select 1 from public.user_tenants
        where user_id = _user_id and tenant_id = _tenant_id
      );
    end;
    $function$;

do $v$
declare v text; n int; acl text; ex boolean;
begin
  select md5(p.prosrc), octet_length(p.prosrc),
         coalesce(array_to_string(p.proacl, ' | '), '<default: PUBLIC EXECUTE>'),
         has_function_privilege('public.is_tenant_member(uuid,uuid)', 'EXECUTE')
    into v, n, acl, ex
    from pg_proc p where p.oid = 'public.is_tenant_member(uuid,uuid)'::regprocedure;
  raise notice 'ACL %: current_user=% session_user=% has_function_privilege=% proacl=%', 'public.is_tenant_member(uuid,uuid)', current_user, session_user, ex, acl;
  if v is distinct from '7cc97edf303a7c471e0fbe244a74b7af' then
    raise exception 'VERIFY public.is_tenant_member(uuid,uuid): md5(prosrc) = % (expected 7cc97edf303a7c471e0fbe244a74b7af)', coalesce(v, 'MISSING');
  end if;
  if n is distinct from 592 then
    raise exception 'VERIFY public.is_tenant_member(uuid,uuid): octet_length = % (expected 592)', n;
  end if;
  raise notice 'VERIFY ok: public.is_tenant_member(uuid,uuid) body == published (md5 %, % bytes)', v, n;
end
$v$;

COMMIT;
