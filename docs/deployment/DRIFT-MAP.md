# خريطة الفرق بين الوثيقة والريبو — Drift Map

**الغرض:** `PROJECT_MAP.md` §7 بيقول إن تشغيل `supabase/migrations` من الأول **مش** بيعيد بناء قاعدة البيانات، وبيعدّد بنود اتصلحت بالإيد. الخريطة دي بتقابل **كل بند** بالملف اللي بيغطيه في الريبو، وبالعكس. **أي بند من غير ملف = المسار الموثّق ناقص.**

**مفيش قاعدة، مفيش تشغيل.** كله من الملفات.

## ١) بنود §7 × الملف

| # | البند في `PROJECT_MAP.md` §7 | الملف اللي بيغطيه | موجود في الريبو؟ |
|---|---|---|---|
| 1 | `get_customer_stats` بيرجع فاضي لأن الـview فاضي | `supabase/repairs/fix_stats.sql` | أيوه |
| 2 | صفوف `user_tenants` افتراضية مكرّرة ⇒ `get_current_tenant()` مبهم | `supabase/repairs/fix_tenant2.sql` | أيوه |
| 3 | ٢٧ صف `chart_of_accounts` + تصنيفات ومخازن وأدوار وفترات وإعدادات بـ`tenant_id = NULL` | `supabase/repairs/fix_seed.sql` | أيوه |
| 4 | جدول `approval_requests` ناقص | `supabase/repairs/create_approval_requests.sql` | أيوه |
| 5 | `fiscal_periods.status` وتريجر المزامنة ناقصين | `supabase/repairs/fix_fiscal.sql` | أيوه |
| 6 | `prevent_posted_journal_mutation` بيمنع تحديث الإجماليات المشتقة | `supabase/repairs/fix_guard.sql` | أيوه |
| 7 | `company_settings` مكرّر | `supabase/repairs/fix_company.sql` | أيوه |
| 8 | `purchase_order_items` عليه سياسة SELECT بس | `supabase/repairs/fix_po_items_policies.sql` | أيوه |
| 9 | الـsequences من غير `USAGE` لـ`authenticated` | `supabase/repairs/fix_sequence_grants.sql` | أيوه |
| 10 | RPC `record_supplier_payment` مش موجود في أي ترحيل | `supabase/repairs/create_record_supplier_payment.sql` | أيوه |
| 11 | `supplier_payments.payment_number` NOT NULL بلا default | **مفيش ملف** | **لأ — مش موجود في الريبو.** `repairs/README.md` بيقول حرفيًا «Also required, not in these files». الأمر: `grep -rln payment_number supabase/repairs/` ⇒ `README.md` بس |
| 12 | `save_quotation_with_items` بيعمل cast لـ`document_status` بدل `quote_status` | `supabase/repairs/sq_fixed.sql` | أيوه |
| 13 | `chart_of_accounts.current_balance` عمره ما اتحدّث | `supabase/repairs/fix_account_balances.sql` | أيوه |

**نتيجة الصف ١١:** المسار الموثّق **مش بيوصل** لقاعدة شغّالة من ملفات الريبو لوحده، لأن بند واحد من ١٣ معندوش ملف. ده اللي لازم يتقفل قبل أي اعتماد على المسار.

**وكمان:** §7 بيقول «٢٢ من أول ٣٠ ترحيل بيفشلوا على Postgres عادي» — ده **وصف مش ملف**، ومفيش له تغطية في الريبو.

## ٢) ملفات `supabase/repairs/` × البند (الاتجاه التاني)

| الملف | البند اللي بيغطيه |
|---|---|
| `add_customer_contacts_payment_promises.sql` | — |
| `add_customer_contacts_payment_promises_policies.sql` | — |
| `admin_users_overview.sql` | — |
| `create_approval_requests.sql` | §7.4 |
| `create_journal_for_purchase_invoice.sql` | — (ذكره `repairs/README.md` بند ١٣) |
| `create_journal_for_supplier_payment.sql` | — |
| `create_record_supplier_payment.sql` | §7.10 |
| `fix_account_balances.sql` | §7.13 |
| `fix_company.sql` | §7.7 |
| `fix_dashboard_cash_balance.sql` | — |
| `fix_fiscal.sql` | §7.5 |
| `fix_guard.sql` | §7.6 |
| `fix_po_items_policies.sql` | §7.8 |
| `fix_security_phase_a.sql` | §10 |
| `fix_seed.sql` | §7.3 |
| `fix_sequence_grants.sql` | §7.9 |
| `fix_stats.sql` | §7.1 |
| `fix_tenant2.sql` | §7.2 |
| `handle_new_user_least_privilege.sql` | — |
| `migrate_quotations_to_quotes.sql` | — |
| `policies_from_live.sql` | §10 |
| `post_purchase_invoice_v2.sql` | — (ذكره `repairs/README.md` بند ١٤) |
| `post_purchase_invoice_with_3way_match.sql` | — |
| `record_supplier_payment_idempotent.sql` | — |
| `record_supplier_payment_with_journal.sql` | — |
| `role_sections_complete.sql` | — |
| `sq_fixed.sql` | §7.12 |
| `test_tenant_isolation.sql` | — |
| `user_permission_overrides.sql` | — |

