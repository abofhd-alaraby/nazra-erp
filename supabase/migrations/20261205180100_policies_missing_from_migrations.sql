-- 20261205180100_policies_missing_from_migrations
-- Row level security policies that exist on the live database but not in a database built from
-- the migrations: 355 policies on 86 tables. 343 of them are the RESTRICTIVE <table>_tenant_restrict_*
-- policies that isolate each company's rows (they were only kept in supabase/repairs/policies_from_live.sql).
-- The rest are a few section/draft/lock policies and policies whose live definition differs from the
-- one the migrations build. Definitions come from pg_policies on the live database.
-- Why this file is dated after the other migrations: every table it touches must already exist.
-- Idempotent (drop policy if exists + create policy): on the live database it re-creates the same policies.

drop policy if exists "activity_logs_tenant_restrict_delete" on public.activity_logs;
create policy activity_logs_tenant_restrict_delete on public.activity_logs as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "activity_logs_tenant_restrict_insert" on public.activity_logs;
create policy activity_logs_tenant_restrict_insert on public.activity_logs as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "activity_logs_tenant_restrict_select" on public.activity_logs;
create policy activity_logs_tenant_restrict_select on public.activity_logs as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "activity_logs_tenant_restrict_update" on public.activity_logs;
create policy activity_logs_tenant_restrict_update on public.activity_logs as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "approval_chains_tenant_restrict_delete" on public.approval_chains;
create policy approval_chains_tenant_restrict_delete on public.approval_chains as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "approval_chains_tenant_restrict_insert" on public.approval_chains;
create policy approval_chains_tenant_restrict_insert on public.approval_chains as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "approval_chains_tenant_restrict_select" on public.approval_chains;
create policy approval_chains_tenant_restrict_select on public.approval_chains as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "approval_chains_tenant_restrict_update" on public.approval_chains;
create policy approval_chains_tenant_restrict_update on public.approval_chains as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "approval_records_tenant_restrict_delete" on public.approval_records;
create policy approval_records_tenant_restrict_delete on public.approval_records as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "approval_records_tenant_restrict_insert" on public.approval_records;
create policy approval_records_tenant_restrict_insert on public.approval_records as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "approval_records_tenant_restrict_select" on public.approval_records;
create policy approval_records_tenant_restrict_select on public.approval_records as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "approval_records_tenant_restrict_update" on public.approval_records;
create policy approval_records_tenant_restrict_update on public.approval_records as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "attachments_tenant_restrict_delete" on public.attachments;
create policy attachments_tenant_restrict_delete on public.attachments as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "attachments_tenant_restrict_insert" on public.attachments;
create policy attachments_tenant_restrict_insert on public.attachments as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "attachments_tenant_restrict_select" on public.attachments;
create policy attachments_tenant_restrict_select on public.attachments as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "attachments_tenant_restrict_update" on public.attachments;
create policy attachments_tenant_restrict_update on public.attachments as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "attendance_records_tenant_restrict_delete" on public.attendance_records;
create policy attendance_records_tenant_restrict_delete on public.attendance_records as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "attendance_records_tenant_restrict_insert" on public.attendance_records;
create policy attendance_records_tenant_restrict_insert on public.attendance_records as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "attendance_records_tenant_restrict_select" on public.attendance_records;
create policy attendance_records_tenant_restrict_select on public.attendance_records as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "attendance_records_tenant_restrict_update" on public.attendance_records;
create policy attendance_records_tenant_restrict_update on public.attendance_records as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "audit_trail_tenant_restrict_delete" on public.audit_trail;
create policy audit_trail_tenant_restrict_delete on public.audit_trail as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "audit_trail_tenant_restrict_insert" on public.audit_trail;
create policy audit_trail_tenant_restrict_insert on public.audit_trail as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "audit_trail_tenant_restrict_select" on public.audit_trail;
create policy audit_trail_tenant_restrict_select on public.audit_trail as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "audit_trail_tenant_restrict_update" on public.audit_trail;
create policy audit_trail_tenant_restrict_update on public.audit_trail as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "bank_accounts_tenant_restrict_delete" on public.bank_accounts;
create policy bank_accounts_tenant_restrict_delete on public.bank_accounts as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "bank_accounts_tenant_restrict_insert" on public.bank_accounts;
create policy bank_accounts_tenant_restrict_insert on public.bank_accounts as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "bank_accounts_tenant_restrict_select" on public.bank_accounts;
create policy bank_accounts_tenant_restrict_select on public.bank_accounts as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "bank_accounts_tenant_restrict_update" on public.bank_accounts;
create policy bank_accounts_tenant_restrict_update on public.bank_accounts as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "cash_registers_tenant_restrict_delete" on public.cash_registers;
create policy cash_registers_tenant_restrict_delete on public.cash_registers as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "cash_registers_tenant_restrict_insert" on public.cash_registers;
create policy cash_registers_tenant_restrict_insert on public.cash_registers as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "cash_registers_tenant_restrict_select" on public.cash_registers;
create policy cash_registers_tenant_restrict_select on public.cash_registers as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "cash_registers_tenant_restrict_update" on public.cash_registers;
create policy cash_registers_tenant_restrict_update on public.cash_registers as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "cash_transactions_tenant_restrict_delete" on public.cash_transactions;
create policy cash_transactions_tenant_restrict_delete on public.cash_transactions as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "cash_transactions_tenant_restrict_insert" on public.cash_transactions;
create policy cash_transactions_tenant_restrict_insert on public.cash_transactions as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "cash_transactions_tenant_restrict_select" on public.cash_transactions;
create policy cash_transactions_tenant_restrict_select on public.cash_transactions as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "cash_transactions_tenant_restrict_update" on public.cash_transactions;
create policy cash_transactions_tenant_restrict_update on public.cash_transactions as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "chart_of_accounts_tenant_restrict_delete" on public.chart_of_accounts;
create policy chart_of_accounts_tenant_restrict_delete on public.chart_of_accounts as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "chart_of_accounts_tenant_restrict_insert" on public.chart_of_accounts;
create policy chart_of_accounts_tenant_restrict_insert on public.chart_of_accounts as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "chart_of_accounts_tenant_restrict_select" on public.chart_of_accounts;
create policy chart_of_accounts_tenant_restrict_select on public.chart_of_accounts as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "chart_of_accounts_tenant_restrict_update" on public.chart_of_accounts;
create policy chart_of_accounts_tenant_restrict_update on public.chart_of_accounts as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "company_settings_tenant_restrict_delete" on public.company_settings;
create policy company_settings_tenant_restrict_delete on public.company_settings as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "company_settings_tenant_restrict_insert" on public.company_settings;
create policy company_settings_tenant_restrict_insert on public.company_settings as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "company_settings_tenant_restrict_select" on public.company_settings;
create policy company_settings_tenant_restrict_select on public.company_settings as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "company_settings_tenant_restrict_update" on public.company_settings;
create policy company_settings_tenant_restrict_update on public.company_settings as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "credit_note_items_tenant_restrict_delete" on public.credit_note_items;
create policy credit_note_items_tenant_restrict_delete on public.credit_note_items as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "credit_note_items_tenant_restrict_insert" on public.credit_note_items;
create policy credit_note_items_tenant_restrict_insert on public.credit_note_items as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "credit_note_items_tenant_restrict_select" on public.credit_note_items;
create policy credit_note_items_tenant_restrict_select on public.credit_note_items as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "credit_note_items_tenant_restrict_update" on public.credit_note_items;
create policy credit_note_items_tenant_restrict_update on public.credit_note_items as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "credit_notes_tenant_restrict_delete" on public.credit_notes;
create policy credit_notes_tenant_restrict_delete on public.credit_notes as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "credit_notes_tenant_restrict_insert" on public.credit_notes;
create policy credit_notes_tenant_restrict_insert on public.credit_notes as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "credit_notes_tenant_restrict_select" on public.credit_notes;
create policy credit_notes_tenant_restrict_select on public.credit_notes as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "credit_notes_tenant_restrict_update" on public.credit_notes;
create policy credit_notes_tenant_restrict_update on public.credit_notes as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "custom_roles_tenant_restrict_delete" on public.custom_roles;
create policy custom_roles_tenant_restrict_delete on public.custom_roles as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "custom_roles_tenant_restrict_insert" on public.custom_roles;
create policy custom_roles_tenant_restrict_insert on public.custom_roles as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "custom_roles_tenant_restrict_select" on public.custom_roles;
create policy custom_roles_tenant_restrict_select on public.custom_roles as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "custom_roles_tenant_restrict_update" on public.custom_roles;
create policy custom_roles_tenant_restrict_update on public.custom_roles as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "Authenticated can view addresses" on public.customer_addresses;
create policy "Authenticated can view addresses" on public.customer_addresses as permissive for select to authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "customer_addresses_tenant_restrict_delete" on public.customer_addresses;
create policy customer_addresses_tenant_restrict_delete on public.customer_addresses as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "customer_addresses_tenant_restrict_insert" on public.customer_addresses;
create policy customer_addresses_tenant_restrict_insert on public.customer_addresses as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "customer_addresses_tenant_restrict_select" on public.customer_addresses;
create policy customer_addresses_tenant_restrict_select on public.customer_addresses as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "customer_addresses_tenant_restrict_update" on public.customer_addresses;
create policy customer_addresses_tenant_restrict_update on public.customer_addresses as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "customer_categories_tenant_restrict_delete" on public.customer_categories;
create policy customer_categories_tenant_restrict_delete on public.customer_categories as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "customer_categories_tenant_restrict_insert" on public.customer_categories;
create policy customer_categories_tenant_restrict_insert on public.customer_categories as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "customer_categories_tenant_restrict_select" on public.customer_categories;
create policy customer_categories_tenant_restrict_select on public.customer_categories as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "customer_categories_tenant_restrict_update" on public.customer_categories;
create policy customer_categories_tenant_restrict_update on public.customer_categories as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "customer_communications_tenant_restrict_delete" on public.customer_communications;
create policy customer_communications_tenant_restrict_delete on public.customer_communications as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "customer_communications_tenant_restrict_insert" on public.customer_communications;
create policy customer_communications_tenant_restrict_insert on public.customer_communications as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "customer_communications_tenant_restrict_select" on public.customer_communications;
create policy customer_communications_tenant_restrict_select on public.customer_communications as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "customer_communications_tenant_restrict_update" on public.customer_communications;
create policy customer_communications_tenant_restrict_update on public.customer_communications as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "customer_notes_tenant_restrict_delete" on public.customer_notes;
create policy customer_notes_tenant_restrict_delete on public.customer_notes as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "customer_notes_tenant_restrict_insert" on public.customer_notes;
create policy customer_notes_tenant_restrict_insert on public.customer_notes as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "customer_notes_tenant_restrict_select" on public.customer_notes;
create policy customer_notes_tenant_restrict_select on public.customer_notes as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "customer_notes_tenant_restrict_update" on public.customer_notes;
create policy customer_notes_tenant_restrict_update on public.customer_notes as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "customer_reminders_tenant_restrict_delete" on public.customer_reminders;
create policy customer_reminders_tenant_restrict_delete on public.customer_reminders as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "customer_reminders_tenant_restrict_insert" on public.customer_reminders;
create policy customer_reminders_tenant_restrict_insert on public.customer_reminders as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "customer_reminders_tenant_restrict_select" on public.customer_reminders;
create policy customer_reminders_tenant_restrict_select on public.customer_reminders as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "customer_reminders_tenant_restrict_update" on public.customer_reminders;
create policy customer_reminders_tenant_restrict_update on public.customer_reminders as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "Authenticated can view customers" on public.customers;
create policy "Authenticated can view customers" on public.customers as permissive for select to authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "customers_tenant_restrict_delete" on public.customers;
create policy customers_tenant_restrict_delete on public.customers as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "customers_tenant_restrict_insert" on public.customers;
create policy customers_tenant_restrict_insert on public.customers as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "customers_tenant_restrict_select" on public.customers;
create policy customers_tenant_restrict_select on public.customers as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "customers_tenant_restrict_update" on public.customers;
create policy customers_tenant_restrict_update on public.customers as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "delivery_note_items_tenant_restrict_delete" on public.delivery_note_items;
create policy delivery_note_items_tenant_restrict_delete on public.delivery_note_items as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "delivery_note_items_tenant_restrict_insert" on public.delivery_note_items;
create policy delivery_note_items_tenant_restrict_insert on public.delivery_note_items as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "delivery_note_items_tenant_restrict_select" on public.delivery_note_items;
create policy delivery_note_items_tenant_restrict_select on public.delivery_note_items as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "delivery_note_items_tenant_restrict_update" on public.delivery_note_items;
create policy delivery_note_items_tenant_restrict_update on public.delivery_note_items as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "delivery_notes_tenant_restrict_delete" on public.delivery_notes;
create policy delivery_notes_tenant_restrict_delete on public.delivery_notes as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "delivery_notes_tenant_restrict_insert" on public.delivery_notes;
create policy delivery_notes_tenant_restrict_insert on public.delivery_notes as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "delivery_notes_tenant_restrict_select" on public.delivery_notes;
create policy delivery_notes_tenant_restrict_select on public.delivery_notes as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "delivery_notes_tenant_restrict_update" on public.delivery_notes;
create policy delivery_notes_tenant_restrict_update on public.delivery_notes as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "Admins read dispatcher event executions" on public.dispatcher_event_executions;
create policy "Admins read dispatcher event executions" on public.dispatcher_event_executions as permissive for select to authenticated using ((has_role(auth.uid(), 'admin'::app_role) AND (tenant_id = get_current_tenant())));

