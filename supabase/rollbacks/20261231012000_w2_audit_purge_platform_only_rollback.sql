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

commit;
