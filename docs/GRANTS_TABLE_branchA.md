# جدول المنح والسياسات — مُولَّد

**مُولَّد بـ`scripts/parity/gen_parity_docs.py`** من لقطة الشغّالة (مأخوذة 2026-12-30T10:00:10.420382Z) + كتالوج بناء محلي.
**شجرة الميجريشنات:** `355a0fc4473cf187c12f91b32776c0605cea33a4` · **ملفات:** 338

| الطبقة | الشغّالة | البناء | في الاتنين | على الشغّالة بس | في البناء بس | تحقق |
|---|---|---|---|---|---|---|
| صلاحيات الجداول | 3126 | 3072 | 3072 | 54 | 0 | ✅ |
| صلاحيات الدوال | 624 | 546 | 546 | 78 | 0 | ✅ |
| سياسات tenants/user_tenants | 7 | 7 | 7 | 0 | 0 | ✅ |

**إجمالي «على الشغّالة بس»:** جداول 54 · دوال 78 · سياسات 0
**إجمالي «في البناء بس»:** جداول 0 · دوال 0 · سياسات 0

## صلاحيات الجداول — على الشغّالة بس (54)

- `private.migration_log · postgres · DELETE`
- `private.migration_log · postgres · INSERT`
- `private.migration_log · postgres · MAINTAIN`
- `private.migration_log · postgres · REFERENCES`
- `private.migration_log · postgres · SELECT`
- `private.migration_log · postgres · TRIGGER`
- `private.migration_log · postgres · TRUNCATE`
- `private.migration_log · postgres · UPDATE`
- `public._backfill_20261205_sales_role · authenticated · DELETE`
- `public._backfill_20261205_sales_role · authenticated · INSERT`
- `public._backfill_20261205_sales_role · authenticated · MAINTAIN`
- `public._backfill_20261205_sales_role · authenticated · REFERENCES`
- `public._backfill_20261205_sales_role · authenticated · SELECT`
- `public._backfill_20261205_sales_role · authenticated · TRIGGER`
- `public._backfill_20261205_sales_role · authenticated · UPDATE`
- `public._backfill_20261205_sales_role · postgres · DELETE`
- `public._backfill_20261205_sales_role · postgres · INSERT`
- `public._backfill_20261205_sales_role · postgres · MAINTAIN`
- `public._backfill_20261205_sales_role · postgres · REFERENCES`
- `public._backfill_20261205_sales_role · postgres · SELECT`
- `public._backfill_20261205_sales_role · postgres · TRIGGER`
- `public._backfill_20261205_sales_role · postgres · TRUNCATE`
- `public._backfill_20261205_sales_role · postgres · UPDATE`
- `public._backfill_20261205_sales_role · service_role · DELETE`
- `public._backfill_20261205_sales_role · service_role · INSERT`
- `public._backfill_20261205_sales_role · service_role · MAINTAIN`
- `public._backfill_20261205_sales_role · service_role · REFERENCES`
- `public._backfill_20261205_sales_role · service_role · SELECT`
- `public._backfill_20261205_sales_role · service_role · TRIGGER`
- `public._backfill_20261205_sales_role · service_role · TRUNCATE`
- `public._backfill_20261205_sales_role · service_role · UPDATE`
- `public.backup_runs · service_role · DELETE`
- `public.backup_runs · service_role · TRUNCATE`
- `public.backup_runs · service_role · UPDATE`
- `public.migration_log · service_role · DELETE`
- `public.migration_log · service_role · MAINTAIN`
- `public.migration_log · service_role · REFERENCES`
- `public.migration_log · service_role · TRIGGER`
- `public.migration_log · service_role · TRUNCATE`
- `public.migration_log · service_role · UPDATE`
- `public.repair_log · service_role · DELETE`
- `public.repair_log · service_role · TRIGGER`
- `public.repair_log · service_role · TRUNCATE`
- `public.repair_log · service_role · UPDATE`
- `public.repair_metrics_snapshot · service_role · DELETE`
- `public.repair_metrics_snapshot · service_role · TRIGGER`
- `public.repair_metrics_snapshot · service_role · TRUNCATE`
- `public.repair_metrics_snapshot · service_role · UPDATE`
- `public.tenants · authenticated · DELETE`
- `public.tenants · authenticated · INSERT`
- `public.tenants · authenticated · UPDATE`
- `public.user_tenants · authenticated · DELETE`
- `public.user_tenants · authenticated · INSERT`
- `public.user_tenants · authenticated · UPDATE`