**العدد:** 29 ملف SQL في `supabase/repairs/` (`ls -1 supabase/repairs/*.sql | wc -l`)، منهم **14** مربوطين ببند في §7 أو §10، و**15** مفيش بند في الوثيقة بيشاور عليهم.

**الملفات اللي مفيش بند ليها مش «زيادة»** — دي إصلاحات اتطبقت برضه، ومحدش كتب في الوثيقة ليه. سايبها حقائق هنا، مفيش حكم.

## ٣) drift حيّ — تعريفات على المنشورة مختلفة عن الريبو

المصدر: `review/approve-atomic/catalog-published-20261208.txt` (لقطة كتالوج المنشورة). **اللقطة اتأكدت إنها بتقرا الأجسام بالبايت:** استخراج `check_financial_limit` منها طلع نفس `md5(prosrc)` اللي رجع من قراءة الكتالوج الحيّة (`defs17-published-20261208-e7a4f090.out.txt`) — `2efda350…` و`6edc2379…` بالظبط.

| الدالة | md5(prosrc) الحيّ | md5(prosrc) في الريبو | آخر تعريف في الريبو | الفرق |
|---|---|---|---|---|
| `check_financial_limit(uuid,text,numeric)` | `2efda35021dd8957876547f6c6579cf0` | `2b5c0e024435ebbf3a94c0c59221bd67` | `supabase/migrations/20261204260000_definer_user_id_helpers_self_only.sql:8` | الحيّ فيه بلوك `user_limit_overrides` (`_o_inv` / `_o_cred` / `_o_disc` / `_has_override`) **مش موجود في الريبو** |
| `check_financial_limit(uuid,uuid,text,numeric)` | `6edc2379b8f41f65dd36eec7c150f75c` | `3f2ea377d26c04b5377efc9eb829b005` | `…20261204260000_definer_user_id_helpers_self_only.sql:72` | نفس البلوك |
| `void_invoice(uuid,text)` | `b7be48295f26723e5df3dd081d1600ba` | `e53550b4f2f024fb3466f434c47a2f80` | `…20261204200000_fix034_void_invoice_tenant_and_role.sql:14` | الحيّ فيه `PERFORM set_config('app.writer', 'void_invoice', true);` و`_reason text DEFAULT NULL::text`؛ الريبو مفيهوش الاتنين |

**و`check_financial_limit` نسخة الـ٣ معاملات الحيّة مفيهاش معامل `_tenant` أصلاً** — بتعمله بنفسها (`_tenant := public.get_current_tenant();`) وبتستخدمه في ثلاث جمل `WHERE` بالشكل `(_tenant is null or tenant_id = _tenant)`. **فصف ٣ب في `tenant-check-lines-20261208-v2.md` خاص بالنسخة الرباعية بس**، لأنها هي الوحيدة اللي بتاخد `_tenant` من المنادي.

**القاعدة اللي بتطلع من الجدول:** أي `CREATE OR REPLACE` لدالة من الريبو لازم يتبنى من الجسم الحيّ. التلاتة دول لو اتعملوا من الريبو هترجّع الدالة لنسخة أقدم — وده بالظبط اللي حصل في `package-D`.

**ميزة سقوف المستخدم — كلها غايبة من الريبو:**
| العنصر | في المنشورة | في الريبو |
|---|---|---|
| جدول `user_limit_overrides` | أيوه | **لأ** |
| `ulo_select_self_or_admin` · `ulo_write_admin` | أيوه | **لأ** |
| `touch_user_limit_overrides` + تريجر | أيوه (`md5=2087ee763cae5a840d5f9851ac4e1eb8`) | **لأ** |
| `get_user_limits(uuid)` | أيوه (`md5=a3dfa6b281f64aa7504ce840c02a0395`) | **لأ** |
| `save_user_limits(uuid,jsonb)` | أيوه (`md5=f071fef5f0ad989916210009e03ee22b`) | **لأ** |
| `ulim_is_service_call()` | **لأ** | **لأ** |
| بلوك `user_limit_overrides` جوه `check_financial_limit` | أيوه | **لأ** |

الأمر: `grep -rlc user_limit_overrides supabase/migrations/ supabase/repairs/` ⇒ **٠** في الاتنين.

## ٤) حاجات بره الريبو خالص

| الحاجة | الحالة |
|---|---|
| `package/20261206*` (شغل الفواتير: تعديل فاتورة معتمدة · فاتورة تولد مسودة) | **مش في الريبو.** موجود في مجلد المراجعة بس |
| `sync_invoice_status` | **مش في الريبو** (`grep -rc sync_invoice_status supabase/migrations/` ⇒ ٠)، وشغّال على قاعدة البيانات. `package-C` بيضيفه |
| `supabase/pending/` (٣ ملفات) | في الريبو، بس **معلّقة** بكلمة صاحب القرار — مش جزء من مسار النشر |
