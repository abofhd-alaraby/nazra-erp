-- rollback: 20261231000400_function_execute_grants_match_published
-- يرجّع ACL البناء اللي كان قبل الميجريشن (منقول من الكتالوج وقت التوليد).
-- الحارس: بيتوقف لو أي توقيع مش موجود.

begin;
do $guard$
begin
  if to_regprocedure('private.can_view_money(text)') is null then
    raise exception 'rollback 20261231000400: الدوال مش موجودة — الرجوع متوقف';
  end if;
end $guard$;

-- ===== private.can_view_money(text) · قبل=postgres=X/postgres =====
revoke all on function private.can_view_money(text) from public, anon, authenticated, service_role;

-- ===== private.doc_state(text,uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function private.doc_state(text, uuid) from public, anon, authenticated, service_role;
grant execute on function private.doc_state(text, uuid) to authenticated;
grant execute on function private.doc_state(text, uuid) to service_role;

-- ===== private.money_field_real(text) · قبل=postgres=X/postgres =====
revoke all on function private.money_field_real(text) from public, anon, authenticated, service_role;

-- ===== private.state_log_trg() · قبل=postgres=X/postgres =====
revoke all on function private.state_log_trg() from public, anon, authenticated, service_role;

-- ===== _has_posted_journal(text,uuid,uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public._has_posted_journal(text, uuid, uuid) from public, anon, authenticated, service_role;
grant execute on function public._has_posted_journal(text, uuid, uuid) to authenticated;
grant execute on function public._has_posted_journal(text, uuid, uuid) to service_role;

-- ===== approve_invoice_posted(uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.approve_invoice_posted(uuid) from public, anon, authenticated, service_role;
grant execute on function public.approve_invoice_posted(uuid) to authenticated;
grant execute on function public.approve_invoice_posted(uuid) to service_role;

-- ===== auto_assign_default_tenant() · قبل=postgres=X/postgres , service_role=X/postgres , authenticated=X/postgres =====
revoke all on function public.auto_assign_default_tenant() from public, anon, authenticated, service_role;
grant execute on function public.auto_assign_default_tenant() to service_role;
grant execute on function public.auto_assign_default_tenant() to authenticated;

-- ===== backup_health(integer) · قبل=postgres=X/postgres , service_role=X/postgres , authenticated=X/postgres =====
revoke all on function public.backup_health(integer) from public, anon, authenticated, service_role;
grant execute on function public.backup_health(integer) to service_role;
grant execute on function public.backup_health(integer) to authenticated;

-- ===== cancel_credit_note(uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.cancel_credit_note(uuid) from public, anon, authenticated, service_role;
grant execute on function public.cancel_credit_note(uuid) to authenticated;
grant execute on function public.cancel_credit_note(uuid) to service_role;

-- ===== confirm_credit_note(uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.confirm_credit_note(uuid) from public, anon, authenticated, service_role;
grant execute on function public.confirm_credit_note(uuid) to authenticated;
grant execute on function public.confirm_credit_note(uuid) to service_role;

-- ===== create_journal_for_delivery_note(uuid) · قبل=postgres=X/postgres , service_role=X/postgres =====
revoke all on function public.create_journal_for_delivery_note(uuid) from public, anon, authenticated, service_role;
grant execute on function public.create_journal_for_delivery_note(uuid) to service_role;

-- ===== create_journal_for_goods_receipt(uuid) · قبل=postgres=X/postgres , service_role=X/postgres =====
revoke all on function public.create_journal_for_goods_receipt(uuid) from public, anon, authenticated, service_role;
grant execute on function public.create_journal_for_goods_receipt(uuid) to service_role;

-- ===== ensure_credit_note_posting_accounts() · قبل=postgres=X/postgres , service_role=X/postgres , authenticated=X/postgres =====
revoke all on function public.ensure_credit_note_posting_accounts() from public, anon, authenticated, service_role;
grant execute on function public.ensure_credit_note_posting_accounts() to service_role;
grant execute on function public.ensure_credit_note_posting_accounts() to authenticated;

-- ===== ensure_logistics_posting_accounts() · قبل=postgres=X/postgres , service_role=X/postgres , authenticated=X/postgres =====
revoke all on function public.ensure_logistics_posting_accounts() from public, anon, authenticated, service_role;
grant execute on function public.ensure_logistics_posting_accounts() to service_role;
grant execute on function public.ensure_logistics_posting_accounts() to authenticated;

-- ===== get_ar_aging_mv() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.get_ar_aging_mv() from public, anon, authenticated, service_role;
grant execute on function public.get_ar_aging_mv() to authenticated;
grant execute on function public.get_ar_aging_mv() to service_role;

-- ===== get_current_tenant() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.get_current_tenant() from public, anon, authenticated, service_role;
grant execute on function public.get_current_tenant() to authenticated;
grant execute on function public.get_current_tenant() to service_role;

-- ===== get_customer_balance_at(uuid,timestamp with time zone) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.get_customer_balance_at(uuid, timestamp with time zone) from public, anon, authenticated, service_role;
grant execute on function public.get_customer_balance_at(uuid, timestamp with time zone) to authenticated;
grant execute on function public.get_customer_balance_at(uuid, timestamp with time zone) to service_role;

-- ===== get_customer_stats() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.get_customer_stats() from public, anon, authenticated, service_role;
grant execute on function public.get_customer_stats() to authenticated;
grant execute on function public.get_customer_stats() to service_role;

-- ===== get_dashboard_overview() · قبل=postgres=X/postgres , authenticated=X/postgres =====
revoke all on function public.get_dashboard_overview() from public, anon, authenticated, service_role;
grant execute on function public.get_dashboard_overview() to authenticated;

-- ===== get_supplier_aging(uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.get_supplier_aging(uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_supplier_aging(uuid) to authenticated;
grant execute on function public.get_supplier_aging(uuid) to service_role;

-- ===== get_supplier_chart_data(uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.get_supplier_chart_data(uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_supplier_chart_data(uuid) to authenticated;
grant execute on function public.get_supplier_chart_data(uuid) to service_role;

-- ===== get_supplier_financial_summary(uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.get_supplier_financial_summary(uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_supplier_financial_summary(uuid) to authenticated;
grant execute on function public.get_supplier_financial_summary(uuid) to service_role;

-- ===== get_supplier_health_score(uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.get_supplier_health_score(uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_supplier_health_score(uuid) to authenticated;
grant execute on function public.get_supplier_health_score(uuid) to service_role;

-- ===== get_supplier_statement(uuid,date,date) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.get_supplier_statement(uuid, date, date) from public, anon, authenticated, service_role;
grant execute on function public.get_supplier_statement(uuid, date, date) to authenticated;
grant execute on function public.get_supplier_statement(uuid, date, date) to service_role;

-- ===== get_user_limits(uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.get_user_limits(uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_user_limits(uuid) to authenticated;
grant execute on function public.get_user_limits(uuid) to service_role;

-- ===== handle_new_user() · قبل=postgres=X/postgres , service_role=X/postgres , authenticated=X/postgres =====
revoke all on function public.handle_new_user() from public, anon, authenticated, service_role;
grant execute on function public.handle_new_user() to service_role;
grant execute on function public.handle_new_user() to authenticated;

-- ===== has_role(uuid,app_role) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.has_role(uuid, app_role) from public, anon, authenticated, service_role;
grant execute on function public.has_role(uuid, app_role) to authenticated;
grant execute on function public.has_role(uuid, app_role) to service_role;

-- ===== has_role(uuid,app_role,uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.has_role(uuid, app_role, uuid) from public, anon, authenticated, service_role;
grant execute on function public.has_role(uuid, app_role, uuid) to authenticated;
grant execute on function public.has_role(uuid, app_role, uuid) to service_role;

-- ===== is_tenant_member(uuid,uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.is_tenant_member(uuid, uuid) from public, anon, authenticated, service_role;
grant execute on function public.is_tenant_member(uuid, uuid) to authenticated;
grant execute on function public.is_tenant_member(uuid, uuid) to service_role;

-- ===== nz_app_record_denial(text,text,text,text,uuid,text,uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.nz_app_record_denial(text, text, text, text, uuid, text, uuid) from public, anon, authenticated, service_role;
grant execute on function public.nz_app_record_denial(text, text, text, text, uuid, text, uuid) to authenticated;
grant execute on function public.nz_app_record_denial(text, text, text, text, uuid, text, uuid) to service_role;

-- ===== nz_dispatch_events(integer) · قبل=postgres=X/postgres , service_role=X/postgres =====
revoke all on function public.nz_dispatch_events(integer) from public, anon, authenticated, service_role;
grant execute on function public.nz_dispatch_events(integer) to service_role;

-- ===== prevent_posted_journal_mutation() · قبل=postgres=X/postgres , service_role=X/postgres , authenticated=X/postgres =====
revoke all on function public.prevent_posted_journal_mutation() from public, anon, authenticated, service_role;
grant execute on function public.prevent_posted_journal_mutation() to service_role;
grant execute on function public.prevent_posted_journal_mutation() to authenticated;

-- ===== prevent_posted_payment_mutation() · قبل=postgres=X/postgres , service_role=X/postgres , authenticated=X/postgres =====
revoke all on function public.prevent_posted_payment_mutation() from public, anon, authenticated, service_role;
grant execute on function public.prevent_posted_payment_mutation() to service_role;
grant execute on function public.prevent_posted_payment_mutation() to authenticated;

-- ===== refresh_mv_dashboard_counts() · قبل=postgres=X/postgres , service_role=X/postgres =====
revoke all on function public.refresh_mv_dashboard_counts() from public, anon, authenticated, service_role;
grant execute on function public.refresh_mv_dashboard_counts() to service_role;

-- ===== resolve_posting_account(uuid,text) · قبل=postgres=X/postgres , service_role=X/postgres =====
revoke all on function public.resolve_posting_account(uuid, text) from public, anon, authenticated, service_role;
grant execute on function public.resolve_posting_account(uuid, text) to service_role;

-- ===== reverse_journal_for_credit_note(uuid) · قبل=postgres=X/postgres , service_role=X/postgres =====
revoke all on function public.reverse_journal_for_credit_note(uuid) from public, anon, authenticated, service_role;
grant execute on function public.reverse_journal_for_credit_note(uuid) to service_role;

-- ===== reverse_stock_for_credit_note(uuid) · قبل=postgres=X/postgres , service_role=X/postgres =====
revoke all on function public.reverse_stock_for_credit_note(uuid) from public, anon, authenticated, service_role;
grant execute on function public.reverse_stock_for_credit_note(uuid) to service_role;

-- ===== save_invoice_with_items(uuid,jsonb,jsonb) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.save_invoice_with_items(uuid, jsonb, jsonb) from public, anon, authenticated, service_role;
grant execute on function public.save_invoice_with_items(uuid, jsonb, jsonb) to authenticated;
grant execute on function public.save_invoice_with_items(uuid, jsonb, jsonb) to service_role;

-- ===== save_role_section_permissions(uuid,jsonb) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.save_role_section_permissions(uuid, jsonb) from public, anon, authenticated, service_role;
grant execute on function public.save_role_section_permissions(uuid, jsonb) to authenticated;
grant execute on function public.save_role_section_permissions(uuid, jsonb) to service_role;

-- ===== save_user_limits(uuid,jsonb) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.save_user_limits(uuid, jsonb) from public, anon, authenticated, service_role;
grant execute on function public.save_user_limits(uuid, jsonb) to authenticated;
grant execute on function public.save_user_limits(uuid, jsonb) to service_role;

-- ===== _assert_cash_register(uuid,uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public._assert_cash_register(uuid, uuid) from public, anon, authenticated, service_role;
grant execute on function public._assert_cash_register(uuid, uuid) to authenticated;
grant execute on function public._assert_cash_register(uuid, uuid) to service_role;

-- ===== _money_impl_get_ar_aging_mv() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public._money_impl_get_ar_aging_mv() from public, anon, authenticated, service_role;
grant execute on function public._money_impl_get_ar_aging_mv() to authenticated;
grant execute on function public._money_impl_get_ar_aging_mv() to service_role;

-- ===== _money_impl_get_customer_balance_at(uuid,timestamp with time zone) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public._money_impl_get_customer_balance_at(uuid, timestamp with time zone) from public, anon, authenticated, service_role;
grant execute on function public._money_impl_get_customer_balance_at(uuid, timestamp with time zone) to authenticated;
grant execute on function public._money_impl_get_customer_balance_at(uuid, timestamp with time zone) to service_role;

-- ===== _money_impl_get_customer_stats() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public._money_impl_get_customer_stats() from public, anon, authenticated, service_role;
grant execute on function public._money_impl_get_customer_stats() to authenticated;
grant execute on function public._money_impl_get_customer_stats() to service_role;

-- ===== _money_impl_get_supplier_aging(uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public._money_impl_get_supplier_aging(uuid) from public, anon, authenticated, service_role;
grant execute on function public._money_impl_get_supplier_aging(uuid) to authenticated;
grant execute on function public._money_impl_get_supplier_aging(uuid) to service_role;

-- ===== _money_impl_get_supplier_chart_data(uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public._money_impl_get_supplier_chart_data(uuid) from public, anon, authenticated, service_role;
grant execute on function public._money_impl_get_supplier_chart_data(uuid) to authenticated;
grant execute on function public._money_impl_get_supplier_chart_data(uuid) to service_role;

-- ===== _money_impl_get_supplier_financial_summary(uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public._money_impl_get_supplier_financial_summary(uuid) from public, anon, authenticated, service_role;
grant execute on function public._money_impl_get_supplier_financial_summary(uuid) to authenticated;
grant execute on function public._money_impl_get_supplier_financial_summary(uuid) to service_role;

-- ===== _money_impl_get_supplier_health_score(uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public._money_impl_get_supplier_health_score(uuid) from public, anon, authenticated, service_role;
grant execute on function public._money_impl_get_supplier_health_score(uuid) to authenticated;
grant execute on function public._money_impl_get_supplier_health_score(uuid) to service_role;

-- ===== _money_impl_get_supplier_statement(uuid,date,date) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public._money_impl_get_supplier_statement(uuid, date, date) from public, anon, authenticated, service_role;
grant execute on function public._money_impl_get_supplier_statement(uuid, date, date) to authenticated;
grant execute on function public._money_impl_get_supplier_statement(uuid, date, date) to service_role;

-- ===== _payment_row_and_journal(uuid,uuid,numeric,text,date,text,text,uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public._payment_row_and_journal(uuid, uuid, numeric, text, date, text, text, uuid) from public, anon, authenticated, service_role;
grant execute on function public._payment_row_and_journal(uuid, uuid, numeric, text, date, text, text, uuid) to authenticated;
grant execute on function public._payment_row_and_journal(uuid, uuid, numeric, text, date, text, text, uuid) to service_role;

-- ===== activity_logs_identifying_keys() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.activity_logs_identifying_keys() from public, anon, authenticated, service_role;
grant execute on function public.activity_logs_identifying_keys() to authenticated;
grant execute on function public.activity_logs_identifying_keys() to service_role;

-- ===== activity_logs_redact() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.activity_logs_redact() from public, anon, authenticated, service_role;
grant execute on function public.activity_logs_redact() to authenticated;
grant execute on function public.activity_logs_redact() to service_role;

-- ===== activity_logs_redact_row(jsonb) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.activity_logs_redact_row(jsonb) from public, anon, authenticated, service_role;
grant execute on function public.activity_logs_redact_row(jsonb) to authenticated;
grant execute on function public.activity_logs_redact_row(jsonb) to service_role;

-- ===== activity_logs_secret_keys() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.activity_logs_secret_keys() from public, anon, authenticated, service_role;
grant execute on function public.activity_logs_secret_keys() to authenticated;
grant execute on function public.activity_logs_secret_keys() to service_role;

-- ===== activity_logs_sensitive_keys() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.activity_logs_sensitive_keys() from public, anon, authenticated, service_role;
grant execute on function public.activity_logs_sensitive_keys() to authenticated;
grant execute on function public.activity_logs_sensitive_keys() to service_role;

-- ===== audit_masked_keys() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.audit_masked_keys() from public, anon, authenticated, service_role;
grant execute on function public.audit_masked_keys() to authenticated;
grant execute on function public.audit_masked_keys() to service_role;

-- ===== audit_platform_admins_changes() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.audit_platform_admins_changes() from public, anon, authenticated, service_role;
grant execute on function public.audit_platform_admins_changes() to authenticated;
grant execute on function public.audit_platform_admins_changes() to service_role;

-- ===== audit_redact_row(jsonb) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.audit_redact_row(jsonb) from public, anon, authenticated, service_role;
grant execute on function public.audit_redact_row(jsonb) to authenticated;
grant execute on function public.audit_redact_row(jsonb) to service_role;

-- ===== audit_sensitive_keys() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.audit_sensitive_keys() from public, anon, authenticated, service_role;
grant execute on function public.audit_sensitive_keys() to authenticated;
grant execute on function public.audit_sensitive_keys() to service_role;

-- ===== audit_trail_redact() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.audit_trail_redact() from public, anon, authenticated, service_role;
grant execute on function public.audit_trail_redact() to authenticated;
grant execute on function public.audit_trail_redact() to service_role;

-- ===== backfill_activity_logs_redaction() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.backfill_activity_logs_redaction() from public, anon, authenticated, service_role;
grant execute on function public.backfill_activity_logs_redaction() to authenticated;
grant execute on function public.backfill_activity_logs_redaction() to service_role;

-- ===== block_client_expense_status_change() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.block_client_expense_status_change() from public, anon, authenticated, service_role;
grant execute on function public.block_client_expense_status_change() to authenticated;
grant execute on function public.block_client_expense_status_change() to service_role;

-- ===== create_payment_posted(jsonb) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.create_payment_posted(jsonb) from public, anon, authenticated, service_role;
grant execute on function public.create_payment_posted(jsonb) to authenticated;
grant execute on function public.create_payment_posted(jsonb) to service_role;

-- ===== force_client_expense_pending() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.force_client_expense_pending() from public, anon, authenticated, service_role;
grant execute on function public.force_client_expense_pending() to authenticated;
grant execute on function public.force_client_expense_pending() to service_role;

-- ===== guard_payment_customer_matches_invoice() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.guard_payment_customer_matches_invoice() from public, anon, authenticated, service_role;
grant execute on function public.guard_payment_customer_matches_invoice() to authenticated;
grant execute on function public.guard_payment_customer_matches_invoice() to service_role;

-- ===== nz_actor_kind() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.nz_actor_kind() from public, anon, authenticated, service_role;
grant execute on function public.nz_actor_kind() to authenticated;
grant execute on function public.nz_actor_kind() to service_role;

-- ===== nz_assert_invoice_totals(uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.nz_assert_invoice_totals(uuid) from public, anon, authenticated, service_role;
grant execute on function public.nz_assert_invoice_totals(uuid) to authenticated;
grant execute on function public.nz_assert_invoice_totals(uuid) to service_role;

-- ===== nz_cn_inventory_trigger() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.nz_cn_inventory_trigger() from public, anon, authenticated, service_role;
grant execute on function public.nz_cn_inventory_trigger() to authenticated;
grant execute on function public.nz_cn_inventory_trigger() to service_role;

-- ===== nz_collect_cash_invoice_on_approval() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.nz_collect_cash_invoice_on_approval() from public, anon, authenticated, service_role;
grant execute on function public.nz_collect_cash_invoice_on_approval() to authenticated;
grant execute on function public.nz_collect_cash_invoice_on_approval() to service_role;

-- ===== nz_cost_blocked_documents() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.nz_cost_blocked_documents() from public, anon, authenticated, service_role;
grant execute on function public.nz_cost_blocked_documents() to authenticated;
grant execute on function public.nz_cost_blocked_documents() to service_role;

-- ===== nz_document_posting_state(text,uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.nz_document_posting_state(text, uuid) from public, anon, authenticated, service_role;
grant execute on function public.nz_document_posting_state(text, uuid) to authenticated;
grant execute on function public.nz_document_posting_state(text, uuid) to service_role;

-- ===== nz_dpl_guard_row() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.nz_dpl_guard_row() from public, anon, authenticated, service_role;
grant execute on function public.nz_dpl_guard_row() to authenticated;
grant execute on function public.nz_dpl_guard_row() to service_role;

-- ===== nz_dpl_no_truncate() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.nz_dpl_no_truncate() from public, anon, authenticated, service_role;
grant execute on function public.nz_dpl_no_truncate() to authenticated;
grant execute on function public.nz_dpl_no_truncate() to service_role;

-- ===== nz_log_posting_failure(text,uuid,text,text,text,text,uuid,timestamp with time zone) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.nz_log_posting_failure(text, uuid, text, text, text, text, uuid, timestamp with time zone) from public, anon, authenticated, service_role;
grant execute on function public.nz_log_posting_failure(text, uuid, text, text, text, text, uuid, timestamp with time zone) to authenticated;
grant execute on function public.nz_log_posting_failure(text, uuid, text, text, text, text, uuid, timestamp with time zone) to service_role;

-- ===== nz_payment_requires_approved_invoice() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.nz_payment_requires_approved_invoice() from public, anon, authenticated, service_role;
grant execute on function public.nz_payment_requires_approved_invoice() to authenticated;
grant execute on function public.nz_payment_requires_approved_invoice() to service_role;

-- ===== nz_post_credit_note_inventory(uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.nz_post_credit_note_inventory(uuid) from public, anon, authenticated, service_role;
grant execute on function public.nz_post_credit_note_inventory(uuid) to authenticated;
grant execute on function public.nz_post_credit_note_inventory(uuid) to service_role;

-- ===== nz_posting_account_snapshot(uuid,text) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.nz_posting_account_snapshot(uuid, text) from public, anon, authenticated, service_role;
grant execute on function public.nz_posting_account_snapshot(uuid, text) to authenticated;
grant execute on function public.nz_posting_account_snapshot(uuid, text) to service_role;

-- ===== nz_posting_state(uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.nz_posting_state(uuid) from public, anon, authenticated, service_role;
grant execute on function public.nz_posting_state(uuid) to authenticated;
grant execute on function public.nz_posting_state(uuid) to service_role;

-- ===== nz_recompute_journal_totals(uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.nz_recompute_journal_totals(uuid) from public, anon, authenticated, service_role;
grant execute on function public.nz_recompute_journal_totals(uuid) to authenticated;
grant execute on function public.nz_recompute_journal_totals(uuid) to service_role;

-- ===== nz_require_operation(uuid,text,uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.nz_require_operation(uuid, text, uuid) from public, anon, authenticated, service_role;
grant execute on function public.nz_require_operation(uuid, text, uuid) to authenticated;
grant execute on function public.nz_require_operation(uuid, text, uuid) to service_role;

-- ===== posting_map_health(uuid) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.posting_map_health(uuid) from public, anon, authenticated, service_role;
grant execute on function public.posting_map_health(uuid) to authenticated;
grant execute on function public.posting_map_health(uuid) to service_role;

-- ===== repair_metrics() · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.repair_metrics() from public, anon, authenticated, service_role;
grant execute on function public.repair_metrics() to authenticated;
grant execute on function public.repair_metrics() to service_role;

-- ===== settle_invoices_atomic(jsonb) · قبل=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres =====
revoke all on function public.settle_invoices_atomic(jsonb) from public, anon, authenticated, service_role;
grant execute on function public.settle_invoices_atomic(jsonb) to authenticated;
grant execute on function public.settle_invoices_atomic(jsonb) to service_role;
commit;
