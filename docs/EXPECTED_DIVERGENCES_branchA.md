# الفروق المقصودة — فرع أ (مُولَّد)

**مُولَّد بـ`scripts/parity/gen_parity_docs.py`** من لقطة الشغّالة (مأخوذة 2026-12-30T10:00:10.420382Z) + كتالوج بناء محلي.
**شجرة الميجريشنات:** `e2d926236edb1fc395d7f3678984d98659095c65` · **ملفات:** 339 · **صفوف `migration_log`:** 339

كل بند هنا **مش فجوة**، ومسجّل بسببه. أي صف مش في القوايم دي بيتعدّ فجوة.

## أ) الكائن موجود في البناء والمنحة مش موجودة — ومفيش مسار تطبيق بيطلبها

**25 صف.** كلهم على `postgres` (مالك الجدول) أو `service_role` (جداول تشغيل داخلي).
**الدليل:** البحث في `src/` و`supabase/functions/` مالاقش أي استخدام — اللي بيلمس الجداول دي سكربتات النشر بس.

| الصف | السبب |
|---|---|
| `private.migration_log · postgres · DELETE` | مفيش مسار تطبيق · دور المالك |
| `private.migration_log · postgres · INSERT` | مفيش مسار تطبيق · دور المالك |
| `private.migration_log · postgres · MAINTAIN` | مفيش مسار تطبيق · دور المالك |
| `private.migration_log · postgres · REFERENCES` | مفيش مسار تطبيق · دور المالك |
| `private.migration_log · postgres · SELECT` | مفيش مسار تطبيق · دور المالك |
| `private.migration_log · postgres · TRIGGER` | مفيش مسار تطبيق · دور المالك |
| `private.migration_log · postgres · TRUNCATE` | مفيش مسار تطبيق · دور المالك |
| `private.migration_log · postgres · UPDATE` | مفيش مسار تطبيق · دور المالك |
| `public.backup_runs · service_role · DELETE` | مفيش مسار تطبيق · دور خدمة داخلي |
| `public.backup_runs · service_role · TRUNCATE` | مفيش مسار تطبيق · دور خدمة داخلي |
| `public.backup_runs · service_role · UPDATE` | مفيش مسار تطبيق · دور خدمة داخلي |
| `public.migration_log · service_role · DELETE` | مفيش مسار تطبيق · دور خدمة داخلي |
| `public.migration_log · service_role · MAINTAIN` | مفيش مسار تطبيق · دور خدمة داخلي |
| `public.migration_log · service_role · REFERENCES` | مفيش مسار تطبيق · دور خدمة داخلي |
| `public.migration_log · service_role · TRIGGER` | مفيش مسار تطبيق · دور خدمة داخلي |
| `public.migration_log · service_role · TRUNCATE` | مفيش مسار تطبيق · دور خدمة داخلي |
| `public.migration_log · service_role · UPDATE` | مفيش مسار تطبيق · دور خدمة داخلي |
| `public.repair_log · service_role · DELETE` | مفيش مسار تطبيق · دور خدمة داخلي |
| `public.repair_log · service_role · TRIGGER` | مفيش مسار تطبيق · دور خدمة داخلي |
| `public.repair_log · service_role · TRUNCATE` | مفيش مسار تطبيق · دور خدمة داخلي |
| `public.repair_log · service_role · UPDATE` | مفيش مسار تطبيق · دور خدمة داخلي |
| `public.repair_metrics_snapshot · service_role · DELETE` | مفيش مسار تطبيق · دور خدمة داخلي |
| `public.repair_metrics_snapshot · service_role · TRIGGER` | مفيش مسار تطبيق · دور خدمة داخلي |
| `public.repair_metrics_snapshot · service_role · TRUNCATE` | مفيش مسار تطبيق · دور خدمة داخلي |
| `public.repair_metrics_snapshot · service_role · UPDATE` | مفيش مسار تطبيق · دور خدمة داخلي |

## ب) الكائن مش موجود في البناء أصلاً — مش فجوة منح

**23 صف جدول + 78 صف دالة.**

