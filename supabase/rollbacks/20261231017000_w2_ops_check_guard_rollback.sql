-- تراجع W2-07: يرجّع تعريف ops_check من اللقطة بالحرف.
begin;
do $$
declare d text; want text; cur text;
begin
  if to_regclass('private.w2_definition_snapshot') is null then
    raise exception 'W2-07 rollback: اللقطة مش موجودة — مش هخمّن';
  end if;
  select definition, post_fingerprint into d, want
    from private.w2_definition_snapshot where run_tag = 'W2-07';
  if d is null then raise exception 'W2-07 rollback: مفيش تعريف محفوظ'; end if;
  cur := md5(pg_get_functiondef('public.ops_check()'::regprocedure));
  if want is not null and cur <> want then
    raise exception 'W2-07 rollback: التعريف الحالي اتغيّر بعد الحزمة (بصمة %) — مش هكتب فوق تعريف أحدث', cur;
  end if;
  execute d;
  delete from private.w2_definition_snapshot where run_tag = 'W2-07';
  raise notice 'W2-07 rollback: التعريف اترجع من اللقطة وسجل التشغيل اتشال';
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
  _tag text := 'W2-07';
begin
  foreach _tbl in array _tables loop
    if to_regclass(_tbl) is null then continue; end if;
    execute format('delete from %s where run_tag = $1', _tbl) using _tag;
  end loop;
  raise notice '% rollback: سجل التشغيل (%) اتشال — إعادة التطبيق ممكنة', _tag, _tag;
end $w2tag$;

commit;