drop policy if exists "dispatcher_event_executions_tenant_restrict_delete" on public.dispatcher_event_executions;
create policy dispatcher_event_executions_tenant_restrict_delete on public.dispatcher_event_executions as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "dispatcher_event_executions_tenant_restrict_insert" on public.dispatcher_event_executions;
create policy dispatcher_event_executions_tenant_restrict_insert on public.dispatcher_event_executions as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "dispatcher_event_executions_tenant_restrict_select" on public.dispatcher_event_executions;
create policy dispatcher_event_executions_tenant_restrict_select on public.dispatcher_event_executions as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "dispatcher_event_executions_tenant_restrict_update" on public.dispatcher_event_executions;
create policy dispatcher_event_executions_tenant_restrict_update on public.dispatcher_event_executions as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "document_posting_log_tenant_restrict_delete" on public.document_posting_log;
create policy document_posting_log_tenant_restrict_delete on public.document_posting_log as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "document_posting_log_tenant_restrict_insert" on public.document_posting_log;
create policy document_posting_log_tenant_restrict_insert on public.document_posting_log as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "document_posting_log_tenant_restrict_select" on public.document_posting_log;
create policy document_posting_log_tenant_restrict_select on public.document_posting_log as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "document_posting_log_tenant_restrict_update" on public.document_posting_log;
create policy document_posting_log_tenant_restrict_update on public.document_posting_log as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "dpl_tenant_select" on public.document_posting_log;
create policy dpl_tenant_select on public.document_posting_log as permissive for select to authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "domain_events_tenant_restrict_delete" on public.domain_events;
create policy domain_events_tenant_restrict_delete on public.domain_events as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "domain_events_tenant_restrict_insert" on public.domain_events;
create policy domain_events_tenant_restrict_insert on public.domain_events as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "domain_events_tenant_restrict_select" on public.domain_events;
create policy domain_events_tenant_restrict_select on public.domain_events as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "domain_events_tenant_restrict_update" on public.domain_events;
create policy domain_events_tenant_restrict_update on public.domain_events as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "employees_tenant_restrict_delete" on public.employees;
create policy employees_tenant_restrict_delete on public.employees as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "employees_tenant_restrict_select" on public.employees;
create policy employees_tenant_restrict_select on public.employees as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "employees_tenant_restrict_update" on public.employees;
create policy employees_tenant_restrict_update on public.employees as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "expense_categories_tenant_restrict_delete" on public.expense_categories;
create policy expense_categories_tenant_restrict_delete on public.expense_categories as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "expense_categories_tenant_restrict_insert" on public.expense_categories;
create policy expense_categories_tenant_restrict_insert on public.expense_categories as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "expense_categories_tenant_restrict_select" on public.expense_categories;
create policy expense_categories_tenant_restrict_select on public.expense_categories as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "expense_categories_tenant_restrict_update" on public.expense_categories;
create policy expense_categories_tenant_restrict_update on public.expense_categories as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "expenses_tenant_restrict_delete" on public.expenses;
create policy expenses_tenant_restrict_delete on public.expenses as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "expenses_tenant_restrict_insert" on public.expenses;
create policy expenses_tenant_restrict_insert on public.expenses as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "expenses_tenant_restrict_select" on public.expenses;
create policy expenses_tenant_restrict_select on public.expenses as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "expenses_tenant_restrict_update" on public.expenses;
create policy expenses_tenant_restrict_update on public.expenses as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "export_templates_tenant_restrict_delete" on public.export_templates;
create policy export_templates_tenant_restrict_delete on public.export_templates as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "export_templates_tenant_restrict_insert" on public.export_templates;
create policy export_templates_tenant_restrict_insert on public.export_templates as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "export_templates_tenant_restrict_select" on public.export_templates;
create policy export_templates_tenant_restrict_select on public.export_templates as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "export_templates_tenant_restrict_update" on public.export_templates;
create policy export_templates_tenant_restrict_update on public.export_templates as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "fiscal_periods_tenant_restrict_delete" on public.fiscal_periods;
create policy fiscal_periods_tenant_restrict_delete on public.fiscal_periods as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "fiscal_periods_tenant_restrict_insert" on public.fiscal_periods;
create policy fiscal_periods_tenant_restrict_insert on public.fiscal_periods as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "fiscal_periods_tenant_restrict_select" on public.fiscal_periods;
create policy fiscal_periods_tenant_restrict_select on public.fiscal_periods as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "fiscal_periods_tenant_restrict_update" on public.fiscal_periods;
create policy fiscal_periods_tenant_restrict_update on public.fiscal_periods as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "goods_receipt_items_tenant_restrict_delete" on public.goods_receipt_items;
create policy goods_receipt_items_tenant_restrict_delete on public.goods_receipt_items as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "goods_receipt_items_tenant_restrict_insert" on public.goods_receipt_items;
create policy goods_receipt_items_tenant_restrict_insert on public.goods_receipt_items as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "goods_receipt_items_tenant_restrict_select" on public.goods_receipt_items;
create policy goods_receipt_items_tenant_restrict_select on public.goods_receipt_items as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "goods_receipt_items_tenant_restrict_update" on public.goods_receipt_items;
create policy goods_receipt_items_tenant_restrict_update on public.goods_receipt_items as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "goods_receipts_section_select" on public.goods_receipts;
create policy goods_receipts_section_select on public.goods_receipts as restrictive for select to authenticated using ((check_section_permission(auth.uid(), 'inventory'::text, 'view'::text) AND (has_role(auth.uid(), 'admin'::app_role) OR has_role(auth.uid(), 'accountant'::app_role) OR has_role(auth.uid(), 'warehouse'::app_role))));

