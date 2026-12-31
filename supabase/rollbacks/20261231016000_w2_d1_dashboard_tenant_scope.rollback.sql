-- تراجع W2-D1: يرجّع تعريف get_dashboard_overview من اللقطة بالحرف.
begin;
do $$
declare d text;
begin
  if to_regclass('private.w2d1_definition_snapshot') is null then
    raise exception 'W2-D1 rollback: اللقطة مش موجودة — مش هخمّن';
  end if;
  select definition into d from private.w2d1_definition_snapshot where run_tag = 'W2-D1';
  if d is null then raise exception 'W2-D1 rollback: مفيش تعريف محفوظ'; end if;
  execute d;
  raise notice 'W2-D1 rollback: التعريف اترجع من اللقطة';
end $$;
commit;
