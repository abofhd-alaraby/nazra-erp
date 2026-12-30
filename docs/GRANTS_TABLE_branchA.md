# جدول المنح — فرع أ مقابل الشغّالة

**نفس طريقة الجدول الأول:** نفس الاستعلام على الطرفين، قراءة كتالوج، مفيش قيمة مكتوبة باليد.
**وقت القياس:** ٢٠٢٦-١٢-٣٠ ١١:٤٥ EET · **الرأس:** `32be9d8` · **البناء:** `nazra_a` · 338 ميجريشن · 338 نجح · صفر فشل

## الملخص

| الطبقة | الشغّالة | البناء | في الاتنين | على الشغّالة بس | في البناء بس | مختلف | تحقق |
|---|---|---|---|---|---|---|---|
| grants | 3126 | 3102 | 3072 | **54** | 30 | 0 | ✅ |
| column_grants | 6 | 6 | 6 | **0** | 0 | 0 | ✅ |
| function_grants | 624 | 563 | 546 | **78** | 17 | 0 | ✅ |
| default_acl | 0 | 0 | 0 | **0** | 0 | 0 | ✅ |

**إجمالي «على الشغّالة بس» = 132 صف** (54 جدول + 78 دالة) · **«في البناء بس» = صفر** بعد `20261230106000_grants_match_live_residual` اللي سحب الـ47 (30 جدول + 17 دالة) بالاسم.

## grants — على الشغّالة بس (54)

- `private | migration_log | postgres | DELETE`
- `private | migration_log | postgres | INSERT`
- `private | migration_log | postgres | MAINTAIN`
- `private | migration_log | postgres | REFERENCES`
- `private | migration_log | postgres | SELECT`
- `private | migration_log | postgres | TRIGGER`
- `private | migration_log | postgres | TRUNCATE`
- `private | migration_log | postgres | UPDATE`
- `public | _backfill_20261205_sales_role | authenticated | DELETE`
- `public | _backfill_20261205_sales_role | authenticated | INSERT`
- `public | _backfill_20261205_sales_role | authenticated | MAINTAIN`
- `public | _backfill_20261205_sales_role | authenticated | REFERENCES`
- `public | _backfill_20261205_sales_role | authenticated | SELECT`
- `public | _backfill_20261205_sales_role | authenticated | TRIGGER`
- `public | _backfill_20261205_sales_role | authenticated | UPDATE`
- `public | _backfill_20261205_sales_role | postgres | DELETE`
- `public | _backfill_20261205_sales_role | postgres | INSERT`
- `public | _backfill_20261205_sales_role | postgres | MAINTAIN`
- `public | _backfill_20261205_sales_role | postgres | REFERENCES`
- `public | _backfill_20261205_sales_role | postgres | SELECT`
- `public | _backfill_20261205_sales_role | postgres | TRIGGER`
- `public | _backfill_20261205_sales_role | postgres | TRUNCATE`
- `public | _backfill_20261205_sales_role | postgres | UPDATE`
- `public | _backfill_20261205_sales_role | service_role | DELETE`
- `public | _backfill_20261205_sales_role | service_role | INSERT`
- `public | _backfill_20261205_sales_role | service_role | MAINTAIN`
- `public | _backfill_20261205_sales_role | service_role | REFERENCES`
- `public | _backfill_20261205_sales_role | service_role | SELECT`
- `public | _backfill_20261205_sales_role | service_role | TRIGGER`
- `public | _backfill_20261205_sales_role | service_role | TRUNCATE`
- `public | _backfill_20261205_sales_role | service_role | UPDATE`
- `public | backup_runs | service_role | DELETE`
- `public | backup_runs | service_role | TRUNCATE`
- `public | backup_runs | service_role | UPDATE`
- `public | migration_log | service_role | DELETE`
- `public | migration_log | service_role | MAINTAIN`
- `public | migration_log | service_role | REFERENCES`
- `public | migration_log | service_role | TRIGGER`
- `public | migration_log | service_role | TRUNCATE`
- `public | migration_log | service_role | UPDATE`
- `public | repair_log | service_role | DELETE`
- `public | repair_log | service_role | TRIGGER`
- `public | repair_log | service_role | TRUNCATE`
- `public | repair_log | service_role | UPDATE`
- `public | repair_metrics_snapshot | service_role | DELETE`
- `public | repair_metrics_snapshot | service_role | TRIGGER`
- `public | repair_metrics_snapshot | service_role | TRUNCATE`
- `public | repair_metrics_snapshot | service_role | UPDATE`
- `public | tenants | authenticated | DELETE`
- `public | tenants | authenticated | INSERT`
- `public | tenants | authenticated | UPDATE`
- `public | user_tenants | authenticated | DELETE`
- `public | user_tenants | authenticated | INSERT`
- `public | user_tenants | authenticated | UPDATE`

