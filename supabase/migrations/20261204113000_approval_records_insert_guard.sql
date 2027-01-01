-- FIX-023: "Tenant users can create approval records" allowed any member to insert an
-- approval record with any status, approved_by included. Postgres ORs permissive
-- policies, so the restrictive section check underneath did not stop a member who had
-- create rights on invoices/orders: they could insert status='approved' and the
-- document would read as approved in reports and in the audit trail.
--
-- The app only ever opens a request as pending (useApprovalChain.createApprovalRequest);
-- approvals and rejections go through UPDATE, which is already limited to admin and
-- accountant with the settings/edit section. So the insert path is narrowed to exactly
-- what the app does: a fresh pending request, no approvers, no rejection reason.
drop policy if exists "Tenant users can create approval records" on public.approval_records;

drop policy if exists approval_records_open_pending on public.approval_records;
create policy approval_records_open_pending
  on public.approval_records
  for insert
  with check (
    tenant_id = public.get_current_tenant()
    and status = 'pending'
    and (approved_by is null or cardinality(approved_by) = 0)
    and rejection_reason is null
  );
