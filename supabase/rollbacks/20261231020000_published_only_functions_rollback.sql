-- rollback: 20261231020000_published_only_functions
-- يسقط الدوال اللي الحزمة دي ضافتها (بالعكس من ترتيب الإنشاء).
-- الحارس مربوط بأثر التطبيق نفسه: لو أول دالة في الحزمة مش موجودة، مفيش حاجة ترجع.

do $guard$
begin
  if not exists (select 1 from pg_proc where proname = '_assert_cash_register') then
    raise exception 'rollback 20261231020000: أثر الميجريشن مش موجود (الدوال مش موجودة) — الرجوع متوقف';
  end if;
end $guard$;

-- إسقاط دوال الحزمة بالتوقيع الحقيقي من pg_proc (مش من نص المفتاح)
do $drop$
declare r record;
begin
  for r in select p.oid::regprocedure as sig from pg_proc p
             join pg_namespace n on n.oid = p.pronamespace
            where n.nspname in ('public','private')
              and p.proname || '(' || replace(oidvectortypes(p.proargtypes), ' ', '') || ')' = any (array['_assert_cash_register(uuid,uuid)', '_has_posted_journal(text,uuid,uuid)', '_payment_row_and_journal(uuid,uuid,numeric,text,date,text,text,uuid)', 'activity_logs_identifying_keys()', 'activity_logs_secret_keys()', 'activity_logs_sensitive_keys()', 'activity_logs_redact_row(jsonb)', 'activity_logs_redact()', 'audit_masked_keys()', 'audit_platform_admins_changes()', 'audit_sensitive_keys()', 'audit_redact_row(jsonb)', 'audit_trail_redact()', 'backfill_activity_logs_redaction()', 'block_client_expense_status_change()', 'create_payment_posted(jsonb)', 'force_client_expense_pending()', 'guard_payment_customer_matches_invoice()', 'has_role(uuid,app_role,uuid)', 'nz_actor_kind()', 'nz_assert_invoice_totals(uuid)', 'nz_post_credit_note_inventory(uuid)', 'nz_cn_inventory_trigger()', 'nz_collect_cash_invoice_on_approval()', 'nz_cost_blocked_documents()', 'nz_document_posting_state(text,uuid)', 'nz_dpl_guard_row()', 'nz_dpl_no_truncate()', 'nz_log_posting_failure(text,uuid,text,text,text,text,uuid,timestampwithtimezone)', 'nz_payment_requires_approved_invoice()', 'nz_posting_account_snapshot(uuid,text)', 'nz_posting_state(uuid)', 'nz_recompute_journal_totals(uuid)', 'nz_require_operation(uuid,text,uuid)', 'posting_map_health(uuid)', 'repair_metrics()', 'settle_invoices_atomic(jsonb)']) loop
    execute 'drop function ' || r.sig;
  end loop;
end $drop$;