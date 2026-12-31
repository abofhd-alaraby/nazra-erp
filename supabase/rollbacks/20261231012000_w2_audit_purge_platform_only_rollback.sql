-- تراجع W2-03 · بيرجّع التعريف الأصلي من اللقطة (مش نسخة مكتوبة بخط اليد)
begin;
do $$
declare d text;
begin
  if to_regclass('private.w2_definition_snapshot') is null then
    raise exception 'W2-03 rollback: لقطة التعريف مش موجودة — مش هخمّن';
  end if;
  select definition into d from private.w2_definition_snapshot where run_tag = 'W2-03';
  if d is null then
    raise exception 'W2-03 rollback: مفيش تعريف محفوظ';
  end if;
  execute d;
end $$;
commit;
