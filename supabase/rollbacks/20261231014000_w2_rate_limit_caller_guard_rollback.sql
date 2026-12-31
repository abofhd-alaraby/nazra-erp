-- تراجع W2-05 · بيرجّع التعريف الأصلي من اللقطة
begin;
do $$
declare d text; ex boolean; sig text;
begin
  if to_regclass('private.w2_definition_snapshot') is null then
    raise exception 'W2-05 rollback: لقطة التعريف مش موجودة — مش هخمّن';
  end if;
  select definition, coalesce(existed, true), object_name into d, ex, sig
    from private.w2_definition_snapshot where run_tag = 'W2-05';
  if sig is null then
    raise exception 'W2-05 rollback: مفيش سجل وجود للهدف — مش هخمّن';
  end if;
  -- الكائن ما كانش موجود قبل الحزمة ⇒ التراجع بيشيله. موجود ⇒ بيرجّع تعريفه.
  if not ex then
    execute format('drop function if exists public.%s', sig);
    raise notice 'W2-05 rollback: الهدف ما كانش موجود قبل الحزمة — اتشال (%)', sig;
  else
    execute d;
    raise notice 'W2-05 rollback: التعريف اترجع من اللقطة';
  end if;
end $$;
commit;
