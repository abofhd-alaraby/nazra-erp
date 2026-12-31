-- تراجع W2-D1: يرجّع تعريف get_dashboard_overview من اللقطة بالحرف.
begin;
do $$
declare d text; want text; cur text;
begin
  if to_regclass('private.w2d1_definition_snapshot') is null then
    raise exception 'W2-D1 rollback: اللقطة مش موجودة — مش هخمّن';
  end if;
  select definition, post_fingerprint into d, want
    from private.w2d1_definition_snapshot where run_tag = 'W2-D1';
  if d is null then raise exception 'W2-D1 rollback: مفيش تعريف محفوظ'; end if;
  -- (مراجعة #96، البند ٣/٣) حارس: لو التعريف الحالي اتغيّر بعد الحزمة، التراجع
  -- ميكتبش فوق تعريف أحدث. البصمة المسجلة هي تعريف اللي الحزمة كتبته بالظبط.
  cur := md5(pg_get_functiondef('public.get_dashboard_overview()'::regprocedure));
  if want is not null and cur <> want then
    raise exception 'W2-D1 rollback: التعريف الحالي اتغيّر بعد الحزمة (بصمة %) — مش هكتب فوق تعريف أحدث', cur;
  end if;
  execute d;
  raise notice 'W2-D1 rollback: التعريف اترجع من اللقطة';
end $$;

-- (مراجعة #93، نفس المعيار): التراجع بيشيل الجدول اللي الحزمة أنشأته.
-- سيبان الجدول كان بيسيب تعريف الدالة القديم محفوظ في القاعدة بعد التراجع.
drop table if exists private.w2d1_definition_snapshot;

commit;
