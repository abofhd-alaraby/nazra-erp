-- rollback: 20261231020000_published_only_functions
-- يسقط الدوال اللي الحزمة دي ضافتها (بالعكس من ترتيب الإنشاء).
-- الحارس مربوط بأثر التطبيق نفسه، وبالتوقيع الكامل مش بالاسم: لو أول دالة في الحزمة
-- مش موجودة بنفس التوقيع، مفيش حاجة ترجع.

do $guard$
begin
  if to_regprocedure('public._assert_cash_register(uuid, uuid)') is null then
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
              and n.nspname || '.' || p.proname || '(' || oidvectortypes(p.proargtypes) || ')' = any (array['public._assert_cash_register(uuid, uuid)', 'public._has_posted_journal(text, uuid, uuid)', 'public._payment_row_and_journal(uuid, uuid, numeric, text, date, text, text, uuid)', 'public.activity_logs_identifying_keys()', 'public.activity_logs_secret_keys()', 'public.activity_logs_sensitive_keys()', 'public.activity_logs_redact_row(jsonb)', 'public.activity_logs_redact()', 'public.audit_masked_keys()', 'public.audit_platform_admins_changes()', 'public.audit_sensitive_keys()', 'public.audit_redact_row(jsonb)', 'public.audit_trail_redact()', 'public.backfill_activity_logs_redaction()', 'public.block_client_expense_status_change()', 'public.create_payment_posted(jsonb)', 'public.force_client_expense_pending()', 'public.guard_payment_customer_matches_invoice()', 'public.has_role(uuid, app_role, uuid)', 'public.nz_actor_kind()', 'public.nz_assert_invoice_totals(uuid)', 'public.nz_post_credit_note_inventory(uuid)', 'public.nz_cn_inventory_trigger()', 'public.nz_collect_cash_invoice_on_approval()', 'public.nz_cost_blocked_documents()', 'public.nz_document_posting_state(text, uuid)', 'public.nz_dpl_guard_row()', 'public.nz_dpl_no_truncate()', 'public.nz_log_posting_failure(text, uuid, text, text, text, text, uuid, timestamp with time zone)', 'public.nz_payment_requires_approved_invoice()', 'public.nz_posting_account_snapshot(uuid, text)', 'public.nz_posting_state(uuid)', 'public.nz_recompute_journal_totals(uuid)', 'public.nz_require_operation(uuid, text, uuid)', 'public.posting_map_health(uuid)', 'public.repair_metrics()', 'public.settle_invoices_atomic(jsonb)']) loop
    execute 'drop function ' || r.sig;
  end loop;
end $drop$;