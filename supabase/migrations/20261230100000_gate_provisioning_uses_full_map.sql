-- بوابة: الجسم المنشور لـprovision_tenant_core لازم يكون هو النسخة اللي بتنده ensure_full_posting_map.
-- السبب: جسم الدالة بقى في مكانين (الميجريشن الأصلي + حزمة المفاتيح). لو حد عدّل الأصل بعدين
-- التعديل مش بيوصل للدالة المنشورة، والبناء بيفضل أخضر. البوابة دي بتمسك الحالة دي.
do $$
declare
  _src text;
begin
  select string_agg(pg_get_functiondef(p.oid), E'\n')
    into _src
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'provision_tenant_core';

  if _src is null then
    raise exception 'GATE FAILED: private.provision_tenant_core مش موجودة على البناء';
  end if;

  if position('ensure_full_posting_map' in _src) = 0 then
    raise exception 'GATE FAILED: النسخة المنشورة من provision_tenant_core مش بتنده ensure_full_posting_map — التعديل على الميجريشن الأصلي مش وصل';
  end if;
end $$;
