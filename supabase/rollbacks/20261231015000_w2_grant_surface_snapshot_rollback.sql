-- تراجع W2-06 · بيرجّع التعريف السابق لو كان موجود، وبيحذف بس لو الحزمة أنشأتها
begin;

do $$
declare _existed boolean; _definition text;
begin
  if to_regclass('private.w2_object_snapshot') is not null then
    select existed, definition into _existed, _definition
    from private.w2_object_snapshot
    where run_tag = 'W2-06' and object_name = 'public.security_grant_snapshot()';
  end if;

  if _existed is null or _existed = false then
    drop function if exists public.security_grant_snapshot();
  else
    execute _definition;
    revoke all on function public.security_grant_snapshot() from public, anon, authenticated;
    grant execute on function public.security_grant_snapshot() to service_role;
  end if;
end $$;

commit;
