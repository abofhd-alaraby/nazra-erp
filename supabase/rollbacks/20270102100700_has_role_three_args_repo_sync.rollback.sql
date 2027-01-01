-- Rollback: يشيل overload التلات بارامترات. النسخة بارامترين ما بتتلمسش.
do $pre$
declare _len int;
begin
  select length(p.prosrc) into _len from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where n.nspname='public' and p.proname='has_role' and pg_get_function_identity_arguments(p.oid) like '%_tenant_id%';
  if _len is distinct from 149 then
    raise exception 'HASROLE ROLLBACK ABORTED: النسخة التلات بارامترات % حرف — مش اللي أنشأها الـsync.', coalesce(_len::text,'مش موجودة');
  end if;
end $pre$;
drop function if exists public.has_role(uuid, public.app_role, uuid);
do $post$
declare _n int;
begin
  select count(*) into _n from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where n.nspname='public' and p.proname='has_role';
  raise notice 'HASROLE rollback: عدد نسخ has_role بعد الحذف = % (المتوقع 1)', _n;
end $post$;
