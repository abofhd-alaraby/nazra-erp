-- FIX-022: a resolved request (approved, rejected or consumed) is a decision record and cannot be deleted by a signed-in user.
-- Only pending, unconsumed requests can still be cleaned up (by holders of settings/edit).
create or replace function public.guard_linked_delete() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then return old; end if;  -- service role / migrations
  if tg_table_name = 'approval_requests' then
    if old.status <> 'pending' or old.consumed_at is not null then
      raise exception 'LINKED_RECORD_PROTECTED' using errcode = '23503', hint = 'طلب اعتماد تم البت فيه لا يُحذف';
    end if;
  elsif tg_table_name = 'leave_requests' then
    if old.status = 'approved' and not public.has_role(auth.uid(), 'admin'::public.app_role) then
      raise exception 'LINKED_RECORD_PROTECTED' using errcode = '23503', hint = 'إجازة معتمدة لا يحذفها غير مدير النظام';
    end if;
  end if;
  return old;
end $$;