## grants — في البناء بس (30)

- `public | activity_logs | authenticated | DELETE`
- `public | activity_logs | authenticated | UPDATE`
- `public | audit_trail | authenticated | DELETE`
- `public | audit_trail | authenticated | INSERT`
- `public | audit_trail | authenticated | REFERENCES`
- `public | audit_trail | authenticated | TRIGGER`
- `public | audit_trail | authenticated | UPDATE`
- `public | tenant_appearance | authenticated | DELETE`
- `public | tenant_appearance | authenticated | INSERT`
- `public | tenant_appearance | authenticated | MAINTAIN`
- `public | tenant_appearance | authenticated | REFERENCES`
- `public | tenant_appearance | authenticated | SELECT`
- `public | tenant_appearance | authenticated | TRIGGER`
- `public | tenant_appearance | authenticated | UPDATE`
- `public | tenant_appearance | postgres | DELETE`
- `public | tenant_appearance | postgres | INSERT`
- `public | tenant_appearance | postgres | MAINTAIN`
- `public | tenant_appearance | postgres | REFERENCES`
- `public | tenant_appearance | postgres | SELECT`
- `public | tenant_appearance | postgres | TRIGGER`
- `public | tenant_appearance | postgres | TRUNCATE`
- `public | tenant_appearance | postgres | UPDATE`
- `public | tenant_appearance | service_role | DELETE`
- `public | tenant_appearance | service_role | INSERT`
- `public | tenant_appearance | service_role | MAINTAIN`
- `public | tenant_appearance | service_role | REFERENCES`
- `public | tenant_appearance | service_role | SELECT`
- `public | tenant_appearance | service_role | TRIGGER`
- `public | tenant_appearance | service_role | TRUNCATE`
- `public | tenant_appearance | service_role | UPDATE`

## function_grants — على الشغّالة بس (78)