drop policy if exists "goods_receipts_tenant_restrict_delete" on public.goods_receipts;
create policy goods_receipts_tenant_restrict_delete on public.goods_receipts as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "goods_receipts_tenant_restrict_insert" on public.goods_receipts;
create policy goods_receipts_tenant_restrict_insert on public.goods_receipts as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "goods_receipts_tenant_restrict_select" on public.goods_receipts;
create policy goods_receipts_tenant_restrict_select on public.goods_receipts as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "goods_receipts_tenant_restrict_update" on public.goods_receipts;
create policy goods_receipts_tenant_restrict_update on public.goods_receipts as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "invoice_events_tenant_restrict_delete" on public.invoice_events;
create policy invoice_events_tenant_restrict_delete on public.invoice_events as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "invoice_events_tenant_restrict_insert" on public.invoice_events;
create policy invoice_events_tenant_restrict_insert on public.invoice_events as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "invoice_events_tenant_restrict_select" on public.invoice_events;
create policy invoice_events_tenant_restrict_select on public.invoice_events as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "invoice_events_tenant_restrict_update" on public.invoice_events;
create policy invoice_events_tenant_restrict_update on public.invoice_events as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "invoice_items_delete_needs_permission" on public.invoice_items;
create policy invoice_items_delete_needs_permission on public.invoice_items as restrictive for delete to authenticated using (check_permission_item('invoices.delete_line'::text));

