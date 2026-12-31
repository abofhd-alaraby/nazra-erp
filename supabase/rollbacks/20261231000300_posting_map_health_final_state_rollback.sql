-- rollback: 20261231000300_posting_map_health_final_state
-- يسقط الدالة: قبل الميجريشن ده كانت مش موجودة (التعريف الوحيد ليها هنا).

begin;
do $guard$
begin
  if to_regprocedure('public.posting_map_health(uuid)') is null then
    raise exception 'rollback 20261231000300: الدالة مش موجودة — مفيش حاجة ترجع';
  end if;
end $guard$;

drop function public.posting_map_health(uuid);
commit;