- `public | _assert_cash_register | p_tenant uuid, p_register uuid | postgres | EXECUTE`
- `public | _has_posted_journal | _source_type text, _source_id uuid, _tenant_id uuid | postgres | EXECUTE`
- `public | _money_impl_get_ar_aging_mv |  | postgres | EXECUTE`
- `public | _money_impl_get_customer_balance_at | _customer_id uuid, _at timestamp with time zone | postgres | EXECUTE`
- `public | _money_impl_get_customer_balance_at | _customer_id uuid, _at timestamp with time zone | service_role | EXECUTE`
- `public | _money_impl_get_customer_stats |  | postgres | EXECUTE`
- `public | _money_impl_get_supplier_aging | _supplier_id uuid | postgres | EXECUTE`
- `public | _money_impl_get_supplier_chart_data | _supplier_id uuid | postgres | EXECUTE`
- `public | _money_impl_get_supplier_financial_summary | _supplier_id uuid | postgres | EXECUTE`
- `public | _money_impl_get_supplier_health_score | _supplier_id uuid | postgres | EXECUTE`
- `public | _money_impl_get_supplier_statement | _supplier_id uuid, _date_from date, _date_to date | postgres | EXECUTE`
- `public | _payment_row_and_journal | p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid | postgres | EXECUTE`
- `public | activity_logs_identifying_keys |  | postgres | EXECUTE`
- `public | activity_logs_redact |  | postgres | EXECUTE`
- `public | activity_logs_redact_row | p_row jsonb | postgres | EXECUTE`
- `public | activity_logs_secret_keys |  | postgres | EXECUTE`
- `public | activity_logs_sensitive_keys |  | postgres | EXECUTE`
- `public | audit_masked_keys |  | postgres | EXECUTE`
- `public | audit_platform_admins_changes |  | postgres | EXECUTE`
- `public | audit_platform_admins_changes |  | service_role | EXECUTE`
- `public | audit_redact_row | p_row jsonb | postgres | EXECUTE`
- `public | audit_sensitive_keys |  | postgres | EXECUTE`
- `public | audit_trail_redact |  | postgres | EXECUTE`
- `public | backfill_activity_logs_redaction |  | postgres | EXECUTE`
- `public | block_client_expense_status_change |  | postgres | EXECUTE`
- `public | create_payment_posted | p_payload jsonb | authenticated | EXECUTE`
- `public | create_payment_posted | p_payload jsonb | postgres | EXECUTE`
- `public | force_client_expense_pending |  | postgres | EXECUTE`
- `public | guard_payment_customer_matches_invoice |  | postgres | EXECUTE`
- `public | guard_payment_customer_matches_invoice |  | service_role | EXECUTE`
- `public | has_role | _user_id uuid, _role app_role, _tenant_id uuid | authenticated | EXECUTE`
- `public | has_role | _user_id uuid, _role app_role, _tenant_id uuid | postgres | EXECUTE`
- `public | has_role | _user_id uuid, _role app_role, _tenant_id uuid | service_role | EXECUTE`
- `public | nz_actor_kind |  | authenticated | EXECUTE`
- `public | nz_actor_kind |  | postgres | EXECUTE`
- `public | nz_actor_kind |  | service_role | EXECUTE`
- `public | nz_assert_invoice_totals | p_invoice_id uuid | authenticated | EXECUTE`
- `public | nz_assert_invoice_totals | p_invoice_id uuid | postgres | EXECUTE`
- `public | nz_assert_invoice_totals | p_invoice_id uuid | service_role | EXECUTE`
- `public | nz_cn_inventory_trigger |  | postgres | EXECUTE`
- `public | nz_cn_inventory_trigger |  | service_role | EXECUTE`
- `public | nz_collect_cash_invoice_on_approval |  | postgres | EXECUTE`
- `public | nz_collect_cash_invoice_on_approval |  | service_role | EXECUTE`
- `public | nz_cost_blocked_documents |  | authenticated | EXECUTE`
- `public | nz_cost_blocked_documents |  | postgres | EXECUTE`
- `public | nz_cost_blocked_documents |  | service_role | EXECUTE`
- `public | nz_document_posting_state | p_doc_type text, p_doc_id uuid | postgres | EXECUTE`
- `public | nz_document_posting_state | p_doc_type text, p_doc_id uuid | service_role | EXECUTE`
- `public | nz_dpl_guard_row |  | postgres | EXECUTE`
- `public | nz_dpl_guard_row |  | service_role | EXECUTE`
- `public | nz_dpl_no_truncate |  | postgres | EXECUTE`
- `public | nz_dpl_no_truncate |  | service_role | EXECUTE`
- `public | nz_log_posting_failure | p_source_type text, p_source_id uuid, p_event text, p_reason text, p_status text, p_sqlstate text, p_tenant_id uuid, p_deadline timestamp with time zone | authenticated | EXECUTE`
- `public | nz_log_posting_failure | p_source_type text, p_source_id uuid, p_event text, p_reason text, p_status text, p_sqlstate text, p_tenant_id uuid, p_deadline timestamp with time zone | postgres | EXECUTE`
- `public | nz_log_posting_failure | p_source_type text, p_source_id uuid, p_event text, p_reason text, p_status text, p_sqlstate text, p_tenant_id uuid, p_deadline timestamp with time zone | service_role | EXECUTE`
- `public | nz_payment_requires_approved_invoice |  | postgres | EXECUTE`
- `public | nz_payment_requires_approved_invoice |  | service_role | EXECUTE`
- `public | nz_post_credit_note_inventory | _credit_note_id uuid | postgres | EXECUTE`
- `public | nz_post_credit_note_inventory | _credit_note_id uuid | service_role | EXECUTE`
- `public | nz_posting_account_snapshot | _tenant_id uuid, _posting_key text | authenticated | EXECUTE`
- `public | nz_posting_account_snapshot | _tenant_id uuid, _posting_key text | postgres | EXECUTE`
- `public | nz_posting_account_snapshot | _tenant_id uuid, _posting_key text | service_role | EXECUTE`
- `public | nz_posting_state | p_journal_id uuid | postgres | EXECUTE`
- `public | nz_posting_state | p_journal_id uuid | service_role | EXECUTE`
- `public | nz_recompute_journal_totals | p_journal_id uuid | postgres | EXECUTE`
- `public | nz_recompute_journal_totals | p_journal_id uuid | service_role | EXECUTE`
- `public | nz_require_operation | _user_id uuid, _item_key text, _tenant_id uuid | authenticated | EXECUTE`
- `public | nz_require_operation | _user_id uuid, _item_key text, _tenant_id uuid | postgres | EXECUTE`
- `public | nz_require_operation | _user_id uuid, _item_key text, _tenant_id uuid | service_role | EXECUTE`
- `public | posting_map_health | _tenant_id uuid | authenticated | EXECUTE`
- `public | posting_map_health | _tenant_id uuid | postgres | EXECUTE`
- `public | posting_map_health | _tenant_id uuid | service_role | EXECUTE`
- `public | repair_metrics |  | authenticated | EXECUTE`
- `public | repair_metrics |  | postgres | EXECUTE`
- `public | repair_metrics |  | service_role | EXECUTE`
- `public | settle_invoices_atomic | p_payload jsonb | authenticated | EXECUTE`
- `public | settle_invoices_atomic | p_payload jsonb | postgres | EXECUTE`
- `public | sync_payment_cash_movement |  | postgres | EXECUTE`

