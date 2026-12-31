-- rollback: 20261231040000_posting_map_health_final_state
-- يسقط الدالة: قبل الميجريشن ده كانت مش موجودة (التعريف الوحيد ليها هنا).

do $guard$
begin
  if to_regprocedure('public.posting_map_health(uuid)') is null then
    raise exception 'rollback 20261231040000: الدالة مش موجودة — مفيش حاجة ترجع';
  end if;
end $guard$;

drop function public.posting_map_health(uuid);
