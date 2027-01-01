-- تراجع W2-03 · بيرجّع التعريف الأصلي من اللقطة (مش نسخة مكتوبة بخط اليد)
begin;
do $$
declare d text; ex boolean;
begin
  if to_regclass('private.w2_definition_snapshot') is null then
    raise exception 'W2-03 rollback: لقطة التعريف مش موجودة — مش هخمّن';
  end if;
  select definition, coalesce(existed, true) into d, ex
    from private.w2_definition_snapshot where run_tag = 'W2-03';
  if not found then
    raise exception 'W2-03 rollback: مفيش سجل وجود للهدف — مش هخمّن';
  end if;
  if ex then
    if d is null then raise exception 'W2-03 rollback: الهدف كان موجود ومفيش تعريف محفوظ'; end if;
    execute d;
  else
    execute 'drop function if exists public.purge_old_audit_records()';
  end if;
end $$;

-- إزالة الدالة المساعدة اللي أنشأتها الحزمة (بتوقيع صريح، جوّه نفس المعاملة)
do $do$
begin
  if to_regprocedure('private.w2_purge_allowed()') is not null then
    drop function private.w2_purge_allowed();
    raise notice 'W2-03 rollback: private.w2_purge_allowed() اتشالت';
  end if;
end $do$;


-- (مراجعة #93، اعتراض ٣) نهاية الرجوع = مفيش سجل تشغيل للحزمة دي في أي جدول لقطات.
-- من غير التنظيف ده، إعادة التطبيق بترفض (خط الأساس غير قابل للاستبدال).
do $w2tag$
declare
  _tbl text;
  _tables text[] := array[
    'private.w2_definition_snapshot','private.w2_acl_snapshot','private.w2_grant_snapshot',
    'private.w2_object_snapshot','private.w2_policy_snapshot','private.w2_revoke_decisions'
  ];
  _tag text := 'W2-03';
begin
  foreach _tbl in array _tables loop
    if to_regclass(_tbl) is null then continue; end if;
    execute format('delete from %s where run_tag = $1', _tbl) using _tag;
  end loop;
  raise notice '% rollback: سجل التشغيل (%) اتشال — إعادة التطبيق ممكنة', _tag, _tag;
end $w2tag$;

commit;