## function_grants — في البناء بس (17)

- `public | _has_posted_journal | _source_type text, _source_id uuid | authenticated | EXECUTE`
- `public | _has_posted_journal | _source_type text, _source_id uuid | postgres | EXECUTE`
- `public | _has_posted_journal | _source_type text, _source_id uuid | service_role | EXECUTE`
- `public | _resolve_open_period | _tenant_id uuid, _date date | postgres | EXECUTE`
- `public | _resolve_open_period | _tenant_id uuid, _date date | service_role | EXECUTE`
- `public | posting_policy_activation_append_only |  | authenticated | EXECUTE`
- `public | posting_policy_activation_append_only |  | postgres | EXECUTE`
- `public | posting_policy_activation_append_only |  | service_role | EXECUTE`
- `public | repair_log_append_only |  | authenticated | EXECUTE`
- `public | repair_log_append_only |  | postgres | EXECUTE`
- `public | repair_log_append_only |  | service_role | EXECUTE`
- `public | repair_metrics_snapshot_append_only |  | authenticated | EXECUTE`
- `public | repair_metrics_snapshot_append_only |  | postgres | EXECUTE`
- `public | repair_metrics_snapshot_append_only |  | service_role | EXECUTE`
- `public | touch_tenant_appearance |  | authenticated | EXECUTE`
- `public | touch_tenant_appearance |  | postgres | EXECUTE`
- `public | touch_tenant_appearance |  | service_role | EXECUTE`
