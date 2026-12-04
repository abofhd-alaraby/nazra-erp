-- FIX-022: a chain approver reads only the requests of the chain's own type.
-- approval_chains.entity_type and approval_requests.request_type are the same vocabulary (the approvals page maps
-- entity_type = request_type; request_type defaults to 'invoice').
drop policy if exists approval_requests_read_scoped on public.approval_requests;
create policy approval_requests_read_scoped on public.approval_requests as permissive for select to authenticated
  using (tenant_id = get_current_tenant() and (
    requested_by = auth.uid()
    or has_role(auth.uid(), 'admin'::app_role)
    or has_role(auth.uid(), 'accountant'::app_role)
    or exists (select 1 from public.approval_chains c join public.user_roles ur on ur.user_id = auth.uid()
               where c.tenant_id = get_current_tenant() and c.is_active
                 and c.entity_type = approval_requests.request_type
                 and ur.role::text = any (c.approver_roles))));