## صلاحيات الدوال — على الشغّالة بس (78)

- `public._assert_cash_register(p_tenant uuid, p_register uuid) · postgres · EXECUTE`
- `public._has_posted_journal(_source_type text, _source_id uuid, _tenant_id uuid) · postgres · EXECUTE`
- `public._money_impl_get_ar_aging_mv() · postgres · EXECUTE`
- `public._money_impl_get_customer_balance_at(_customer_id uuid, _at timestamp with time zone) · postgres · EXECUTE`
- `public._money_impl_get_customer_balance_at(_customer_id uuid, _at timestamp with time zone) · service_role · EXECUTE`
- `public._money_impl_get_customer_stats() · postgres · EXECUTE`
- `public._money_impl_get_supplier_aging(_supplier_id uuid) · postgres · EXECUTE`
- `public._money_impl_get_supplier_chart_data(_supplier_id uuid) · postgres · EXECUTE`
- `public._money_impl_get_supplier_financial_summary(_supplier_id uuid) · postgres · EXECUTE`
- `public._money_impl_get_supplier_health_score(_supplier_id uuid) · postgres · EXECUTE`
- `public._money_impl_get_supplier_statement(_supplier_id uuid, _date_from date, _date_to date) · postgres · EXECUTE`
- `public._payment_row_and_journal(p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid) · postgres · EXECUTE`
- `public.activity_logs_identifying_keys() · postgres · EXECUTE`
- `public.activity_logs_redact() · postgres · EXECUTE`
- `public.activity_logs_redact_row(p_row jsonb) · postgres · EXECUTE`
- `public.activity_logs_secret_keys() · postgres · EXECUTE`
- `public.activity_logs_sensitive_keys() · postgres · EXECUTE`
- `public.audit_masked_keys() · postgres · EXECUTE`
- `public.audit_platform_admins_changes() · postgres · EXECUTE`
- `public.audit_platform_admins_changes() · service_role · EXECUTE`
- `public.audit_redact_row(p_row jsonb) · postgres · EXECUTE`
- `public.audit_sensitive_keys() · postgres · EXECUTE`
- `public.audit_trail_redact() · postgres · EXECUTE`
- `public.backfill_activity_logs_redaction() · postgres · EXECUTE`
- `public.block_client_expense_status_change() · postgres · EXECUTE`
- `public.create_payment_posted(p_payload jsonb) · authenticated · EXECUTE`
- `public.create_payment_posted(p_payload jsonb) · postgres · EXECUTE`
- `public.force_client_expense_pending() · postgres · EXECUTE`
- `public.guard_payment_customer_matches_invoice() · postgres · EXECUTE`
- `public.guard_payment_customer_matches_invoice() · service_role · EXECUTE`
- `public.has_role(_user_id uuid, _role app_role, _tenant_id uuid) · authenticated · EXECUTE`
- `public.has_role(_user_id uuid, _role app_role, _tenant_id uuid) · postgres · EXECUTE`
- `public.has_role(_user_id uuid, _role app_role, _tenant_id uuid) · service_role · EXECUTE`
- `public.nz_actor_kind() · authenticated · EXECUTE`
- `public.nz_actor_kind() · postgres · EXECUTE`
- `public.nz_actor_kind() · service_role · EXECUTE`
- `public.nz_assert_invoice_totals(p_invoice_id uuid) · authenticated · EXECUTE`
- `public.nz_assert_invoice_totals(p_invoice_id uuid) · postgres · EXECUTE`
- `public.nz_assert_invoice_totals(p_invoice_id uuid) · service_role · EXECUTE`
- `public.nz_cn_inventory_trigger() · postgres · EXECUTE`
- `public.nz_cn_inventory_trigger() · service_role · EXECUTE`
- `public.nz_collect_cash_invoice_on_approval() · postgres · EXECUTE`
- `public.nz_collect_cash_invoice_on_approval() · service_role · EXECUTE`
- `public.nz_cost_blocked_documents() · authenticated · EXECUTE`
- `public.nz_cost_blocked_documents() · postgres · EXECUTE`
- `public.nz_cost_blocked_documents() · service_role · EXECUTE`
- `public.nz_document_posting_state(p_doc_type text, p_doc_id uuid) · postgres · EXECUTE`
- `public.nz_document_posting_state(p_doc_type text, p_doc_id uuid) · service_role · EXECUTE`
- `public.nz_dpl_guard_row() · postgres · EXECUTE`
- `public.nz_dpl_guard_row() · service_role · EXECUTE`
- `public.nz_dpl_no_truncate() · postgres · EXECUTE`
- `public.nz_dpl_no_truncate() · service_role · EXECUTE`
- `public.nz_log_posting_failure(p_source_type text, p_source_id uuid, p_event text, p_reason text, p_status text, p_sqlstate text, p_tenant_id uuid, p_deadline timestamp with time zone) · authenticated · EXECUTE`
- `public.nz_log_posting_failure(p_source_type text, p_source_id uuid, p_event text, p_reason text, p_status text, p_sqlstate text, p_tenant_id uuid, p_deadline timestamp with time zone) · postgres · EXECUTE`
- `public.nz_log_posting_failure(p_source_type text, p_source_id uuid, p_event text, p_reason text, p_status text, p_sqlstate text, p_tenant_id uuid, p_deadline timestamp with time zone) · service_role · EXECUTE`
- `public.nz_payment_requires_approved_invoice() · postgres · EXECUTE`
- `public.nz_payment_requires_approved_invoice() · service_role · EXECUTE`
- `public.nz_post_credit_note_inventory(_credit_note_id uuid) · postgres · EXECUTE`
- `public.nz_post_credit_note_inventory(_credit_note_id uuid) · service_role · EXECUTE`
- `public.nz_posting_account_snapshot(_tenant_id uuid, _posting_key text) · authenticated · EXECUTE`
- `public.nz_posting_account_snapshot(_tenant_id uuid, _posting_key text) · postgres · EXECUTE`
- `public.nz_posting_account_snapshot(_tenant_id uuid, _posting_key text) · service_role · EXECUTE`
- `public.nz_posting_state(p_journal_id uuid) · postgres · EXECUTE`
- `public.nz_posting_state(p_journal_id uuid) · service_role · EXECUTE`
- `public.nz_recompute_journal_totals(p_journal_id uuid) · postgres · EXECUTE`
- `public.nz_recompute_journal_totals(p_journal_id uuid) · service_role · EXECUTE`
- `public.nz_require_operation(_user_id uuid, _item_key text, _tenant_id uuid) · authenticated · EXECUTE`
- `public.nz_require_operation(_user_id uuid, _item_key text, _tenant_id uuid) · postgres · EXECUTE`
- `public.nz_require_operation(_user_id uuid, _item_key text, _tenant_id uuid) · service_role · EXECUTE`
- `public.posting_map_health(_tenant_id uuid) · authenticated · EXECUTE`
- `public.posting_map_health(_tenant_id uuid) · postgres · EXECUTE`
- `public.posting_map_health(_tenant_id uuid) · service_role · EXECUTE`
- `public.repair_metrics() · authenticated · EXECUTE`
- `public.repair_metrics() · postgres · EXECUTE`
- `public.repair_metrics() · service_role · EXECUTE`
- `public.settle_invoices_atomic(p_payload jsonb) · authenticated · EXECUTE`
- `public.settle_invoices_atomic(p_payload jsonb) · postgres · EXECUTE`
- `public.sync_payment_cash_movement() · postgres · EXECUTE`

