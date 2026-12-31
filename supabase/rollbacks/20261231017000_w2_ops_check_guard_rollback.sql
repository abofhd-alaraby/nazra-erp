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
commit;
