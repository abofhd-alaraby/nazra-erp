-- FIX-019 narrow linked-delete rule (intentional tightening, NOT a full protection of linked records):
--  * approval_requests: a request that was approved or already consumed by a document cannot be deleted
--    (keeps the trace of an approval that was actually used). pending/rejected/cancelled requests can still be
--    cleaned up by holders of settings/edit (RLS unchanged).
--  * leave_requests: an approved leave can be deleted only by admin.
-- Other linked-delete cases (price lists used by customers: FK NO ACTION already blocks; attendance history) are separate items.
create or replace function public.guard_linked_delete() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then return old; end if;  -- service role / migrations
  if tg_table_name = 'approval_requests' then
    if old.status = 'approved' or old.consumed_at is not null then
      raise exception 'LINKED_RECORD_PROTECTED' using errcode = '23503', hint = 'طلب اعتماد منفّذ لا يُحذف';
    end if;
  elsif tg_table_name = 'leave_requests' then
    if old.status = 'approved' and not public.has_role(auth.uid(), 'admin'::public.app_role) then
      raise exception 'LINKED_RECORD_PROTECTED' using errcode = '23503', hint = 'إجازة معتمدة لا يحذفها غير مدير النظام';
    end if;
  end if;
  return old;
end $$;
revoke execute on function public.guard_linked_delete() from public, anon, authenticated;
create trigger guard_linked_delete_approval_requests before delete on public.approval_requests for each row execute function public.guard_linked_delete();
create trigger guard_linked_delete_leave_requests before delete on public.leave_requests for each row execute function public.guard_linked_delete();
