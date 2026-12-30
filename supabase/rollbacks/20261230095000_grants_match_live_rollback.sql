-- rollback: يعيد المنح اللي سحبها 20261230095000.

-- حارس الأساس: الرجوع بيتوقف لو الميجريشن مش مطبّق على القاعدة دي.
-- السبب: على قاعدة الشغّالة الكائنات دي كانت موجودة قبل الميجريشن، فتنفيذ الرجوع
-- عليها بيسقط كائنات مالمسهاش الميجريشن. الحارس بيمنع التنفيذ على قاعدة مش مطبّق عليها.
do $$
begin
  if not exists (
    select 1 from public.migration_log
    where filename like '20261230095000_grants_match_live%'
  ) then
    raise exception 'rollback 20261230095000: الميجريشن مش مطبق على القاعدة دي — الرجوع متوقف';
  end if;
end $$;
grant maintain on table public.audit_trail to authenticated;
grant update on sequence public.cash_txn_seq to authenticated;
grant update on sequence public.cash_txn_seq to service_role;
grant update on sequence public.credit_note_seq to authenticated;
grant update on sequence public.credit_note_seq to service_role;
grant delete, insert, select, update on table public.customers_safe to anon;
grant delete, insert, update on table public.customers_safe to authenticated;
grant delete, insert, select, update on table public.customers_safe to service_role;
grant update on sequence public.delivery_note_seq to authenticated;
grant update on sequence public.delivery_note_seq to service_role;
grant delete, insert, select, update on table public.employees_safe to anon;
grant delete, insert, select, update on table public.employees_safe to authenticated;
grant delete, insert, select, update on table public.employees_safe to service_role;
grant delete, insert, select, update on table public.event_dispatcher_backlog to anon;
grant delete, insert, update on table public.event_dispatcher_backlog to authenticated;
grant delete, insert, select, update on table public.event_dispatcher_backlog to service_role;
grant delete, insert, select, update on table public.event_dispatcher_metrics to anon;
grant delete, insert, update on table public.event_dispatcher_metrics to authenticated;
grant delete, insert, select, update on table public.event_dispatcher_metrics to service_role;
grant update on sequence public.expense_seq to authenticated;
grant update on sequence public.expense_seq to service_role;
grant update on sequence public.goods_receipt_seq to authenticated;
grant update on sequence public.goods_receipt_seq to service_role;
grant delete, insert, select, update on table public.invoice_item_returns_summary to anon;
grant delete, insert, update on table public.invoice_item_returns_summary to authenticated;
grant delete, insert, select, update on table public.invoice_item_returns_summary to service_role;
grant update on sequence public.journal_seq to authenticated;
grant update on sequence public.journal_seq to service_role;
grant select, update, usage on sequence public.migration_log_id_seq to authenticated;
grant update on sequence public.migration_log_id_seq to service_role;
grant delete, insert, select, update on table public.mv_dashboard_counts to service_role;
grant update on sequence public.payment_seq to authenticated;
grant update on sequence public.payment_seq to service_role;
grant delete, insert, maintain, references, select, trigger, update on table public.permission_catalog to authenticated;
grant delete, insert, maintain, references, select, trigger, update on table public.posting_account_map to authenticated;
grant update on sequence public.purchase_invoice_seq to authenticated;
grant update on sequence public.purchase_invoice_seq to service_role;
grant update on sequence public.repair_log_id_seq to authenticated;
grant update on sequence public.repair_log_id_seq to service_role;
grant delete, insert, maintain, references, select, trigger, update on table public.role_permission_items to authenticated;
grant delete, insert, maintain, references, select, trigger, update on table public.role_section_baseline to authenticated;
grant delete, insert, select, update on table public.security_dashboard to anon;
grant delete, insert, select, update on table public.security_dashboard to authenticated;
grant delete, insert, select, update on table public.security_dashboard to service_role;
grant delete, insert, select, update on table public.suppliers_safe to anon;
grant delete, insert, select, update on table public.suppliers_safe to authenticated;
grant delete, insert, select, update on table public.suppliers_safe to service_role;
grant delete, insert, select, update on table public.suspicious_activities to anon;
grant delete, insert, select, update on table public.suspicious_activities to authenticated;
grant delete, insert, select, update on table public.suspicious_activities to service_role;
grant delete, insert, select, update on table public.user_2fa_status to anon;
grant delete, insert, update on table public.user_2fa_status to authenticated;
grant delete, insert, select, update on table public.user_2fa_status to service_role;
grant delete, insert, maintain, references, trigger, update on table public.user_limit_overrides to authenticated;
grant delete, insert, maintain, references, select, trigger, update on table public.v_invoice_totals_exceptions to authenticated;
do $$ begin
  execute $g$grant execute on function private.state_log_write(p_tbl text, p_op text, p_row uuid, p_tenant uuid, p_changed text[], p_old jsonb, p_new jsonb, p_uid uuid, p_user text, p_jwt text, p_writer text, p_locked boolean, p_verdict text) to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._assert_cash_register(p_tenant uuid, p_register uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._has_posted_journal(_source_type text, _source_id uuid, _tenant_id uuid) to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._has_posted_journal(_source_type text, _source_id uuid, _tenant_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._money_impl_get_ar_aging_mv() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._money_impl_get_ar_aging_mv() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._money_impl_get_customer_aging(_customer_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._money_impl_get_customer_balance_at(_customer_id uuid, _at timestamp with time zone) to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._money_impl_get_customer_chart_data(_customer_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._money_impl_get_customer_financial_summary(_customer_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._money_impl_get_customer_health_score(_customer_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._money_impl_get_customer_stats() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._money_impl_get_customer_stats() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._money_impl_get_dashboard_overview() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._money_impl_get_supplier_aging(_supplier_id uuid) to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._money_impl_get_supplier_aging(_supplier_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._money_impl_get_supplier_chart_data(_supplier_id uuid) to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._money_impl_get_supplier_chart_data(_supplier_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._money_impl_get_supplier_financial_summary(_supplier_id uuid) to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._money_impl_get_supplier_financial_summary(_supplier_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._money_impl_get_supplier_health_score(_supplier_id uuid) to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._money_impl_get_supplier_health_score(_supplier_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._money_impl_get_supplier_statement(_supplier_id uuid, _date_from date, _date_to date) to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._money_impl_get_supplier_statement(_supplier_id uuid, _date_from date, _date_to date) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public._payment_row_and_journal(p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.activity_logs_append_only() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.activity_logs_append_only() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.activity_logs_identifying_keys() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.activity_logs_identifying_keys() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.activity_logs_redact() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.activity_logs_redact() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.activity_logs_redact_row(p_row jsonb) to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.activity_logs_redact_row(p_row jsonb) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.activity_logs_retention_allowed() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.activity_logs_retention_allowed() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.activity_logs_secret_keys() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.activity_logs_secret_keys() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.activity_logs_sensitive_keys() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.activity_logs_sensitive_keys() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.admin_requeue_event(_event_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.admin_set_user_active(_user_id uuid, _active boolean) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.apply_dn_stock_on_post() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.apply_dn_stock_on_post() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.apply_gr_stock_on_post() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.apply_gr_stock_on_post() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.approve_expense_posted(p_expense_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.audit_masked_keys() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.audit_masked_keys() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.audit_platform_admins_changes() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.audit_redact_row(p_row jsonb) to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.audit_redact_row(p_row jsonb) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.audit_sensitive_keys() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.audit_sensitive_keys() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.audit_trail_append_only() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.audit_trail_append_only() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.audit_trail_redact() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.audit_trail_redact() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.auto_assign_default_tenant() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.auto_assign_default_tenant() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.backfill_activity_logs_redaction() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.backfill_activity_logs_redaction() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.batch_validate_delete(p_ids uuid[]) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.block_client_expense_status_change() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.block_client_expense_status_change() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.cancel_credit_note(p_credit_note_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.cancel_delivery_note(p_id uuid, _reason text) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.cancel_goods_receipt(p_id uuid, _reason text) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.cash_transaction_set_balance_after() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.cash_transaction_sync_register() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.check_rate_limit(_user_id uuid, _endpoint text) to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.check_section_permission(_user_id uuid, _section text, _action text) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.check_sod_violation(_user_id uuid, _section text, _action text, _entity_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.compute_permission_matrix(_user_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.compute_three_way_matching() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.compute_three_way_matching() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.confirm_credit_note(p_credit_note_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.convert_invoice_to_delivery(p_invoice_id uuid, p_warehouse_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.convert_order_to_invoice(p_order_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.convert_quote_to_order(p_quote_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.count_users_with_sensitive_access() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.create_payment_posted(p_payload jsonb) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.effective_section_permission_full(_user_id uuid, _section text, _action text) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.emit_customer_credit_exceeded() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.emit_customer_credit_exceeded() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.emit_expense_approved() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.emit_expense_approved() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.emit_invoice_approved() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.emit_invoice_approved() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.emit_payment_received() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.emit_payment_received() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.emit_stock_depleted() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.emit_stock_depleted() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.enforce_fiscal_period_open() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.enforce_fiscal_period_open() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.enforce_invoice_item_permissions() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.enforce_invoice_permissions() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.enforce_quote_totals_consistency() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.enforce_quote_totals_consistency() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.ensure_credit_note_posting_accounts() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.ensure_credit_note_posting_accounts() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.ensure_logistics_posting_accounts() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.explicit_section_deny(_user_id uuid, _section text, _action text) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.find_duplicate_customers(p_tenant_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.fn_log_pdf_profile_change() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.fn_log_pdf_profile_change() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.fn_sync_pdf_asset_ref_count() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.fn_sync_pdf_asset_ref_count() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.force_client_expense_pending() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.force_client_expense_pending() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.gen_quote_number() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.gen_quote_number() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.generate_cash_transaction_number() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.generate_cash_transaction_number() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.generate_credit_note_number() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.generate_credit_note_number() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.generate_delivery_note_number() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.generate_delivery_note_number() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.generate_expense_number() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.generate_expense_number() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.generate_goods_receipt_number() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.generate_goods_receipt_number() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.generate_journal_number() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.generate_journal_number() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.generate_payment_number() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.generate_payment_number() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.generate_purchase_invoice_number() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.generate_purchase_invoice_number() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.get_all_tenants_admin() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.get_approval_chain(_entity_type text, _amount numeric) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.get_current_tenant() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.get_inventory_valuation_mv() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.get_invoice_item_returnable(_invoice_item_id uuid, _include_drafts boolean) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.get_permission_matrix(_user_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.get_platform_role(_user_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.get_platform_stats() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.get_sales_summary_mv() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.get_sidebar_counts() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.get_user_tenants(_user_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.guard_child_lines() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.guard_credit_note_items_immutable() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.guard_credit_note_items_immutable() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.guard_invoice_self_approval() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.guard_payment_customer_matches_invoice() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.guard_profile_activation() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.guard_profile_activation() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.guard_user_roles_custom_role() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.handle_new_user() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.handle_new_user() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.has_any_role(_user_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.has_role(_user_id uuid, _role app_role) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.invalidate_permission_cache() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.invalidate_permission_cache() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.is_admin_equivalent_custom_role(_role_id uuid, _tenant_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.is_platform_admin(_user_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.is_tenant_member(_user_id uuid, _tenant_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.log_activity() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.log_activity() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.log_bulk_operation(_action text, _entity_type text, _entity_ids uuid[], _details jsonb) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.log_slow_query(_endpoint text, _duration_ms numeric, _query_name text, _metadata jsonb) to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.log_slow_query(_endpoint text, _duration_ms numeric, _query_name text, _metadata jsonb) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.merge_customers_atomic(p_primary_id uuid, p_duplicate_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.migration_log_append_only() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.migration_log_stamp() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.my_section_access() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.needs_approval(_entity_type text, _amount numeric) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.next_doc_number(_tenant_id uuid, _prefix text, _doc_year integer, _width integer) to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.pin_cash_register_balance() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.post_delivery_note(p_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.post_document_atomic(p_event text, p_source_type text, p_source_id uuid, p_context jsonb) to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.post_goods_receipt(p_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.post_purchase_invoice(p_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.prevent_approved_invoice_mutation() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.prevent_approved_invoice_mutation() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.prevent_posted_expense_mutation() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.prevent_posted_expense_mutation() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.prevent_posted_journal_entry_mutation() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.prevent_posted_journal_entry_mutation() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.prevent_posted_journal_mutation() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.prevent_posted_journal_mutation() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.prevent_posted_payment_mutation() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.prevent_posted_payment_mutation() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.protect_journal_reversals_append_only() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.protect_journal_reversals_append_only() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.protect_posted_dn() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.protect_posted_dn() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.protect_posted_gr() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.protect_posted_gr() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.protect_posted_pinv() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.protect_posted_pinv() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer, p_batch integer) to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer, p_batch integer) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.purge_old_audit_records() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.purge_orphan_activity_logs(p_retention_days integer, p_batch integer) to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.purge_orphan_activity_logs(p_retention_days integer, p_batch integer) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.recompute_register_balance(p_register_id uuid) to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.record_payment_posted(p_payment_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.require_invoice_approve_permission() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.require_invoice_journal() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.reset_approval_on_invoice_edit() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.reset_approval_on_invoice_item_change() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.reverse_invoice_on_delete() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.reverse_invoice_on_delete() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.reverse_payment_on_delete() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.reverse_payment_on_delete() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.run_activity_logs_retention(p_tenant uuid, p_retention_days integer, p_batch integer) to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.run_activity_logs_retention(p_tenant uuid, p_retention_days integer, p_batch integer) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.save_role_section_permissions(_role_id uuid, _changes jsonb) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.save_user_limits(_user_id uuid, _limits jsonb) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.save_user_permissions(_user_id uuid, _changes jsonb) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.set_dn_item_tenant() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.set_dn_item_tenant() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.set_gr_item_tenant() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.set_gr_item_tenant() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.set_pinv_item_tenant() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.set_pinv_item_tenant() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.set_supplier_notes_tenant() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.set_supplier_notes_tenant() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.set_tenant_id_default() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.set_tenant_id_default() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.set_user_active(_user_id uuid, _active boolean) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.settle_invoices_atomic(p_payload jsonb) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.storage_tenant_from_path(_name text) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.switch_user_tenant(_user_id uuid, _tenant_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.sync_credit_note_amount() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.sync_credit_note_amount() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.sync_expense_cash_movement() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.sync_fiscal_period_status() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.sync_invoice_paid_amount_from_credit_notes() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.sync_invoice_paid_amount_from_payments() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.sync_invoice_paid_amount_from_total() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.sync_invoice_status() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.sync_payment_cash_movement() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.sync_payment_cash_movement() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.toggle_tenant_status(_tenant_id uuid, _is_active boolean) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.touch_user_limit_overrides() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.track_changes() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.track_changes() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.trg_journal_entries_balance() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.trg_journal_posted_balance() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.ulim_effective(_override numeric, _role numeric) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.ulim_guard_customer_credit_ceiling() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.ulim_guard_invoice_ceiling() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.ulim_is_service_call() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.ulim_state(_override numeric, _role numeric) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.update_customer_activity_on_payment() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.update_customer_activity_on_payment() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.update_customer_cached_stats() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.update_customer_cached_stats() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.update_customer_last_communication() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.update_customer_last_communication() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.update_journal_totals() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.update_journal_totals() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.update_tenant_subscription(_tenant_id uuid, _tier text) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.update_updated_at_column() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.update_updated_at_column() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.user_permission_matrix(_user_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.validate_credit_note_before_confirm(p_credit_note_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.validate_credit_note_item() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.validate_credit_note_item() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.validate_journal_balance() to authenticated$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.validate_journal_balance() to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
do $$ begin
  execute $g$grant execute on function public.validate_ledger_integrity(_tenant_id uuid) to service_role$g$;
exception when undefined_function or undefined_object then null;
end $$;