drop policy if exists "invoice_items_tenant_restrict_delete" on public.invoice_items;
create policy invoice_items_tenant_restrict_delete on public.invoice_items as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "invoice_items_tenant_restrict_insert" on public.invoice_items;
create policy invoice_items_tenant_restrict_insert on public.invoice_items as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "invoice_items_tenant_restrict_select" on public.invoice_items;
create policy invoice_items_tenant_restrict_select on public.invoice_items as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "invoice_items_tenant_restrict_update" on public.invoice_items;
create policy invoice_items_tenant_restrict_update on public.invoice_items as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "invoices_hide_cancelled" on public.invoices;
create policy invoices_hide_cancelled on public.invoices as restrictive for select to authenticated using ((((status)::text IS DISTINCT FROM 'cancelled'::text) OR check_permission_item('invoices.view_cancelled'::text)));

drop policy if exists "invoices_hide_drafts" on public.invoices;
create policy invoices_hide_drafts on public.invoices as restrictive for select to authenticated using ((((status)::text IS DISTINCT FROM 'draft'::text) OR check_permission_item('invoices.view_drafts'::text)));

drop policy if exists "invoices_lock_after_approval" on public.invoices;
create policy invoices_lock_after_approval on public.invoices as restrictive for update to authenticated using (((approval_status IS DISTINCT FROM 'approved'::text) OR check_permission_item('invoices.edit_after_approval'::text)));

drop policy if exists "invoices_tenant_restrict_delete" on public.invoices;
create policy invoices_tenant_restrict_delete on public.invoices as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "invoices_tenant_restrict_insert" on public.invoices;
create policy invoices_tenant_restrict_insert on public.invoices as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "invoices_tenant_restrict_select" on public.invoices;
create policy invoices_tenant_restrict_select on public.invoices as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "invoices_tenant_restrict_update" on public.invoices;
create policy invoices_tenant_restrict_update on public.invoices as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "journal_entries_tenant_restrict_delete" on public.journal_entries;
create policy journal_entries_tenant_restrict_delete on public.journal_entries as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "journal_entries_tenant_restrict_insert" on public.journal_entries;
create policy journal_entries_tenant_restrict_insert on public.journal_entries as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "journal_entries_tenant_restrict_select" on public.journal_entries;
create policy journal_entries_tenant_restrict_select on public.journal_entries as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "journal_entries_tenant_restrict_update" on public.journal_entries;
create policy journal_entries_tenant_restrict_update on public.journal_entries as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "journal_reversals_tenant_restrict_delete" on public.journal_reversals;
create policy journal_reversals_tenant_restrict_delete on public.journal_reversals as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "journal_reversals_tenant_restrict_insert" on public.journal_reversals;
create policy journal_reversals_tenant_restrict_insert on public.journal_reversals as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "journal_reversals_tenant_restrict_select" on public.journal_reversals;
create policy journal_reversals_tenant_restrict_select on public.journal_reversals as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "journal_reversals_tenant_restrict_update" on public.journal_reversals;
create policy journal_reversals_tenant_restrict_update on public.journal_reversals as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "journals_tenant_restrict_delete" on public.journals;
create policy journals_tenant_restrict_delete on public.journals as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "journals_tenant_restrict_insert" on public.journals;
create policy journals_tenant_restrict_insert on public.journals as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "journals_tenant_restrict_select" on public.journals;
create policy journals_tenant_restrict_select on public.journals as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "journals_tenant_restrict_update" on public.journals;
create policy journals_tenant_restrict_update on public.journals as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "leave_requests_tenant_restrict_delete" on public.leave_requests;
create policy leave_requests_tenant_restrict_delete on public.leave_requests as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "leave_requests_tenant_restrict_insert" on public.leave_requests;
create policy leave_requests_tenant_restrict_insert on public.leave_requests as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "leave_requests_tenant_restrict_select" on public.leave_requests;
create policy leave_requests_tenant_restrict_select on public.leave_requests as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "leave_requests_tenant_restrict_update" on public.leave_requests;
create policy leave_requests_tenant_restrict_update on public.leave_requests as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "notifications_tenant_restrict_delete" on public.notifications;
create policy notifications_tenant_restrict_delete on public.notifications as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "notifications_tenant_restrict_insert" on public.notifications;
create policy notifications_tenant_restrict_insert on public.notifications as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "notifications_tenant_restrict_select" on public.notifications;
create policy notifications_tenant_restrict_select on public.notifications as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "notifications_tenant_restrict_update" on public.notifications;
create policy notifications_tenant_restrict_update on public.notifications as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "operation_idempotency_tenant_restrict_delete" on public.operation_idempotency;
create policy operation_idempotency_tenant_restrict_delete on public.operation_idempotency as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "operation_idempotency_tenant_restrict_insert" on public.operation_idempotency;
create policy operation_idempotency_tenant_restrict_insert on public.operation_idempotency as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "operation_idempotency_tenant_restrict_select" on public.operation_idempotency;
create policy operation_idempotency_tenant_restrict_select on public.operation_idempotency as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "operation_idempotency_tenant_restrict_update" on public.operation_idempotency;
create policy operation_idempotency_tenant_restrict_update on public.operation_idempotency as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "payments_tenant_restrict_delete" on public.payments;
create policy payments_tenant_restrict_delete on public.payments as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "payments_tenant_restrict_insert" on public.payments;
create policy payments_tenant_restrict_insert on public.payments as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "payments_tenant_restrict_select" on public.payments;
create policy payments_tenant_restrict_select on public.payments as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "payments_tenant_restrict_update" on public.payments;
create policy payments_tenant_restrict_update on public.payments as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "pdf_export_jobs_tenant_restrict_delete" on public.pdf_export_jobs;
create policy pdf_export_jobs_tenant_restrict_delete on public.pdf_export_jobs as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "pdf_export_jobs_tenant_restrict_insert" on public.pdf_export_jobs;
create policy pdf_export_jobs_tenant_restrict_insert on public.pdf_export_jobs as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "pdf_export_jobs_tenant_restrict_select" on public.pdf_export_jobs;
create policy pdf_export_jobs_tenant_restrict_select on public.pdf_export_jobs as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "pdf_export_jobs_tenant_restrict_update" on public.pdf_export_jobs;
create policy pdf_export_jobs_tenant_restrict_update on public.pdf_export_jobs as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "permission_matrix_cache_tenant_restrict_delete" on public.permission_matrix_cache;
create policy permission_matrix_cache_tenant_restrict_delete on public.permission_matrix_cache as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "permission_matrix_cache_tenant_restrict_insert" on public.permission_matrix_cache;
create policy permission_matrix_cache_tenant_restrict_insert on public.permission_matrix_cache as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "permission_matrix_cache_tenant_restrict_select" on public.permission_matrix_cache;
create policy permission_matrix_cache_tenant_restrict_select on public.permission_matrix_cache as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "permission_matrix_cache_tenant_restrict_update" on public.permission_matrix_cache;
create policy permission_matrix_cache_tenant_restrict_update on public.permission_matrix_cache as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "posting_account_map_tenant_restrict_delete" on public.posting_account_map;
create policy posting_account_map_tenant_restrict_delete on public.posting_account_map as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "posting_account_map_tenant_restrict_insert" on public.posting_account_map;
create policy posting_account_map_tenant_restrict_insert on public.posting_account_map as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "posting_account_map_tenant_restrict_select" on public.posting_account_map;
create policy posting_account_map_tenant_restrict_select on public.posting_account_map as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "posting_account_map_tenant_restrict_update" on public.posting_account_map;
create policy posting_account_map_tenant_restrict_update on public.posting_account_map as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "price_list_items_tenant_restrict_delete" on public.price_list_items;
create policy price_list_items_tenant_restrict_delete on public.price_list_items as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "price_list_items_tenant_restrict_insert" on public.price_list_items;
create policy price_list_items_tenant_restrict_insert on public.price_list_items as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "price_list_items_tenant_restrict_select" on public.price_list_items;
create policy price_list_items_tenant_restrict_select on public.price_list_items as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "price_list_items_tenant_restrict_update" on public.price_list_items;
create policy price_list_items_tenant_restrict_update on public.price_list_items as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "price_lists_tenant_restrict_delete" on public.price_lists;
create policy price_lists_tenant_restrict_delete on public.price_lists as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "price_lists_tenant_restrict_insert" on public.price_lists;
create policy price_lists_tenant_restrict_insert on public.price_lists as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "price_lists_tenant_restrict_select" on public.price_lists;
create policy price_lists_tenant_restrict_select on public.price_lists as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "price_lists_tenant_restrict_update" on public.price_lists;
create policy price_lists_tenant_restrict_update on public.price_lists as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "product_categories_tenant_restrict_delete" on public.product_categories;
create policy product_categories_tenant_restrict_delete on public.product_categories as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "product_categories_tenant_restrict_insert" on public.product_categories;
create policy product_categories_tenant_restrict_insert on public.product_categories as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "product_categories_tenant_restrict_select" on public.product_categories;
create policy product_categories_tenant_restrict_select on public.product_categories as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "product_categories_tenant_restrict_update" on public.product_categories;
create policy product_categories_tenant_restrict_update on public.product_categories as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "product_stock_tenant_restrict_delete" on public.product_stock;
create policy product_stock_tenant_restrict_delete on public.product_stock as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "product_stock_tenant_restrict_insert" on public.product_stock;
create policy product_stock_tenant_restrict_insert on public.product_stock as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "product_stock_tenant_restrict_select" on public.product_stock;
create policy product_stock_tenant_restrict_select on public.product_stock as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "product_stock_tenant_restrict_update" on public.product_stock;
create policy product_stock_tenant_restrict_update on public.product_stock as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "product_variants_tenant_restrict_delete" on public.product_variants;
create policy product_variants_tenant_restrict_delete on public.product_variants as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "product_variants_tenant_restrict_insert" on public.product_variants;
create policy product_variants_tenant_restrict_insert on public.product_variants as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "product_variants_tenant_restrict_select" on public.product_variants;
create policy product_variants_tenant_restrict_select on public.product_variants as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "product_variants_tenant_restrict_update" on public.product_variants;
create policy product_variants_tenant_restrict_update on public.product_variants as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "products_tenant_restrict_delete" on public.products;
create policy products_tenant_restrict_delete on public.products as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "products_tenant_restrict_insert" on public.products;
create policy products_tenant_restrict_insert on public.products as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "products_tenant_restrict_select" on public.products;
create policy products_tenant_restrict_select on public.products as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "products_tenant_restrict_update" on public.products;
create policy products_tenant_restrict_update on public.products as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "purchase_invoice_items_tenant_restrict_delete" on public.purchase_invoice_items;
create policy purchase_invoice_items_tenant_restrict_delete on public.purchase_invoice_items as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "purchase_invoice_items_tenant_restrict_insert" on public.purchase_invoice_items;
create policy purchase_invoice_items_tenant_restrict_insert on public.purchase_invoice_items as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "purchase_invoice_items_tenant_restrict_select" on public.purchase_invoice_items;
create policy purchase_invoice_items_tenant_restrict_select on public.purchase_invoice_items as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "purchase_invoice_items_tenant_restrict_update" on public.purchase_invoice_items;
create policy purchase_invoice_items_tenant_restrict_update on public.purchase_invoice_items as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "purchase_invoices_tenant_restrict_delete" on public.purchase_invoices;
create policy purchase_invoices_tenant_restrict_delete on public.purchase_invoices as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "purchase_invoices_tenant_restrict_insert" on public.purchase_invoices;
create policy purchase_invoices_tenant_restrict_insert on public.purchase_invoices as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "purchase_invoices_tenant_restrict_select" on public.purchase_invoices;
create policy purchase_invoices_tenant_restrict_select on public.purchase_invoices as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "purchase_invoices_tenant_restrict_update" on public.purchase_invoices;
create policy purchase_invoices_tenant_restrict_update on public.purchase_invoices as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "poi_delete" on public.purchase_order_items;
create policy poi_delete on public.purchase_order_items as permissive for delete to authenticated using (((tenant_id = get_current_tenant()) AND (has_role(auth.uid(), 'admin'::app_role) OR has_role(auth.uid(), 'warehouse'::app_role))));