## صلاحيات الجداول — في البناء بس (0)


## صلاحيات الدوال — في البناء بس (0)


## سياسات — على الشغّالة بس (0)


## سياسات — في البناء بس (0)


## تعريف السياسات على الطرفين

| السياسة | الشغّالة | البناء | مطابق؟ |
|---|---|---|---|
| `tenants · Admins can create tenants` | `INSERT · authenticated · using=- · check=has_role(auth.uid(), 'admin'::app_role)` | `INSERT · authenticated · using=- · check=has_role(auth.uid(), 'admin'::app_role)` | أيوه |
| `tenants · Platform admins can insert tenants` | `INSERT · authenticated · using=- · check=is_platform_admin(auth.uid())` | `INSERT · authenticated · using=- · check=is_platform_admin(auth.uid())` | أيوه |
| `tenants · Platform admins can update tenants` | `UPDATE · authenticated · using=is_platform_admin(auth.uid()) · check=is_platform_admin(auth.uid())` | `UPDATE · authenticated · using=is_platform_admin(auth.uid()) · check=is_platform_admin(auth.uid())` | أيوه |
| `tenants · Tenant admins can update their tenant` | `UPDATE · authenticated · using=((id = get_current_tenant()) AND has_role(auth.uid(), 'admin'::app_role)) · check=-` | `UPDATE · authenticated · using=((id = get_current_tenant()) AND has_role(auth.uid(), 'admin'::app_role)) · check=-` | أيوه |
| `tenants · Users can view their tenants` | `SELECT · authenticated · using=(id IN ( SELECT get_user_tenants(auth.uid()) AS get_user_tenants)) · check=-` | `SELECT · authenticated · using=(id IN ( SELECT get_user_tenants(auth.uid()) AS get_user_tenants)) · check=-` | أيوه |
| `user_tenants · Admins can manage tenant memberships` | `ALL · authenticated · using=((tenant_id = get_current_tenant()) AND has_role(auth.uid(), 'admin'::app_role)) · check=-` | `ALL · authenticated · using=((tenant_id = get_current_tenant()) AND has_role(auth.uid(), 'admin'::app_role)) · check=-` | أيوه |
| `user_tenants · Users can view their tenant memberships` | `SELECT · authenticated · using=((user_id = auth.uid()) OR ((tenant_id = get_current_tenant()) AND has_role(auth.uid(), 'admin'::app_role))) · check=-` | `SELECT · authenticated · using=((user_id = auth.uid()) OR ((tenant_id = get_current_tenant()) AND has_role(auth.uid(), 'admin'::app_role))) · check=-` | أيوه |


