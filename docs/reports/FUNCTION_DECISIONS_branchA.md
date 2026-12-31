# قرارات مصالحة الدوال — مُولَّد

**المولّد:** `scripts/parity/build_reconciliation.py` · **الميجريشن:** `20261231000000_functions_reconcile_published.sql` (39 دالة)

| الدالة | النسخة اللي كسبت | السبب | الاعتماديات |
|---|---|---|---|
| `private.can_view_money(text)` | **main** | المنشورة بتتجاوز المدير بلا شرط tenant_id (أي أدمن في أي شركة) — main مربوط بـv_tenant | `has_role` |
| `private.doc_state(text,uuid)` | **pub** | المنشورة +1 فحص صريح و+1 تحقق هوية | — |
| `private.money_field_real(text)` | **pub** | فرق شكلي — المنشورة | — |
| `private.state_log_trg()` | **pub** | فرق شكلي — المنشورة | — |
| `approve_invoice_posted(uuid)` | **pub** | المنشورة +2 فحص صريح و+2 تحقق هوية | — |
| `auto_assign_default_tenant()` | **main** | المنشورة بتعمل شركة تلقائيًا عند التسجيل — تغيير دلالة التسجيل مش مصالحة | — |
| `backup_health(integer)` | **main** | main بيقصر القراءة على is_platform_admin؛ المنشورة بتسمح لأي أدمن شركة — main أضيق | `has_role` |
| `cancel_credit_note(uuid)` | **pub** | المنشورة +1 فحص صريح | — |
| `confirm_credit_note(uuid)` | **pub** | المنشورة +2 فحص صريح | — |
| `create_journal_for_delivery_note(uuid)` | **pub** | المنشورة +1 فحص صريح و+1 تحقق هوية | — |
| `create_journal_for_goods_receipt(uuid)` | **pub** | المنشورة +1 فحص صريح و+1 تحقق هوية | — |
| `ensure_credit_note_posting_accounts()` | **pub** | فرق شكلي — المنشورة | — |
| `ensure_logistics_posting_accounts()` | **pub** | فرق شكلي — المنشورة | — |
| `get_ar_aging_mv()` | **pub** | بوابة الفلوس: المنشورة بتحجب المبالغ | `_money_impl_get_ar_aging_mv` |
| `get_current_tenant()` | **pub** | المنشورة بتتحقق من الحساب الموقوف وتحدد الشركة | — |
| `get_customer_balance_at(uuid,timestamp with time zone)` | **pub** | بوابة الفلوس: المنشورة بتحجب المبالغ | `_money_impl_get_customer_balance_at` |
| `get_customer_stats()` | **pub** | بوابة الفلوس: المنشورة بتحجب المبالغ | `_money_impl_get_customer_stats` |
| `get_dashboard_overview()` | **pub** | بوابة الفلوس: المنشورة بتحجب المبالغ | — |
| `get_supplier_aging(uuid)` | **pub** | بوابة الفلوس: المنشورة بتحجب المبالغ | `_money_impl_get_supplier_aging` |
| `get_supplier_chart_data(uuid)` | **pub** | بوابة الفلوس: المنشورة بتحجب المبالغ | `_money_impl_get_supplier_chart_data` |
| `get_supplier_financial_summary(uuid)` | **pub** | بوابة الفلوس: المنشورة بتحجب المبالغ | `_money_impl_get_supplier_financial_summary` |
| `get_supplier_health_score(uuid)` | **pub** | بوابة الفلوس: المنشورة بتحجب المبالغ | `_money_impl_get_supplier_health_score` |
| `get_supplier_statement(uuid,date,date)` | **pub** | بوابة الفلوس: المنشورة بتحجب المبالغ | `_money_impl_get_supplier_statement` |
| `get_user_limits(uuid)` | **pub** | المنشورة +3 فحص صريح | `has_role` |
| `handle_new_user()` | **main** | المنشورة بتعمل شركة+عضوية تلقائيًا عند التسجيل — وده بيمنع provision_tenant | — |
| `is_tenant_member(uuid,uuid)` | **pub** | المنشورة بتتحقق من الهوية والشركة | — |
| `nz_dispatch_events(integer)` | **pub** | فرق شكلي — المنشورة | — |
| `prevent_posted_journal_mutation()` | **pub** | المنشورة بترفض تغيير مجاميع القيد المرحّل | `nz_recompute_journal_totals` |
| `prevent_posted_payment_mutation()` | **pub** | فرق شكلي — المنشورة | `_has_posted_journal` |
| `refresh_mv_dashboard_counts()` | **pub** | المنشورة بتضيف 8 حرّاس شركة | — |
| `resolve_posting_account(uuid,text)` | **pub** | المنشورة +1 فحص صريح | — |
| `reverse_journal_for_credit_note(uuid)` | **pub** | فرق شكلي — المنشورة | — |
| `reverse_stock_for_credit_note(uuid)` | **pub** | المنشورة +2 فحص صريح و+2 تحقق هوية | — |
| `save_invoice_with_items(uuid,jsonb,jsonb)` | **pub** | التحصيل النقدي بيمر على _payment_row_and_journal وعلى فاتورة معتمدة | `_payment_row_and_journal` |
| `save_role_section_permissions(uuid,jsonb)` | **main** | main بيرفض الأقسام خارج الـ18 وبيرفض INVALID_CHANGES — المنشورة بتقبل أي مفتاح | `has_role` |
| `save_user_limits(uuid,jsonb)` | **pub** | المنشورة +3 فحص صريح | `has_role` |
| `_money_impl_get_ar_aging_mv()` | **pub** | موجودة على المنشورة بس، والـ9 البوابة بتنادي عليها | — |
| `_money_impl_get_customer_balance_at(uuid,timestamp with time zone)` | **pub** | موجودة على المنشورة بس، والـ9 البوابة بتنادي عليها | — |
| `_money_impl_get_customer_stats()` | **pub** | موجودة على المنشورة بس، والـ9 البوابة بتنادي عليها | — |
| `_money_impl_get_supplier_aging(uuid)` | **pub** | موجودة على المنشورة بس، والـ9 البوابة بتنادي عليها | — |
| `_money_impl_get_supplier_chart_data(uuid)` | **pub** | موجودة على المنشورة بس، والـ9 البوابة بتنادي عليها | — |
| `_money_impl_get_supplier_financial_summary(uuid)` | **pub** | موجودة على المنشورة بس، والـ9 البوابة بتنادي عليها | — |
| `_money_impl_get_supplier_health_score(uuid)` | **pub** | موجودة على المنشورة بس، والـ9 البوابة بتنادي عليها | — |
| `_money_impl_get_supplier_statement(uuid,date,date)` | **pub** | موجودة على المنشورة بس، والـ9 البوابة بتنادي عليها | — |

**الإجمالي: 44 دالة — المنشورة 39 · main 5.**
