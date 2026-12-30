# الفروق المقصودة — فرع أ (مُولَّد)

**مُولَّد بـ`scripts/parity/gen_parity_docs.py`** من لقطة الشغّالة (مأخوذة 2026-12-30T10:00:10.420382Z) + كتالوج بناء محلي.
**شجرة الميجريشنات:** `e2d926236edb1fc395d7f3678984d98659095c65` · **ملفات:** 339 · **صفوف `migration_log`:** 339

كل بند هنا **مش فجوة**، ومسجّل بسببه. أي صف مش في القوايم دي بيتعدّ فجوة.

## أ) الكائن موجود في البناء والمنحة مش موجودة

**25 صف.** التصنيف بقاعدة واحدة مطبقة على كل صف، والقاعدة بتفرق حسب **الدور**:

1. **`postgres` (مالك الجدول):** الامتياز ممنوح للمالك ضمنيًا، فالمنحة الصريحة زيادة مش فجوة. **متحقق باستعلام كتالوج** `has_table_privilege('postgres', …)` لكل صف — مش افتراض.
2. **`service_role`:** فجوة لو فيه أي مسار بيستخدمه — ملف في `supabase/functions/` أو `src/`. غير كده فرق مقصود.
3. **عمود «جسم الدوال»** مسجل كسياق: دالة `SECURITY DEFINER` مالكها `postgres` بتشتغل بامتيازات المالك، فذكرها للجدول **مش** بيخلق حاجة على `service_role`.

**حد الدليل:** الاسم اللي بيتكوّن نصًا وقت التشغيل (تجميع سلاسل) مش بيظهر في أي من الفحوص التلاتة. ده مش مثبت ولا منفي.

| الصف | الكائن | جسم دوال البناء | `supabase/functions/` | `src/` | امتياز المالك ضمني؟ | التصنيف |
|---|---|---|---|---|---|---|
| `private.migration_log · postgres · DELETE` | `private.migration_log` | 1 | 0 | 0 | أيوه | فرق مقصود (المالك) |
| `private.migration_log · postgres · INSERT` | `private.migration_log` | 1 | 0 | 0 | أيوه | فرق مقصود (المالك) |
| `private.migration_log · postgres · MAINTAIN` | `private.migration_log` | 1 | 0 | 0 | أيوه | فرق مقصود (المالك) |
| `private.migration_log · postgres · REFERENCES` | `private.migration_log` | 1 | 0 | 0 | أيوه | فرق مقصود (المالك) |
| `private.migration_log · postgres · SELECT` | `private.migration_log` | 1 | 0 | 0 | أيوه | فرق مقصود (المالك) |
| `private.migration_log · postgres · TRIGGER` | `private.migration_log` | 1 | 0 | 0 | أيوه | فرق مقصود (المالك) |
| `private.migration_log · postgres · TRUNCATE` | `private.migration_log` | 1 | 0 | 0 | أيوه | فرق مقصود (المالك) |
| `private.migration_log · postgres · UPDATE` | `private.migration_log` | 1 | 0 | 0 | أيوه | فرق مقصود (المالك) |
| `public.backup_runs · service_role · DELETE` | `public.backup_runs` | 4 | 0 | 0 | — | فرق مقصود |
| `public.backup_runs · service_role · TRUNCATE` | `public.backup_runs` | 4 | 0 | 0 | — | فرق مقصود |
| `public.backup_runs · service_role · UPDATE` | `public.backup_runs` | 4 | 0 | 0 | — | فرق مقصود |
| `public.migration_log · service_role · DELETE` | `public.migration_log` | 1 | 0 | 0 | — | فرق مقصود |
| `public.migration_log · service_role · MAINTAIN` | `public.migration_log` | 1 | 0 | 0 | — | فرق مقصود |
| `public.migration_log · service_role · REFERENCES` | `public.migration_log` | 1 | 0 | 0 | — | فرق مقصود |
| `public.migration_log · service_role · TRIGGER` | `public.migration_log` | 1 | 0 | 0 | — | فرق مقصود |
| `public.migration_log · service_role · TRUNCATE` | `public.migration_log` | 1 | 0 | 0 | — | فرق مقصود |
| `public.migration_log · service_role · UPDATE` | `public.migration_log` | 1 | 0 | 0 | — | فرق مقصود |
| `public.repair_log · service_role · DELETE` | `public.repair_log` | 1 | 0 | 0 | — | فرق مقصود |
| `public.repair_log · service_role · TRIGGER` | `public.repair_log` | 1 | 0 | 0 | — | فرق مقصود |
| `public.repair_log · service_role · TRUNCATE` | `public.repair_log` | 1 | 0 | 0 | — | فرق مقصود |
| `public.repair_log · service_role · UPDATE` | `public.repair_log` | 1 | 0 | 0 | — | فرق مقصود |
| `public.repair_metrics_snapshot · service_role · DELETE` | `public.repair_metrics_snapshot` | 1 | 0 | 0 | — | فرق مقصود |
| `public.repair_metrics_snapshot · service_role · TRIGGER` | `public.repair_metrics_snapshot` | 1 | 0 | 0 | — | فرق مقصود |
| `public.repair_metrics_snapshot · service_role · TRUNCATE` | `public.repair_metrics_snapshot` | 1 | 0 | 0 | — | فرق مقصود |
| `public.repair_metrics_snapshot · service_role · UPDATE` | `public.repair_metrics_snapshot` | 1 | 0 | 0 | — | فرق مقصود |