| الصف | السبب |
|---|---|
| `public._backfill_20261205_sales_role · authenticated · DELETE` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · authenticated · INSERT` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · authenticated · MAINTAIN` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · authenticated · REFERENCES` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · authenticated · SELECT` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · authenticated · TRIGGER` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · authenticated · UPDATE` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · postgres · DELETE` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · postgres · INSERT` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · postgres · MAINTAIN` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · postgres · REFERENCES` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · postgres · SELECT` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · postgres · TRIGGER` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · postgres · TRUNCATE` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · postgres · UPDATE` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · service_role · DELETE` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · service_role · INSERT` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · service_role · MAINTAIN` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · service_role · REFERENCES` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · service_role · SELECT` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · service_role · TRIGGER` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · service_role · TRUNCATE` | الكائن مش موجود في البناء |
| `public._backfill_20261205_sales_role · service_role · UPDATE` | الكائن مش موجود في البناء |
| `public._assert_cash_register(p_tenant uuid, p_register uuid) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public._has_posted_journal(_source_type text, _source_id uuid, _tenant_id uuid) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public._money_impl_get_ar_aging_mv() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public._money_impl_get_customer_balance_at(_customer_id uuid, _at timestamp with time zone) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public._money_impl_get_customer_balance_at(_customer_id uuid, _at timestamp with time zone) · service_role · EXECUTE` | الدالة مش موجودة في البناء |
| `public._money_impl_get_customer_stats() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public._money_impl_get_supplier_aging(_supplier_id uuid) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public._money_impl_get_supplier_chart_data(_supplier_id uuid) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public._money_impl_get_supplier_financial_summary(_supplier_id uuid) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public._money_impl_get_supplier_health_score(_supplier_id uuid) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public._money_impl_get_supplier_statement(_supplier_id uuid, _date_from date, _date_to date) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public._payment_row_and_journal(p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.activity_logs_identifying_keys() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.activity_logs_redact() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.activity_logs_redact_row(p_row jsonb) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.activity_logs_secret_keys() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.activity_logs_sensitive_keys() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.audit_masked_keys() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.audit_platform_admins_changes() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.audit_platform_admins_changes() · service_role · EXECUTE` | الدالة مش موجودة في البناء |
| `public.audit_redact_row(p_row jsonb) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.audit_sensitive_keys() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.audit_trail_redact() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.backfill_activity_logs_redaction() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.block_client_expense_status_change() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.create_payment_posted(p_payload jsonb) · authenticated · EXECUTE` | الدالة مش موجودة في البناء |
| `public.create_payment_posted(p_payload jsonb) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.force_client_expense_pending() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.guard_payment_customer_matches_invoice() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.guard_payment_customer_matches_invoice() · service_role · EXECUTE` | الدالة مش موجودة في البناء |
| `public.has_role(_user_id uuid, _role app_role, _tenant_id uuid) · authenticated · EXECUTE` | الدالة مش موجودة في البناء |
| `public.has_role(_user_id uuid, _role app_role, _tenant_id uuid) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.has_role(_user_id uuid, _role app_role, _tenant_id uuid) · service_role · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_actor_kind() · authenticated · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_actor_kind() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_actor_kind() · service_role · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_assert_invoice_totals(p_invoice_id uuid) · authenticated · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_assert_invoice_totals(p_invoice_id uuid) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_assert_invoice_totals(p_invoice_id uuid) · service_role · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_cn_inventory_trigger() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_cn_inventory_trigger() · service_role · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_collect_cash_invoice_on_approval() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_collect_cash_invoice_on_approval() · service_role · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_cost_blocked_documents() · authenticated · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_cost_blocked_documents() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_cost_blocked_documents() · service_role · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_document_posting_state(p_doc_type text, p_doc_id uuid) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_document_posting_state(p_doc_type text, p_doc_id uuid) · service_role · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_dpl_guard_row() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_dpl_guard_row() · service_role · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_dpl_no_truncate() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_dpl_no_truncate() · service_role · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_log_posting_failure(p_source_type text, p_source_id uuid, p_event text, p_reason text, p_status text, p_sqlstate text, p_tenant_id uuid, p_deadline timestamp with time zone) · authenticated · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_log_posting_failure(p_source_type text, p_source_id uuid, p_event text, p_reason text, p_status text, p_sqlstate text, p_tenant_id uuid, p_deadline timestamp with time zone) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_log_posting_failure(p_source_type text, p_source_id uuid, p_event text, p_reason text, p_status text, p_sqlstate text, p_tenant_id uuid, p_deadline timestamp with time zone) · service_role · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_payment_requires_approved_invoice() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_payment_requires_approved_invoice() · service_role · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_post_credit_note_inventory(_credit_note_id uuid) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_post_credit_note_inventory(_credit_note_id uuid) · service_role · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_posting_account_snapshot(_tenant_id uuid, _posting_key text) · authenticated · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_posting_account_snapshot(_tenant_id uuid, _posting_key text) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_posting_account_snapshot(_tenant_id uuid, _posting_key text) · service_role · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_posting_state(p_journal_id uuid) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_posting_state(p_journal_id uuid) · service_role · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_recompute_journal_totals(p_journal_id uuid) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_recompute_journal_totals(p_journal_id uuid) · service_role · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_require_operation(_user_id uuid, _item_key text, _tenant_id uuid) · authenticated · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_require_operation(_user_id uuid, _item_key text, _tenant_id uuid) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.nz_require_operation(_user_id uuid, _item_key text, _tenant_id uuid) · service_role · EXECUTE` | الدالة مش موجودة في البناء |
| `public.posting_map_health(_tenant_id uuid) · authenticated · EXECUTE` | الدالة مش موجودة في البناء |
| `public.posting_map_health(_tenant_id uuid) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.posting_map_health(_tenant_id uuid) · service_role · EXECUTE` | الدالة مش موجودة في البناء |
| `public.repair_metrics() · authenticated · EXECUTE` | الدالة مش موجودة في البناء |
| `public.repair_metrics() · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.repair_metrics() · service_role · EXECUTE` | الدالة مش موجودة في البناء |
| `public.settle_invoices_atomic(p_payload jsonb) · authenticated · EXECUTE` | الدالة مش موجودة في البناء |
| `public.settle_invoices_atomic(p_payload jsonb) · postgres · EXECUTE` | الدالة مش موجودة في البناء |
| `public.sync_payment_cash_movement() · postgres · EXECUTE` | الدالة مش موجودة في البناء |

## ج) `_backfill_20261205_sales_role`

**7 صفوف كتالوج** (جدول + 3 أعمدة + تريجر + pkey في طبقتين). موجود على الشغّالة ومش في الريبو، ومفيش ميجريشن بيعمله. **أي بناء نضيف مش هيعمله، وأي كود بيعتمد عليه هيفشل في بناء نضيف.**