drop policy if exists "poi_insert" on public.purchase_order_items;
create policy poi_insert on public.purchase_order_items as permissive for insert to authenticated with check (((tenant_id = get_current_tenant()) AND (has_role(auth.uid(), 'admin'::app_role) OR has_role(auth.uid(), 'warehouse'::app_role))));

drop policy if exists "poi_update" on public.purchase_order_items;
create policy poi_update on public.purchase_order_items as permissive for update to authenticated using (((tenant_id = get_current_tenant()) AND (has_role(auth.uid(), 'admin'::app_role) OR has_role(auth.uid(), 'warehouse'::app_role)))) with check (((tenant_id = get_current_tenant()) AND (has_role(auth.uid(), 'admin'::app_role) OR has_role(auth.uid(), 'warehouse'::app_role))));

drop policy if exists "purchase_order_items_tenant_restrict_delete" on public.purchase_order_items;
create policy purchase_order_items_tenant_restrict_delete on public.purchase_order_items as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "purchase_order_items_tenant_restrict_insert" on public.purchase_order_items;
create policy purchase_order_items_tenant_restrict_insert on public.purchase_order_items as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "purchase_order_items_tenant_restrict_select" on public.purchase_order_items;
create policy purchase_order_items_tenant_restrict_select on public.purchase_order_items as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "purchase_order_items_tenant_restrict_update" on public.purchase_order_items;
create policy purchase_order_items_tenant_restrict_update on public.purchase_order_items as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "purchase_orders_tenant_restrict_delete" on public.purchase_orders;
create policy purchase_orders_tenant_restrict_delete on public.purchase_orders as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "purchase_orders_tenant_restrict_insert" on public.purchase_orders;
create policy purchase_orders_tenant_restrict_insert on public.purchase_orders as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "purchase_orders_tenant_restrict_select" on public.purchase_orders;
create policy purchase_orders_tenant_restrict_select on public.purchase_orders as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "purchase_orders_tenant_restrict_update" on public.purchase_orders;
create policy purchase_orders_tenant_restrict_update on public.purchase_orders as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "push_subscriptions_tenant_restrict_delete" on public.push_subscriptions;
create policy push_subscriptions_tenant_restrict_delete on public.push_subscriptions as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "push_subscriptions_tenant_restrict_insert" on public.push_subscriptions;
create policy push_subscriptions_tenant_restrict_insert on public.push_subscriptions as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "push_subscriptions_tenant_restrict_select" on public.push_subscriptions;
create policy push_subscriptions_tenant_restrict_select on public.push_subscriptions as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "push_subscriptions_tenant_restrict_update" on public.push_subscriptions;
create policy push_subscriptions_tenant_restrict_update on public.push_subscriptions as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "quotation_items_tenant_restrict_delete" on public.quotation_items;
create policy quotation_items_tenant_restrict_delete on public.quotation_items as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "quotation_items_tenant_restrict_insert" on public.quotation_items;
create policy quotation_items_tenant_restrict_insert on public.quotation_items as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "quotation_items_tenant_restrict_select" on public.quotation_items;
create policy quotation_items_tenant_restrict_select on public.quotation_items as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "quotation_items_tenant_restrict_update" on public.quotation_items;
create policy quotation_items_tenant_restrict_update on public.quotation_items as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "quotations_tenant_restrict_delete" on public.quotations;
create policy quotations_tenant_restrict_delete on public.quotations as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "quotations_tenant_restrict_insert" on public.quotations;
create policy quotations_tenant_restrict_insert on public.quotations as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "quotations_tenant_restrict_select" on public.quotations;
create policy quotations_tenant_restrict_select on public.quotations as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "quotations_tenant_restrict_update" on public.quotations;
create policy quotations_tenant_restrict_update on public.quotations as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "quote_items_tenant_restrict_delete" on public.quote_items;
create policy quote_items_tenant_restrict_delete on public.quote_items as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "quote_items_tenant_restrict_insert" on public.quote_items;
create policy quote_items_tenant_restrict_insert on public.quote_items as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "quote_items_tenant_restrict_select" on public.quote_items;
create policy quote_items_tenant_restrict_select on public.quote_items as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "quote_items_tenant_restrict_update" on public.quote_items;
create policy quote_items_tenant_restrict_update on public.quote_items as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "quotes_tenant_restrict_delete" on public.quotes;
create policy quotes_tenant_restrict_delete on public.quotes as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "quotes_tenant_restrict_insert" on public.quotes;
create policy quotes_tenant_restrict_insert on public.quotes as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "quotes_tenant_restrict_select" on public.quotes;
create policy quotes_tenant_restrict_select on public.quotes as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "quotes_tenant_restrict_update" on public.quotes;
create policy quotes_tenant_restrict_update on public.quotes as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "rate_limits_tenant_restrict_delete" on public.rate_limits;
create policy rate_limits_tenant_restrict_delete on public.rate_limits as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "rate_limits_tenant_restrict_insert" on public.rate_limits;
create policy rate_limits_tenant_restrict_insert on public.rate_limits as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "rate_limits_tenant_restrict_select" on public.rate_limits;
create policy rate_limits_tenant_restrict_select on public.rate_limits as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "rate_limits_tenant_restrict_update" on public.rate_limits;
create policy rate_limits_tenant_restrict_update on public.rate_limits as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "report_templates_tenant_restrict_delete" on public.report_templates;
create policy report_templates_tenant_restrict_delete on public.report_templates as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "report_templates_tenant_restrict_insert" on public.report_templates;
create policy report_templates_tenant_restrict_insert on public.report_templates as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "report_templates_tenant_restrict_select" on public.report_templates;
create policy report_templates_tenant_restrict_select on public.report_templates as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "report_templates_tenant_restrict_update" on public.report_templates;
create policy report_templates_tenant_restrict_update on public.report_templates as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "restore_snapshots_tenant_restrict_delete" on public.restore_snapshots;
create policy restore_snapshots_tenant_restrict_delete on public.restore_snapshots as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "restore_snapshots_tenant_restrict_insert" on public.restore_snapshots;
create policy restore_snapshots_tenant_restrict_insert on public.restore_snapshots as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "restore_snapshots_tenant_restrict_select" on public.restore_snapshots;
create policy restore_snapshots_tenant_restrict_select on public.restore_snapshots as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "restore_snapshots_tenant_restrict_update" on public.restore_snapshots;
create policy restore_snapshots_tenant_restrict_update on public.restore_snapshots as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "role_field_permissions_tenant_restrict_delete" on public.role_field_permissions;
create policy role_field_permissions_tenant_restrict_delete on public.role_field_permissions as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "role_field_permissions_tenant_restrict_insert" on public.role_field_permissions;
create policy role_field_permissions_tenant_restrict_insert on public.role_field_permissions as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "role_field_permissions_tenant_restrict_select" on public.role_field_permissions;
create policy role_field_permissions_tenant_restrict_select on public.role_field_permissions as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "role_field_permissions_tenant_restrict_update" on public.role_field_permissions;
create policy role_field_permissions_tenant_restrict_update on public.role_field_permissions as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "role_limits_tenant_restrict_delete" on public.role_limits;
create policy role_limits_tenant_restrict_delete on public.role_limits as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "role_limits_tenant_restrict_insert" on public.role_limits;
create policy role_limits_tenant_restrict_insert on public.role_limits as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "role_limits_tenant_restrict_select" on public.role_limits;
create policy role_limits_tenant_restrict_select on public.role_limits as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "role_limits_tenant_restrict_update" on public.role_limits;
create policy role_limits_tenant_restrict_update on public.role_limits as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "role_section_permissions_tenant_restrict_delete" on public.role_section_permissions;
create policy role_section_permissions_tenant_restrict_delete on public.role_section_permissions as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "role_section_permissions_tenant_restrict_insert" on public.role_section_permissions;
create policy role_section_permissions_tenant_restrict_insert on public.role_section_permissions as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "role_section_permissions_tenant_restrict_select" on public.role_section_permissions;
create policy role_section_permissions_tenant_restrict_select on public.role_section_permissions as restrictive for select to anon, authenticated using (((tenant_id = get_current_tenant()) OR (role_id IN ( SELECT cr.id
   FROM custom_roles cr
  WHERE (cr.tenant_id = get_current_tenant())))));

