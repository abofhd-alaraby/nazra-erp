-- FIX-022. The permissive ALL policy approval_requests_tenant_all (tenant only) ORed with, and cancelled,
-- the scoped read policy approval_requests_read, so any signed-in member with a section view could read every request.
-- 1) Reads: requester, admin, accountant, or a holder of a role listed in an active approval chain of the tenant.
-- 2) tenant_all is dropped; its write half is re-created as three permissive policies with the same tenant condition,
--    so who can write is unchanged (the RESTRICTIVE section policies keep gating create/edit/delete).
-- 3) A resolved request (approved or rejected) is frozen for signed-in users: only consumed_at may change.
drop policy if exists approval_requests_read on public.approval_requests;
drop policy if exists approval_requests_tenant_all on public.approval_requests;
create policy approval_requests_read_scoped on public.approval_requests as permissive for select to authenticated
  using (tenant_id = get_current_tenant() and (
    requested_by = auth.uid()
    or has_role(auth.uid(), 'admin'::app_role)
    or has_role(auth.uid(), 'accountant'::app_role)
    or exists (select 1 from public.approval_chains c join public.user_roles ur on ur.user_id = auth.uid()
               where c.tenant_id = get_current_tenant() and c.is_active and ur.role::text = any (c.approver_roles))));
create policy approval_requests_insert_tenant on public.approval_requests as permissive for insert to authenticated
  with check (tenant_id = get_current_tenant());
create policy approval_requests_update_tenant on public.approval_requests as permissive for update to authenticated
  using (tenant_id = get_current_tenant()) with check (tenant_id = get_current_tenant());
create policy approval_requests_delete_tenant on public.approval_requests as permissive for delete to authenticated
  using (tenant_id = get_current_tenant());

create or replace function public.guard_resolved_approval_request() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then return new; end if;
  if old.status in ('approved','rejected') then
    if (to_jsonb(new) - 'consumed_at' - 'updated_at') is distinct from (to_jsonb(old) - 'consumed_at' - 'updated_at') then
      raise exception 'RESOLVED_REQUEST_FROZEN' using errcode = '23503', hint = 'طلب اعتماد تم البت فيه لا يُعدَّل';
    end if;
  end if;
  return new;
end $$;
revoke execute on function public.guard_resolved_approval_request() from public, anon, authenticated;
create trigger guard_resolved_approval_request before update on public.approval_requests for each row execute function public.guard_resolved_approval_request();
