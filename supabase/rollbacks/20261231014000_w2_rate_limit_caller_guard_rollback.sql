-- تراجع W2-05 · بيرجّع التعريف الأصلي من اللقطة
begin;
do $$
declare d text;
begin
  if to_regclass('private.w2_definition_snapshot') is null then
    raise exception 'W2-05 rollback: لقطة التعريف مش موجودة — مش هخمّن';
  end if;
  select definition into d from private.w2_definition_snapshot where run_tag = 'W2-05';
  if d is null then
    raise exception 'W2-05 rollback: مفيش تعريف محفوظ';
  end if;
  execute d;
end $$;
commit;