drop policy if exists "role_section_permissions_tenant_restrict_update" on public.role_section_permissions;
create policy role_section_permissions_tenant_restrict_update on public.role_section_permissions as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "sales_order_items_tenant_restrict_delete" on public.sales_order_items;
create policy sales_order_items_tenant_restrict_delete on public.sales_order_items as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "sales_order_items_tenant_restrict_insert" on public.sales_order_items;
create policy sales_order_items_tenant_restrict_insert on public.sales_order_items as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "sales_order_items_tenant_restrict_select" on public.sales_order_items;
create policy sales_order_items_tenant_restrict_select on public.sales_order_items as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "sales_order_items_tenant_restrict_update" on public.sales_order_items;
create policy sales_order_items_tenant_restrict_update on public.sales_order_items as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "sales_orders_tenant_restrict_delete" on public.sales_orders;
create policy sales_orders_tenant_restrict_delete on public.sales_orders as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "sales_orders_tenant_restrict_insert" on public.sales_orders;
create policy sales_orders_tenant_restrict_insert on public.sales_orders as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "sales_orders_tenant_restrict_select" on public.sales_orders;
create policy sales_orders_tenant_restrict_select on public.sales_orders as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "sales_orders_tenant_restrict_update" on public.sales_orders;
create policy sales_orders_tenant_restrict_update on public.sales_orders as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "section_customizations_tenant_restrict_delete" on public.section_customizations;
create policy section_customizations_tenant_restrict_delete on public.section_customizations as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "section_customizations_tenant_restrict_insert" on public.section_customizations;
create policy section_customizations_tenant_restrict_insert on public.section_customizations as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "section_customizations_tenant_restrict_select" on public.section_customizations;
create policy section_customizations_tenant_restrict_select on public.section_customizations as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "section_customizations_tenant_restrict_update" on public.section_customizations;
create policy section_customizations_tenant_restrict_update on public.section_customizations as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "slow_queries_log_tenant_restrict_delete" on public.slow_queries_log;
create policy slow_queries_log_tenant_restrict_delete on public.slow_queries_log as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "slow_queries_log_tenant_restrict_insert" on public.slow_queries_log;
create policy slow_queries_log_tenant_restrict_insert on public.slow_queries_log as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "slow_queries_log_tenant_restrict_select" on public.slow_queries_log;
create policy slow_queries_log_tenant_restrict_select on public.slow_queries_log as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "slow_queries_log_tenant_restrict_update" on public.slow_queries_log;
create policy slow_queries_log_tenant_restrict_update on public.slow_queries_log as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "sod_rules_tenant_restrict_delete" on public.sod_rules;
create policy sod_rules_tenant_restrict_delete on public.sod_rules as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "sod_rules_tenant_restrict_insert" on public.sod_rules;
create policy sod_rules_tenant_restrict_insert on public.sod_rules as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "sod_rules_tenant_restrict_select" on public.sod_rules;
create policy sod_rules_tenant_restrict_select on public.sod_rules as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "sod_rules_tenant_restrict_update" on public.sod_rules;
create policy sod_rules_tenant_restrict_update on public.sod_rules as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "stock_movements_tenant_restrict_delete" on public.stock_movements;
create policy stock_movements_tenant_restrict_delete on public.stock_movements as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "stock_movements_tenant_restrict_insert" on public.stock_movements;
create policy stock_movements_tenant_restrict_insert on public.stock_movements as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "stock_movements_tenant_restrict_select" on public.stock_movements;
create policy stock_movements_tenant_restrict_select on public.stock_movements as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "stock_movements_tenant_restrict_update" on public.stock_movements;
create policy stock_movements_tenant_restrict_update on public.stock_movements as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "supplier_notes_tenant_restrict_delete" on public.supplier_notes;
create policy supplier_notes_tenant_restrict_delete on public.supplier_notes as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "supplier_notes_tenant_restrict_insert" on public.supplier_notes;
create policy supplier_notes_tenant_restrict_insert on public.supplier_notes as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "supplier_notes_tenant_restrict_select" on public.supplier_notes;
create policy supplier_notes_tenant_restrict_select on public.supplier_notes as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "supplier_notes_tenant_restrict_update" on public.supplier_notes;
create policy supplier_notes_tenant_restrict_update on public.supplier_notes as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "supplier_payments_tenant_restrict_delete" on public.supplier_payments;
create policy supplier_payments_tenant_restrict_delete on public.supplier_payments as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "supplier_payments_tenant_restrict_insert" on public.supplier_payments;
create policy supplier_payments_tenant_restrict_insert on public.supplier_payments as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "supplier_payments_tenant_restrict_select" on public.supplier_payments;
create policy supplier_payments_tenant_restrict_select on public.supplier_payments as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "supplier_payments_tenant_restrict_update" on public.supplier_payments;
create policy supplier_payments_tenant_restrict_update on public.supplier_payments as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "suppliers_tenant_restrict_delete" on public.suppliers;
create policy suppliers_tenant_restrict_delete on public.suppliers as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "suppliers_tenant_restrict_insert" on public.suppliers;
create policy suppliers_tenant_restrict_insert on public.suppliers as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "suppliers_tenant_restrict_select" on public.suppliers;
create policy suppliers_tenant_restrict_select on public.suppliers as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "suppliers_tenant_restrict_update" on public.suppliers;
create policy suppliers_tenant_restrict_update on public.suppliers as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "system_settings_tenant_restrict_delete" on public.system_settings;
create policy system_settings_tenant_restrict_delete on public.system_settings as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "system_settings_tenant_restrict_insert" on public.system_settings;
create policy system_settings_tenant_restrict_insert on public.system_settings as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "system_settings_tenant_restrict_select" on public.system_settings;
create policy system_settings_tenant_restrict_select on public.system_settings as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "system_settings_tenant_restrict_update" on public.system_settings;
create policy system_settings_tenant_restrict_update on public.system_settings as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "tasks_tenant_restrict_delete" on public.tasks;
create policy tasks_tenant_restrict_delete on public.tasks as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "tasks_tenant_restrict_insert" on public.tasks;
create policy tasks_tenant_restrict_insert on public.tasks as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "tasks_tenant_restrict_select" on public.tasks;
create policy tasks_tenant_restrict_select on public.tasks as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "tasks_tenant_restrict_update" on public.tasks;
create policy tasks_tenant_restrict_update on public.tasks as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_cost_centers_tenant_restrict_delete" on public.tenant_cost_centers;
create policy tenant_cost_centers_tenant_restrict_delete on public.tenant_cost_centers as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_cost_centers_tenant_restrict_insert" on public.tenant_cost_centers;
create policy tenant_cost_centers_tenant_restrict_insert on public.tenant_cost_centers as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_cost_centers_tenant_restrict_select" on public.tenant_cost_centers;
create policy tenant_cost_centers_tenant_restrict_select on public.tenant_cost_centers as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_cost_centers_tenant_restrict_update" on public.tenant_cost_centers;
create policy tenant_cost_centers_tenant_restrict_update on public.tenant_cost_centers as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_departments_tenant_restrict_delete" on public.tenant_departments;
create policy tenant_departments_tenant_restrict_delete on public.tenant_departments as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_departments_tenant_restrict_insert" on public.tenant_departments;
create policy tenant_departments_tenant_restrict_insert on public.tenant_departments as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_departments_tenant_restrict_select" on public.tenant_departments;
create policy tenant_departments_tenant_restrict_select on public.tenant_departments as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_departments_tenant_restrict_update" on public.tenant_departments;
create policy tenant_departments_tenant_restrict_update on public.tenant_departments as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_pdf_assets_tenant_restrict_delete" on public.tenant_pdf_assets;
create policy tenant_pdf_assets_tenant_restrict_delete on public.tenant_pdf_assets as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_pdf_assets_tenant_restrict_insert" on public.tenant_pdf_assets;
create policy tenant_pdf_assets_tenant_restrict_insert on public.tenant_pdf_assets as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_pdf_assets_tenant_restrict_select" on public.tenant_pdf_assets;
create policy tenant_pdf_assets_tenant_restrict_select on public.tenant_pdf_assets as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_pdf_assets_tenant_restrict_update" on public.tenant_pdf_assets;
create policy tenant_pdf_assets_tenant_restrict_update on public.tenant_pdf_assets as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_pdf_profile_audit_tenant_restrict_delete" on public.tenant_pdf_profile_audit;
create policy tenant_pdf_profile_audit_tenant_restrict_delete on public.tenant_pdf_profile_audit as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_pdf_profile_audit_tenant_restrict_insert" on public.tenant_pdf_profile_audit;
create policy tenant_pdf_profile_audit_tenant_restrict_insert on public.tenant_pdf_profile_audit as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_pdf_profile_audit_tenant_restrict_select" on public.tenant_pdf_profile_audit;
create policy tenant_pdf_profile_audit_tenant_restrict_select on public.tenant_pdf_profile_audit as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_pdf_profile_audit_tenant_restrict_update" on public.tenant_pdf_profile_audit;
create policy tenant_pdf_profile_audit_tenant_restrict_update on public.tenant_pdf_profile_audit as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_pdf_profiles_tenant_restrict_delete" on public.tenant_pdf_profiles;
create policy tenant_pdf_profiles_tenant_restrict_delete on public.tenant_pdf_profiles as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_pdf_profiles_tenant_restrict_insert" on public.tenant_pdf_profiles;
create policy tenant_pdf_profiles_tenant_restrict_insert on public.tenant_pdf_profiles as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_pdf_profiles_tenant_restrict_select" on public.tenant_pdf_profiles;
create policy tenant_pdf_profiles_tenant_restrict_select on public.tenant_pdf_profiles as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_pdf_profiles_tenant_restrict_update" on public.tenant_pdf_profiles;
create policy tenant_pdf_profiles_tenant_restrict_update on public.tenant_pdf_profiles as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_projects_tenant_restrict_delete" on public.tenant_projects;
create policy tenant_projects_tenant_restrict_delete on public.tenant_projects as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_projects_tenant_restrict_insert" on public.tenant_projects;
create policy tenant_projects_tenant_restrict_insert on public.tenant_projects as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_projects_tenant_restrict_select" on public.tenant_projects;
create policy tenant_projects_tenant_restrict_select on public.tenant_projects as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "tenant_projects_tenant_restrict_update" on public.tenant_projects;
create policy tenant_projects_tenant_restrict_update on public.tenant_projects as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "user_roles_tenant_restrict_delete" on public.user_roles;
create policy user_roles_tenant_restrict_delete on public.user_roles as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "user_roles_tenant_restrict_insert" on public.user_roles;
create policy user_roles_tenant_restrict_insert on public.user_roles as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "user_roles_tenant_restrict_select" on public.user_roles;
create policy user_roles_tenant_restrict_select on public.user_roles as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "user_roles_tenant_restrict_update" on public.user_roles;
create policy user_roles_tenant_restrict_update on public.user_roles as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "user_saved_views_tenant_restrict_delete" on public.user_saved_views;
create policy user_saved_views_tenant_restrict_delete on public.user_saved_views as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "user_saved_views_tenant_restrict_insert" on public.user_saved_views;
create policy user_saved_views_tenant_restrict_insert on public.user_saved_views as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "user_saved_views_tenant_restrict_select" on public.user_saved_views;
create policy user_saved_views_tenant_restrict_select on public.user_saved_views as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "user_saved_views_tenant_restrict_update" on public.user_saved_views;
create policy user_saved_views_tenant_restrict_update on public.user_saved_views as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