## تصنيف ثلاثي — منحة ← كائن ← الدور ← النوع ← السبب

**النوع ١:** الكائن مش موجود في البناء (فالمنحة مالهاش معنى). **النوع ٢:** الكائن موجود والدور مش محتاج المنحة. **النوع ٣:** الكائن موجود والدور محتاجها والبناء ناقصها — **عيب حقيقي**، مش انحراف متوقع.

**التصنيف من قراءة الاستخدام، مش من تصنيف سابق:** عمود «اللي بيلمس الكائن» من `pg_proc`، وعمود المسارات من فحص ملفات `supabase/functions/` و`src/` (قراءة الملفات نفسها، ملفات ≤300KB، من غير `node_modules`).

| المنحة | الكائن | الدور | النوع | السبب | اللي بيلمس الكائن (دالة `*` = SECURITY DEFINER) |
|---|---|---|---|---|---|
| `private.migration_log · postgres · DELETE` | `private.migration_log` | `postgres` | 2 | مالك الجدول — الامتياز ضمني (has_table_privilege = true)، فالمنحة الصريحة زيادة | migration_log_append_only |
| `private.migration_log · postgres · INSERT` | `private.migration_log` | `postgres` | 2 | مالك الجدول — الامتياز ضمني (has_table_privilege = true)، فالمنحة الصريحة زيادة | migration_log_append_only |
| `private.migration_log · postgres · MAINTAIN` | `private.migration_log` | `postgres` | 2 | مالك الجدول — الامتياز ضمني (has_table_privilege = true)، فالمنحة الصريحة زيادة | migration_log_append_only |
| `private.migration_log · postgres · REFERENCES` | `private.migration_log` | `postgres` | 2 | مالك الجدول — الامتياز ضمني (has_table_privilege = true)، فالمنحة الصريحة زيادة | migration_log_append_only |
| `private.migration_log · postgres · SELECT` | `private.migration_log` | `postgres` | 2 | مالك الجدول — الامتياز ضمني (has_table_privilege = true)، فالمنحة الصريحة زيادة | migration_log_append_only |
| `private.migration_log · postgres · TRIGGER` | `private.migration_log` | `postgres` | 2 | مالك الجدول — الامتياز ضمني (has_table_privilege = true)، فالمنحة الصريحة زيادة | migration_log_append_only |
| `private.migration_log · postgres · TRUNCATE` | `private.migration_log` | `postgres` | 2 | مالك الجدول — الامتياز ضمني (has_table_privilege = true)، فالمنحة الصريحة زيادة | migration_log_append_only |
| `private.migration_log · postgres · UPDATE` | `private.migration_log` | `postgres` | 2 | مالك الجدول — الامتياز ضمني (has_table_privilege = true)، فالمنحة الصريحة زيادة | migration_log_append_only |
| `public.backup_runs · service_role · DELETE` | `public.backup_runs` | `service_role` | 2 | صفر مسار خدمة على الجدول؛ اللي بيلمسه دوال SECURITY DEFINER مالكها postgres، فمنحة service_role مش مستخدمة | backup_health*, backup_run_finish*, backup_run_start*, ops_check* |
| `public.backup_runs · service_role · TRUNCATE` | `public.backup_runs` | `service_role` | 2 | صفر مسار خدمة على الجدول؛ اللي بيلمسه دوال SECURITY DEFINER مالكها postgres، فمنحة service_role مش مستخدمة | backup_health*, backup_run_finish*, backup_run_start*, ops_check* |
| `public.backup_runs · service_role · UPDATE` | `public.backup_runs` | `service_role` | 2 | صفر مسار خدمة على الجدول؛ اللي بيلمسه دوال SECURITY DEFINER مالكها postgres، فمنحة service_role مش مستخدمة | backup_health*, backup_run_finish*, backup_run_start*, ops_check* |
| `public.migration_log · service_role · DELETE` | `public.migration_log` | `service_role` | 2 | صفر مسار خدمة على الجدول؛ اللي بيلمسه دوال SECURITY DEFINER مالكها postgres، فمنحة service_role مش مستخدمة | migration_log_append_only |
| `public.migration_log · service_role · MAINTAIN` | `public.migration_log` | `service_role` | 2 | صفر مسار خدمة على الجدول؛ اللي بيلمسه دوال SECURITY DEFINER مالكها postgres، فمنحة service_role مش مستخدمة | migration_log_append_only |
| `public.migration_log · service_role · REFERENCES` | `public.migration_log` | `service_role` | 2 | صفر مسار خدمة على الجدول؛ اللي بيلمسه دوال SECURITY DEFINER مالكها postgres، فمنحة service_role مش مستخدمة | migration_log_append_only |
| `public.migration_log · service_role · TRIGGER` | `public.migration_log` | `service_role` | 2 | صفر مسار خدمة على الجدول؛ اللي بيلمسه دوال SECURITY DEFINER مالكها postgres، فمنحة service_role مش مستخدمة | migration_log_append_only |
| `public.migration_log · service_role · TRUNCATE` | `public.migration_log` | `service_role` | 2 | صفر مسار خدمة على الجدول؛ اللي بيلمسه دوال SECURITY DEFINER مالكها postgres، فمنحة service_role مش مستخدمة | migration_log_append_only |
| `public.migration_log · service_role · UPDATE` | `public.migration_log` | `service_role` | 2 | صفر مسار خدمة على الجدول؛ اللي بيلمسه دوال SECURITY DEFINER مالكها postgres، فمنحة service_role مش مستخدمة | migration_log_append_only |
| `public.repair_log · service_role · DELETE` | `public.repair_log` | `service_role` | 2 | صفر مسار خدمة على الجدول؛ اللي بيلمسه دوال SECURITY DEFINER مالكها postgres، فمنحة service_role مش مستخدمة | repair_log_append_only |
| `public.repair_log · service_role · TRIGGER` | `public.repair_log` | `service_role` | 2 | صفر مسار خدمة على الجدول؛ اللي بيلمسه دوال SECURITY DEFINER مالكها postgres، فمنحة service_role مش مستخدمة | repair_log_append_only |
| `public.repair_log · service_role · TRUNCATE` | `public.repair_log` | `service_role` | 2 | صفر مسار خدمة على الجدول؛ اللي بيلمسه دوال SECURITY DEFINER مالكها postgres، فمنحة service_role مش مستخدمة | repair_log_append_only |
| `public.repair_log · service_role · UPDATE` | `public.repair_log` | `service_role` | 2 | صفر مسار خدمة على الجدول؛ اللي بيلمسه دوال SECURITY DEFINER مالكها postgres، فمنحة service_role مش مستخدمة | repair_log_append_only |
| `public.repair_metrics_snapshot · service_role · DELETE` | `public.repair_metrics_snapshot` | `service_role` | 2 | صفر مسار خدمة على الجدول؛ اللي بيلمسه دوال SECURITY DEFINER مالكها postgres، فمنحة service_role مش مستخدمة | repair_metrics_snapshot_append_only |
| `public.repair_metrics_snapshot · service_role · TRIGGER` | `public.repair_metrics_snapshot` | `service_role` | 2 | صفر مسار خدمة على الجدول؛ اللي بيلمسه دوال SECURITY DEFINER مالكها postgres، فمنحة service_role مش مستخدمة | repair_metrics_snapshot_append_only |
| `public.repair_metrics_snapshot · service_role · TRUNCATE` | `public.repair_metrics_snapshot` | `service_role` | 2 | صفر مسار خدمة على الجدول؛ اللي بيلمسه دوال SECURITY DEFINER مالكها postgres، فمنحة service_role مش مستخدمة | repair_metrics_snapshot_append_only |
| `public.repair_metrics_snapshot · service_role · UPDATE` | `public.repair_metrics_snapshot` | `service_role` | 2 | صفر مسار خدمة على الجدول؛ اللي بيلمسه دوال SECURITY DEFINER مالكها postgres، فمنحة service_role مش مستخدمة | repair_metrics_snapshot_append_only |

**الحصيلة: نوع ١ = 0 · نوع ٢ = 25 · نوع ٣ = 0.** **النوع ١ صفر بالبناء** — كل الصفوف الـ25 كائناتها موجودة في البناء (ده تعريف القسم ده). الصفوف اللي كائنها غايب مسجلة في القسم (ب) تحت.


**الحصيلة: 25 فرق مقصود · 0 فجوة مفتوحة** من 25.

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
