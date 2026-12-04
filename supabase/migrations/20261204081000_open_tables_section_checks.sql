-- 20261204081000_open_tables_section_checks.sql
-- Additive: RESTRICTIVE policies only. No policy is replaced, no data touched.
-- Each of these tables carried one PERMISSIVE tenant policy (plus generated tenant
-- isolation policies), so any member of the tenant could write to it.
--
-- Section mapping:
--   attendance_records, leave_requests      -> attendance
--   report_templates                        -> reports
--   customer_communications, reminders      -> customers
--   approval_requests, approval_records     -> the document sections they gate
--                                              (invoices / sales_orders / purchase_orders / expenses);
--                                              resolving an approval is a settings-level action until a
--                                              dedicated approvals key exists in the catalog.
-- check_section_permission returns true for admin everywhere, so admin keeps full access.

-- attendance
create policy attendance_records_section_select on public.attendance_records
  as restrictive for select to authenticated
  using (public.check_section_permission(auth.uid(), 'attendance', 'view'));
create policy attendance_records_section_insert on public.attendance_records
  as restrictive for insert to authenticated
  with check (public.check_section_permission(auth.uid(), 'attendance', 'create'));
create policy attendance_records_section_update on public.attendance_records
  as restrictive for update to authenticated
  using (public.check_section_permission(auth.uid(), 'attendance', 'edit'))
  with check (public.check_section_permission(auth.uid(), 'attendance', 'edit'));
create policy attendance_records_section_delete on public.attendance_records
  as restrictive for delete to authenticated
  using (public.check_section_permission(auth.uid(), 'attendance', 'delete'));

create policy leave_requests_section_select on public.leave_requests
  as restrictive for select to authenticated
  using (public.check_section_permission(auth.uid(), 'attendance', 'view'));
create policy leave_requests_section_insert on public.leave_requests
  as restrictive for insert to authenticated
  with check (public.check_section_permission(auth.uid(), 'attendance', 'create'));
create policy leave_requests_section_update on public.leave_requests
  as restrictive for update to authenticated
  using (public.check_section_permission(auth.uid(), 'attendance', 'edit'))
  with check (public.check_section_permission(auth.uid(), 'attendance', 'edit'));
create policy leave_requests_section_delete on public.leave_requests
  as restrictive for delete to authenticated
  using (public.check_section_permission(auth.uid(), 'attendance', 'delete'));

-- reports
create policy report_templates_section_select on public.report_templates
  as restrictive for select to authenticated
  using (public.check_section_permission(auth.uid(), 'reports', 'view'));
create policy report_templates_section_insert on public.report_templates
  as restrictive for insert to authenticated
  with check (public.check_section_permission(auth.uid(), 'reports', 'create'));
create policy report_templates_section_update on public.report_templates
  as restrictive for update to authenticated
  using (public.check_section_permission(auth.uid(), 'reports', 'edit'))
  with check (public.check_section_permission(auth.uid(), 'reports', 'edit'));
create policy report_templates_section_delete on public.report_templates
  as restrictive for delete to authenticated
  using (public.check_section_permission(auth.uid(), 'reports', 'delete'));

-- customers
create policy customer_communications_section_select on public.customer_communications
  as restrictive for select to authenticated
  using (public.check_section_permission(auth.uid(), 'customers', 'view'));
create policy customer_communications_section_insert on public.customer_communications
  as restrictive for insert to authenticated
  with check (public.check_section_permission(auth.uid(), 'customers', 'create'));
create policy customer_communications_section_update on public.customer_communications
  as restrictive for update to authenticated
  using (public.check_section_permission(auth.uid(), 'customers', 'edit'))
  with check (public.check_section_permission(auth.uid(), 'customers', 'edit'));
create policy customer_communications_section_delete on public.customer_communications
  as restrictive for delete to authenticated
  using (public.check_section_permission(auth.uid(), 'customers', 'delete'));

create policy customer_reminders_section_select on public.customer_reminders
  as restrictive for select to authenticated
  using (public.check_section_permission(auth.uid(), 'customers', 'view'));
create policy customer_reminders_section_insert on public.customer_reminders
  as restrictive for insert to authenticated
  with check (public.check_section_permission(auth.uid(), 'customers', 'create'));
create policy customer_reminders_section_update on public.customer_reminders
  as restrictive for update to authenticated
  using (public.check_section_permission(auth.uid(), 'customers', 'edit'))
  with check (public.check_section_permission(auth.uid(), 'customers', 'edit'));
create policy customer_reminders_section_delete on public.customer_reminders
  as restrictive for delete to authenticated
  using (public.check_section_permission(auth.uid(), 'customers', 'delete'));

-- approvals: anyone who can create one of the gated documents may raise a request
create policy approval_requests_section_select on public.approval_requests
  as restrictive for select to authenticated
  using (
    public.check_section_permission(auth.uid(), 'invoices', 'view')
    or public.check_section_permission(auth.uid(), 'sales_orders', 'view')
    or public.check_section_permission(auth.uid(), 'purchase_orders', 'view')
    or public.check_section_permission(auth.uid(), 'expenses', 'view')
  );
create policy approval_requests_section_insert on public.approval_requests
  as restrictive for insert to authenticated
  with check (
    public.check_section_permission(auth.uid(), 'invoices', 'create')
    or public.check_section_permission(auth.uid(), 'sales_orders', 'create')
    or public.check_section_permission(auth.uid(), 'purchase_orders', 'create')
    or public.check_section_permission(auth.uid(), 'expenses', 'create')
  );
create policy approval_requests_section_update on public.approval_requests
  as restrictive for update to authenticated
  using (public.check_section_permission(auth.uid(), 'settings', 'edit'))
  with check (public.check_section_permission(auth.uid(), 'settings', 'edit'));
create policy approval_requests_section_delete on public.approval_requests
  as restrictive for delete to authenticated
  using (public.check_section_permission(auth.uid(), 'settings', 'edit'));

create policy approval_records_section_select on public.approval_records
  as restrictive for select to authenticated
  using (
    public.check_section_permission(auth.uid(), 'invoices', 'view')
    or public.check_section_permission(auth.uid(), 'sales_orders', 'view')
    or public.check_section_permission(auth.uid(), 'purchase_orders', 'view')
    or public.check_section_permission(auth.uid(), 'expenses', 'view')
  );
create policy approval_records_section_insert on public.approval_records
  as restrictive for insert to authenticated
  with check (
    public.check_section_permission(auth.uid(), 'invoices', 'create')
    or public.check_section_permission(auth.uid(), 'sales_orders', 'create')
    or public.check_section_permission(auth.uid(), 'purchase_orders', 'create')
    or public.check_section_permission(auth.uid(), 'expenses', 'create')
  );
create policy approval_records_section_update on public.approval_records
  as restrictive for update to authenticated
  using (public.check_section_permission(auth.uid(), 'settings', 'edit'))
  with check (public.check_section_permission(auth.uid(), 'settings', 'edit'));
create policy approval_records_section_delete on public.approval_records
  as restrictive for delete to authenticated
  using (public.check_section_permission(auth.uid(), 'settings', 'edit'));