drop policy if exists "warehouses_tenant_restrict_delete" on public.warehouses;
create policy warehouses_tenant_restrict_delete on public.warehouses as restrictive for delete to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "warehouses_tenant_restrict_insert" on public.warehouses;
create policy warehouses_tenant_restrict_insert on public.warehouses as restrictive for insert to anon, authenticated with check ((tenant_id = get_current_tenant()));

drop policy if exists "warehouses_tenant_restrict_select" on public.warehouses;
create policy warehouses_tenant_restrict_select on public.warehouses as restrictive for select to anon, authenticated using ((tenant_id = get_current_tenant()));

drop policy if exists "warehouses_tenant_restrict_update" on public.warehouses;
create policy warehouses_tenant_restrict_update on public.warehouses as restrictive for update to anon, authenticated using ((tenant_id = get_current_tenant())) with check ((tenant_id = get_current_tenant()));

-- Policies the migrations build but the live database does not have (replaced or dropped there):
drop policy if exists "tenant_audit_insert" on public.audit_trail;
drop policy if exists "Tenant users can create purchase order items" on public.purchase_order_items;
drop policy if exists "Tenant users can delete purchase order items" on public.purchase_order_items;
drop policy if exists "Tenant users can update purchase order items" on public.purchase_order_items;
drop policy if exists "Tenant users can create purchase orders" on public.purchase_orders;
drop policy if exists "Tenant users can delete purchase orders" on public.purchase_orders;
drop policy if exists "Tenant users can update purchase orders" on public.purchase_orders;
drop policy if exists "Tenant users can view purchase orders" on public.purchase_orders;
drop policy if exists "Tenant users can delete quotation items" on public.quotation_items;
drop policy if exists "Tenant users can update quotation items" on public.quotation_items;
drop policy if exists "Tenant users can create sales order items" on public.sales_order_items;
drop policy if exists "Tenant users can delete sales order items" on public.sales_order_items;
drop policy if exists "Tenant users can update sales order items" on public.sales_order_items;
drop policy if exists "Tenant users can view sales order items" on public.sales_order_items;
drop policy if exists "Tenant users can create sales orders" on public.sales_orders;
drop policy if exists "Tenant users can delete sales orders" on public.sales_orders;
drop policy if exists "Tenant users can update sales orders" on public.sales_orders;
drop policy if exists "Tenant users can view sales orders" on public.sales_orders;
