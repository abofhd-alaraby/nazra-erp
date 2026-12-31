# الحزمة التانية — دوال على المنشورة بس (مُولَّد)

**الميجريشن:** `20261231020000_published_only_functions.sql` · **العدد:** 37 · **ترتيب طوبولوجي** حسب الاعتماديات بينهم.

| # | الدالة | الاعتماديات داخل الحزمة |
|---|---|---|
| 1 | `_assert_cash_register(uuid,uuid)` | — |
| 2 | `_has_posted_journal(text,uuid,uuid)` | — |
| 3 | `_payment_row_and_journal(uuid,uuid,numeric,text,date,text,text,uuid)` | — |
| 4 | `activity_logs_identifying_keys()` | — |
| 5 | `activity_logs_secret_keys()` | — |
| 6 | `activity_logs_sensitive_keys()` | `activity_logs_identifying_keys`, `activity_logs_secret_keys` |
| 7 | `activity_logs_redact_row(jsonb)` | `activity_logs_identifying_keys`, `activity_logs_secret_keys`, `activity_logs_sensitive_keys` |
| 8 | `activity_logs_redact()` | `activity_logs_redact_row` |
| 9 | `audit_masked_keys()` | — |
| 10 | `audit_platform_admins_changes()` | — |
| 11 | `audit_sensitive_keys()` | `audit_masked_keys` |
| 12 | `audit_redact_row(jsonb)` | `audit_masked_keys`, `audit_sensitive_keys` |
| 13 | `audit_trail_redact()` | `audit_redact_row` |
| 14 | `backfill_activity_logs_redaction()` | `activity_logs_redact_row`, `activity_logs_sensitive_keys` |
| 15 | `block_client_expense_status_change()` | — |
| 16 | `create_payment_posted(jsonb)` | `_assert_cash_register`, `_payment_row_and_journal` |
| 17 | `force_client_expense_pending()` | — |
| 18 | `guard_payment_customer_matches_invoice()` | — |
| 19 | `has_role(uuid,app_role,uuid)` | — |
| 20 | `nz_actor_kind()` | — |
| 21 | `nz_assert_invoice_totals(uuid)` | — |
| 22 | `nz_post_credit_note_inventory(uuid)` | — |
| 23 | `nz_cn_inventory_trigger()` | `nz_post_credit_note_inventory` |
| 24 | `nz_collect_cash_invoice_on_approval()` | `_payment_row_and_journal` |
| 25 | `nz_cost_blocked_documents()` | — |
| 26 | `nz_document_posting_state(text,uuid)` | — |
| 27 | `nz_dpl_guard_row()` | — |
| 28 | `nz_dpl_no_truncate()` | — |
| 29 | `nz_log_posting_failure(text,uuid,text,text,text,text,uuid,timestamp with time zone)` | — |
| 30 | `nz_payment_requires_approved_invoice()` | — |
| 31 | `nz_posting_account_snapshot(uuid,text)` | — |
| 32 | `nz_posting_state(uuid)` | — |
| 33 | `nz_recompute_journal_totals(uuid)` | — |
| 34 | `nz_require_operation(uuid,text,uuid)` | `nz_actor_kind` |
| 35 | `posting_map_health(uuid)` | — |
| 36 | `repair_metrics()` | — |
| 37 | `settle_invoices_atomic(jsonb)` | `_assert_cash_register`, `_payment_row_and_journal` |
