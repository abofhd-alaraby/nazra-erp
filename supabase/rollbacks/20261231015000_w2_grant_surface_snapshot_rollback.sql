-- تراجع W2-06 · بيرجّع التعريف السابق لو كان موجود، وبيحذف بس لو الحزمة أنشأتها
begin;

do $$
declare _existed boolean; _definition text;
begin
  if to_regclass('private.w2_object_snapshot') is not null then
    select existed, definition into _existed, _definition
    from private.w2_object_snapshot
    where run_tag = 'W2-06' and object_name = 'public.security_grant_snapshot()';
  end if;

  if _existed is null or _existed = false then
    drop function if exists public.security_grant_snapshot();
  else
    execute _definition;
    revoke all on function public.security_grant_snapshot() from public, anon, authenticated;
    grant execute on function public.security_grant_snapshot() to service_role;
  end if;
end $$;


-- (مراجعة #93، اعتراض ٣) نهاية الرجوع = مفيش سجل تشغيل للحزمة دي في أي جدول لقطات.
-- من غير التنظيف ده، إعادة التطبيق بترفض (خط الأساس غير قابل للاستبدال).
do $w2tag$
declare
  _tbl text;
  _tables text[] := array[
    'private.w2_definition_snapshot','private.w2_acl_snapshot','private.w2_grant_snapshot',
    'private.w2_object_snapshot','private.w2_policy_snapshot','private.w2_revoke_decisions'
  ];
  _tag text := 'W2-06';
begin
  foreach _tbl in array _tables loop
    if to_regclass(_tbl) is null then continue; end if;
    execute format('delete from %s where run_tag = $1', _tbl) using _tag;
  end loop;
  raise notice '% rollback: سجل التشغيل (%) اتشال — إعادة التطبيق ممكنة', _tag, _tag;
end $w2tag$;

commit;