## دليل كل صف — الكائن موجود في البناء ولا لأ

**لكل صف على الشغّالة بس:** الكائن اللي الصلاحية عليه — موجود في البناء؟ بأي تعريف؟

| الصف | الكائن | موجود في البناء؟ | الدليل |
|---|---|---|---|
| `private.migration_log · postgres · DELETE` | `private.migration_log` | أيوه | موجود كـ relkind=r |
| `private.migration_log · postgres · INSERT` | `private.migration_log` | أيوه | موجود كـ relkind=r |
| `private.migration_log · postgres · MAINTAIN` | `private.migration_log` | أيوه | موجود كـ relkind=r |
| `private.migration_log · postgres · REFERENCES` | `private.migration_log` | أيوه | موجود كـ relkind=r |
| `private.migration_log · postgres · SELECT` | `private.migration_log` | أيوه | موجود كـ relkind=r |
| `private.migration_log · postgres · TRIGGER` | `private.migration_log` | أيوه | موجود كـ relkind=r |
| `private.migration_log · postgres · TRUNCATE` | `private.migration_log` | أيوه | موجود كـ relkind=r |
| `private.migration_log · postgres · UPDATE` | `private.migration_log` | أيوه | موجود كـ relkind=r |
| `public._backfill_20261205_sales_role · authenticated · DELETE` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · authenticated · INSERT` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · authenticated · MAINTAIN` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · authenticated · REFERENCES` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · authenticated · SELECT` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · authenticated · TRIGGER` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · authenticated · UPDATE` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · postgres · DELETE` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · postgres · INSERT` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · postgres · MAINTAIN` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · postgres · REFERENCES` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · postgres · SELECT` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · postgres · TRIGGER` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · postgres · TRUNCATE` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · postgres · UPDATE` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · service_role · DELETE` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · service_role · INSERT` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · service_role · MAINTAIN` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · service_role · REFERENCES` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · service_role · SELECT` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · service_role · TRIGGER` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · service_role · TRUNCATE` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public._backfill_20261205_sales_role · service_role · UPDATE` | `public._backfill_20261205_sales_role` | لأ | مفيش كائن بالاسم ده في pg_class داخل public/private |
| `public.backup_runs · service_role · DELETE` | `public.backup_runs` | أيوه | موجود كـ relkind=r |
| `public.backup_runs · service_role · TRUNCATE` | `public.backup_runs` | أيوه | موجود كـ relkind=r |
| `public.backup_runs · service_role · UPDATE` | `public.backup_runs` | أيوه | موجود كـ relkind=r |
| `public.migration_log · service_role · DELETE` | `public.migration_log` | أيوه | موجود كـ relkind=r |
| `public.migration_log · service_role · MAINTAIN` | `public.migration_log` | أيوه | موجود كـ relkind=r |
| `public.migration_log · service_role · REFERENCES` | `public.migration_log` | أيوه | موجود كـ relkind=r |
| `public.migration_log · service_role · TRIGGER` | `public.migration_log` | أيوه | موجود كـ relkind=r |
| `public.migration_log · service_role · TRUNCATE` | `public.migration_log` | أيوه | موجود كـ relkind=r |
| `public.migration_log · service_role · UPDATE` | `public.migration_log` | أيوه | موجود كـ relkind=r |
| `public.repair_log · service_role · DELETE` | `public.repair_log` | أيوه | موجود كـ relkind=r |
| `public.repair_log · service_role · TRIGGER` | `public.repair_log` | أيوه | موجود كـ relkind=r |
| `public.repair_log · service_role · TRUNCATE` | `public.repair_log` | أيوه | موجود كـ relkind=r |
| `public.repair_log · service_role · UPDATE` | `public.repair_log` | أيوه | موجود كـ relkind=r |
| `public.repair_metrics_snapshot · service_role · DELETE` | `public.repair_metrics_snapshot` | أيوه | موجود كـ relkind=r |
| `public.repair_metrics_snapshot · service_role · TRIGGER` | `public.repair_metrics_snapshot` | أيوه | موجود كـ relkind=r |
| `public.repair_metrics_snapshot · service_role · TRUNCATE` | `public.repair_metrics_snapshot` | أيوه | موجود كـ relkind=r |
| `public.repair_metrics_snapshot · service_role · UPDATE` | `public.repair_metrics_snapshot` | أيوه | موجود كـ relkind=r |
| `public.tenants · authenticated · DELETE` | `public.tenants` | أيوه | موجود كـ relkind=r |
| `public.tenants · authenticated · INSERT` | `public.tenants` | أيوه | موجود كـ relkind=r |
| `public.tenants · authenticated · UPDATE` | `public.tenants` | أيوه | موجود كـ relkind=r |
| `public.user_tenants · authenticated · DELETE` | `public.user_tenants` | أيوه | موجود كـ relkind=r |
| `public.user_tenants · authenticated · INSERT` | `public.user_tenants` | أيوه | موجود كـ relkind=r |
| `public.user_tenants · authenticated · UPDATE` | `public.user_tenants` | أيوه | موجود كـ relkind=r |
| `public._assert_cash_register(p_tenant uuid, p_register uuid) · postgres · EXECUTE` | `public._assert_cash_register(p_tenant uuid, p_register uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public._has_posted_journal(_source_type text, _source_id uuid, _tenant_id uuid) · postgres · EXECUTE` | `public._has_posted_journal(_source_type text, _source_id uuid, _tenant_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public._money_impl_get_ar_aging_mv() · postgres · EXECUTE` | `public._money_impl_get_ar_aging_mv()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public._money_impl_get_customer_balance_at(_customer_id uuid, _at timestamp with time zone) · postgres · EXECUTE` | `public._money_impl_get_customer_balance_at(_customer_id uuid, _at timestamp with time zone)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public._money_impl_get_customer_balance_at(_customer_id uuid, _at timestamp with time zone) · service_role · EXECUTE` | `public._money_impl_get_customer_balance_at(_customer_id uuid, _at timestamp with time zone)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public._money_impl_get_customer_stats() · postgres · EXECUTE` | `public._money_impl_get_customer_stats()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public._money_impl_get_supplier_aging(_supplier_id uuid) · postgres · EXECUTE` | `public._money_impl_get_supplier_aging(_supplier_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public._money_impl_get_supplier_chart_data(_supplier_id uuid) · postgres · EXECUTE` | `public._money_impl_get_supplier_chart_data(_supplier_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public._money_impl_get_supplier_financial_summary(_supplier_id uuid) · postgres · EXECUTE` | `public._money_impl_get_supplier_financial_summary(_supplier_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public._money_impl_get_supplier_health_score(_supplier_id uuid) · postgres · EXECUTE` | `public._money_impl_get_supplier_health_score(_supplier_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public._money_impl_get_supplier_statement(_supplier_id uuid, _date_from date, _date_to date) · postgres · EXECUTE` | `public._money_impl_get_supplier_statement(_supplier_id uuid, _date_from date, _date_to date)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public._payment_row_and_journal(p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid) · postgres · EXECUTE` | `public._payment_row_and_journal(p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.activity_logs_identifying_keys() · postgres · EXECUTE` | `public.activity_logs_identifying_keys()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.activity_logs_redact() · postgres · EXECUTE` | `public.activity_logs_redact()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.activity_logs_redact_row(p_row jsonb) · postgres · EXECUTE` | `public.activity_logs_redact_row(p_row jsonb)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.activity_logs_secret_keys() · postgres · EXECUTE` | `public.activity_logs_secret_keys()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.activity_logs_sensitive_keys() · postgres · EXECUTE` | `public.activity_logs_sensitive_keys()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.audit_masked_keys() · postgres · EXECUTE` | `public.audit_masked_keys()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.audit_platform_admins_changes() · postgres · EXECUTE` | `public.audit_platform_admins_changes()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.audit_platform_admins_changes() · service_role · EXECUTE` | `public.audit_platform_admins_changes()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.audit_redact_row(p_row jsonb) · postgres · EXECUTE` | `public.audit_redact_row(p_row jsonb)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.audit_sensitive_keys() · postgres · EXECUTE` | `public.audit_sensitive_keys()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.audit_trail_redact() · postgres · EXECUTE` | `public.audit_trail_redact()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.backfill_activity_logs_redaction() · postgres · EXECUTE` | `public.backfill_activity_logs_redaction()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.block_client_expense_status_change() · postgres · EXECUTE` | `public.block_client_expense_status_change()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.create_payment_posted(p_payload jsonb) · authenticated · EXECUTE` | `public.create_payment_posted(p_payload jsonb)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.create_payment_posted(p_payload jsonb) · postgres · EXECUTE` | `public.create_payment_posted(p_payload jsonb)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.force_client_expense_pending() · postgres · EXECUTE` | `public.force_client_expense_pending()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.guard_payment_customer_matches_invoice() · postgres · EXECUTE` | `public.guard_payment_customer_matches_invoice()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.guard_payment_customer_matches_invoice() · service_role · EXECUTE` | `public.guard_payment_customer_matches_invoice()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.has_role(_user_id uuid, _role app_role, _tenant_id uuid) · authenticated · EXECUTE` | `public.has_role(_user_id uuid, _role app_role, _tenant_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.has_role(_user_id uuid, _role app_role, _tenant_id uuid) · postgres · EXECUTE` | `public.has_role(_user_id uuid, _role app_role, _tenant_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.has_role(_user_id uuid, _role app_role, _tenant_id uuid) · service_role · EXECUTE` | `public.has_role(_user_id uuid, _role app_role, _tenant_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_actor_kind() · authenticated · EXECUTE` | `public.nz_actor_kind()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_actor_kind() · postgres · EXECUTE` | `public.nz_actor_kind()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_actor_kind() · service_role · EXECUTE` | `public.nz_actor_kind()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_assert_invoice_totals(p_invoice_id uuid) · authenticated · EXECUTE` | `public.nz_assert_invoice_totals(p_invoice_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_assert_invoice_totals(p_invoice_id uuid) · postgres · EXECUTE` | `public.nz_assert_invoice_totals(p_invoice_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_assert_invoice_totals(p_invoice_id uuid) · service_role · EXECUTE` | `public.nz_assert_invoice_totals(p_invoice_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_cn_inventory_trigger() · postgres · EXECUTE` | `public.nz_cn_inventory_trigger()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_cn_inventory_trigger() · service_role · EXECUTE` | `public.nz_cn_inventory_trigger()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_collect_cash_invoice_on_approval() · postgres · EXECUTE` | `public.nz_collect_cash_invoice_on_approval()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_collect_cash_invoice_on_approval() · service_role · EXECUTE` | `public.nz_collect_cash_invoice_on_approval()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_cost_blocked_documents() · authenticated · EXECUTE` | `public.nz_cost_blocked_documents()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_cost_blocked_documents() · postgres · EXECUTE` | `public.nz_cost_blocked_documents()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_cost_blocked_documents() · service_role · EXECUTE` | `public.nz_cost_blocked_documents()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_document_posting_state(p_doc_type text, p_doc_id uuid) · postgres · EXECUTE` | `public.nz_document_posting_state(p_doc_type text, p_doc_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_document_posting_state(p_doc_type text, p_doc_id uuid) · service_role · EXECUTE` | `public.nz_document_posting_state(p_doc_type text, p_doc_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_dpl_guard_row() · postgres · EXECUTE` | `public.nz_dpl_guard_row()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_dpl_guard_row() · service_role · EXECUTE` | `public.nz_dpl_guard_row()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_dpl_no_truncate() · postgres · EXECUTE` | `public.nz_dpl_no_truncate()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_dpl_no_truncate() · service_role · EXECUTE` | `public.nz_dpl_no_truncate()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_log_posting_failure(p_source_type text, p_source_id uuid, p_event text, p_reason text, p_status text, p_sqlstate text, p_tenant_id uuid, p_deadline timestamp with time zone) · authenticated · EXECUTE` | `public.nz_log_posting_failure(p_source_type text, p_source_id uuid, p_event text, p_reason text, p_status text, p_sqlstate text, p_tenant_id uuid, p_deadline timestamp with time zone)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_log_posting_failure(p_source_type text, p_source_id uuid, p_event text, p_reason text, p_status text, p_sqlstate text, p_tenant_id uuid, p_deadline timestamp with time zone) · postgres · EXECUTE` | `public.nz_log_posting_failure(p_source_type text, p_source_id uuid, p_event text, p_reason text, p_status text, p_sqlstate text, p_tenant_id uuid, p_deadline timestamp with time zone)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_log_posting_failure(p_source_type text, p_source_id uuid, p_event text, p_reason text, p_status text, p_sqlstate text, p_tenant_id uuid, p_deadline timestamp with time zone) · service_role · EXECUTE` | `public.nz_log_posting_failure(p_source_type text, p_source_id uuid, p_event text, p_reason text, p_status text, p_sqlstate text, p_tenant_id uuid, p_deadline timestamp with time zone)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_payment_requires_approved_invoice() · postgres · EXECUTE` | `public.nz_payment_requires_approved_invoice()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_payment_requires_approved_invoice() · service_role · EXECUTE` | `public.nz_payment_requires_approved_invoice()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_post_credit_note_inventory(_credit_note_id uuid) · postgres · EXECUTE` | `public.nz_post_credit_note_inventory(_credit_note_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_post_credit_note_inventory(_credit_note_id uuid) · service_role · EXECUTE` | `public.nz_post_credit_note_inventory(_credit_note_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_posting_account_snapshot(_tenant_id uuid, _posting_key text) · authenticated · EXECUTE` | `public.nz_posting_account_snapshot(_tenant_id uuid, _posting_key text)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_posting_account_snapshot(_tenant_id uuid, _posting_key text) · postgres · EXECUTE` | `public.nz_posting_account_snapshot(_tenant_id uuid, _posting_key text)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_posting_account_snapshot(_tenant_id uuid, _posting_key text) · service_role · EXECUTE` | `public.nz_posting_account_snapshot(_tenant_id uuid, _posting_key text)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_posting_state(p_journal_id uuid) · postgres · EXECUTE` | `public.nz_posting_state(p_journal_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_posting_state(p_journal_id uuid) · service_role · EXECUTE` | `public.nz_posting_state(p_journal_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_recompute_journal_totals(p_journal_id uuid) · postgres · EXECUTE` | `public.nz_recompute_journal_totals(p_journal_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_recompute_journal_totals(p_journal_id uuid) · service_role · EXECUTE` | `public.nz_recompute_journal_totals(p_journal_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_require_operation(_user_id uuid, _item_key text, _tenant_id uuid) · authenticated · EXECUTE` | `public.nz_require_operation(_user_id uuid, _item_key text, _tenant_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_require_operation(_user_id uuid, _item_key text, _tenant_id uuid) · postgres · EXECUTE` | `public.nz_require_operation(_user_id uuid, _item_key text, _tenant_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.nz_require_operation(_user_id uuid, _item_key text, _tenant_id uuid) · service_role · EXECUTE` | `public.nz_require_operation(_user_id uuid, _item_key text, _tenant_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.posting_map_health(_tenant_id uuid) · authenticated · EXECUTE` | `public.posting_map_health(_tenant_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.posting_map_health(_tenant_id uuid) · postgres · EXECUTE` | `public.posting_map_health(_tenant_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.posting_map_health(_tenant_id uuid) · service_role · EXECUTE` | `public.posting_map_health(_tenant_id uuid)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.repair_metrics() · authenticated · EXECUTE` | `public.repair_metrics()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.repair_metrics() · postgres · EXECUTE` | `public.repair_metrics()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.repair_metrics() · service_role · EXECUTE` | `public.repair_metrics()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.settle_invoices_atomic(p_payload jsonb) · authenticated · EXECUTE` | `public.settle_invoices_atomic(p_payload jsonb)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.settle_invoices_atomic(p_payload jsonb) · postgres · EXECUTE` | `public.settle_invoices_atomic(p_payload jsonb)` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |
| `public.sync_payment_cash_movement() · postgres · EXECUTE` | `public.sync_payment_cash_movement()` | لأ | مفيش دالة بالتوقيع ده في pg_proc داخل public/private |

**من 54 صف جداول: 31 كائنهم موجود في البناء.** **من 78 صف دوال: 0 دالتهم موجودة في البناء.**
