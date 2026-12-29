# إكمال التثبيت — حالة التسليم وخطة اللي بعده

آخر تحديث: ٢٩/١٢/٢٠٢٦ · الفرع `fix/illness4-install-gaps`

## الفكرة في سطر

الريبو متأخر عن القاعدة الشغّالة في حاجات، ومتقدّم عليها في حاجات تانية. الاتنين مش نسخة من التاني:
**الشغّالة = الريبو + تعديلات بالإيد. الريبو = الشغّالة + شغل ما اتدفعش.**
الهدف: بناء من الملفات لوحده يطلع نفس النظام اللي اتختبر، وصفر فرق غير مفسّر.

## اللي خلص

| الحاجة | الملف | القياس |
|---|---|---|
| ١٥ دالة `nz_*` | `20261229151000_nz_functions_from_live.sql` | بناء ٣٣٧/٣٣٧ |
| ٥ تريجرات `nz_*` | `20261229152000_nz_triggers_from_live.sql` | كل واحد اتجرب بسلوكه |
| ٨ `_money_impl_*` + ٩ wrappers | `20261229161000_money_impl_from_live.sql` | بناء ٣٣٩/٣٣٩ · ١٤ من ١٦ متطابقين قبل/بعد |
| سجل الأطوار | `20261229160000_migration_apply_phase.sql` | append-only |
| مسار الدفع اللي بيسجّل نفسه | `scripts/deploy/apply_files.sh` + `bootstrap_log.sql` | ٣٣٩/٣٣٩ · before=339 after=339 · فشل حقيقي وقع عند الملف ٢٧٣ ساب `before` بدون `after` · قتل `kill -9` في نص ملف ساب `before` بس |

## الترتيب المتفق عليه (ما تتغيّرش)

1. **الـ٢٤ دالة الباقية** من الـ٣٢.
2. **الـ١٤ تريجر** (فيهم حارس الدفعة وحركة الخزنة و`zz_doc_number_supplier_payments`).
3. **الـ٢ views**: `money_gate_unguarded` · `v_invoice_totals_exceptions`.
4. **الأعمدة والسياسات** — الأكبر، وبعدهم.

بعد كل مجموعة: **بناء + مقارنة + رقم**. مش تجميع في الآخر.

## القواعد التلاتة

1. **نسخ من الكتالوج الحيّ بالحرف** (`pg_get_functiondef` / `pg_get_triggerdef` / `pg_get_viewdef`) مع حارس md5 جوّه الملف. مفيش إعادة كتابة بالإيد.
2. **صفر تغيير في السلوك.** بننقل اللي شغال زي ما هو، حتى لو فيه عيب. الإصلاح خطوة منفصلة بدليلها.
3. **العيوب تتنقل زي ما هي.** لو صلّحت وإنت بتنقل، مش هتعرف الفرق جه من النقل ولا من الإصلاح.

## الاستثناء الوحيد

`zz_doc_number_supplier_payments`: التريجر يتنقل **والـdefault بتاع `PAY-` يتشال**، عشان التريجر يمسك فعلًا.
السبب: `assign_doc_number` بيستولي على القيم اللي بتطابق الprefix بتاعه (`SPAY-…`)، والـdefault بيطلع `PAY-…` فمش بيطابق، فالتريجر ساكت. **تريجر من غير شيل الـdefault = كود ميت.** ده الاستثناء الوحيد لقاعدة «صفر تغيير»، ولازم يتوثّق في الكوميت.

## شرط الخروج

**بناء نظيف من الملفات، ومقارنة كائن بكائن بالشغّالة: صفر فرق في الدوال · التريجرات · الـviews · الأعمدة · السياسات.**
أي فرق فاضل: **مسمّى، ومفسّر، ومقبول بقرار مكتوب.** «قريب كفاية» مش موجود.

## الأرقام المقاسة (البصمة)

الطريقة: بصمة md5 لكل كائن من تعريفه في الكتالوج، متجمّعة في hash واحد لكل نوع، الحيّة × البناء النظيف.
الـenum طابق بالحرف (٧٣ = ٧٣ ونفس الـhash) — ده إثبات إن الأداة مش بتولّد فروق وهمية.

| النوع | الحيّة | البناء |
|---|---|---|
| function | ٣٢٧ | ٣٢٠ |
| trigger | ٣٢٠ | ٤٣٢ |
| policy | ٨٣١ | ٨٤٥ |
| column | ١٥٣٠ | ١٥٤٢ |
| index | ٤٠٥ | ٤٠٨ |
| constraint | ٤٦١ | ٤٦٥ |
| table | ١٣٦ | ١٣٧ |
| view | ١٢ | ١٠ |
| sequence | ١٤ | ١٣ |
| enum | ٧٣ | ٧٣ |

**التريجرات +١١٢ على البناء، بأسبابها:**
- **٨٥** `trg_tenant_write_guard` — من H01 (`20261228210000`) اللي ما اتدفعش للشغّالة (الدالة نفسها مش موجودة هناك).
- **٢٩** `trg_set_tenant_id` — تريجر تاني على نفس دالة `set_tenant_id_default` على ٢٩ جدول (كل insert بيشغّل الدالة مرتين). سبب اختفائهم من الشغّالة غير مثبت، وغير مؤثر على الإصلاح.
- **٩** append-only على `posting_policy_activation` و`repair_log` و`repair_metrics_snapshot` — الشغّالة عندها الجداول بدون حُرّاسها.
- **٣** مفردة: `trg_platform_admin_not_member` · `trg_user_tenants_single_company` · `tenant_appearance_touch`.
- **مقابلها ١٤ على الشغّالة ومش في البناء:** حارس الدفعة، حركة الخزنة، حارس حالة المصروف من العميل، `zz_doc_number_supplier_payments`، append-only لـ`activity_logs` و`audit_trail`، وتدقيق المنصة.

## الدوال الغايبة: ٣٢ (مقاسة على البناء، مش على نص الملفات)

الـ٨ `_money_impl_*` اتنقلوا. **الباقي ٢٤:**
`activity_logs_append_only` · `activity_logs_identifying_keys` · `activity_logs_redact` · `activity_logs_redact_row` · `activity_logs_retention_allowed` · `activity_logs_secret_keys` · `activity_logs_sensitive_keys` · `audit_masked_keys` · `audit_platform_admins_changes` · `audit_redact_row` · `audit_sensitive_keys` · `audit_trail_append_only` · `audit_trail_redact` · `backfill_activity_logs_redaction` · `block_client_expense_status_change` · `force_client_expense_pending` · `guard_payment_customer_matches_invoice` · `posting_map_health` · `purge_old_activity_logs` · `purge_orphan_activity_logs` · `repair_metrics` · `run_activity_logs_retention` · `settle_invoices_atomic` · `sync_payment_cash_movement`

ملاحظة: قايمة الوكيل التاني قالت ٥٨. **٢٦ منهم موجودين فعلًا في البناء** — طريقته بتقرا نص الملفات، و١٤ ملف بيبنوا كائنات بـ`EXECUTE format` فمش شايفهم. الرقم الصح ٣٢، ومصدره البناء.

## عيوب مسجّلة، مش إصلاحي

- **`_money_impl_get_supplier_chart_data`** بيشاور على `poi.purchase_order_id`، و`purchase_order_items` عمودها `order_id`. **على الشغّالة نفسها** (اتأكدت: العمود مش موجود هناك برضه).
- **`_money_impl_get_supplier_statement`** بيرمي «مكتمل» جوّه `document_status`، والـenum قيمه إنجليزي. **على الشغّالة نفسها** (اتأكدت: العمود `document_status` هناك برضه).
  الدليل من النص ونوع العمود. **النداء المباشر على الشغّالة مرفوض بصلاحية (42501)**، فمفيش نداء ناجح يثبت أو ينفي.
- **`migration_log` على الشغّالة: صفّين لـ٣٢٤ ملف.** الدفع للإنتاج مش مسجّل. اللي بيحل ده مسار الدفع (`apply_files.sh`)، مش ميجريشن.

## حاجات مفتوحة للقرار

- **`migration_log` فيه ٤ صفوف زيادة عن عدد الملفات** (٣٤٣ لـ٣٣٩): ٤ ميجريشنز بتكتب ملاحظة عن ملف تاني. القرار: تفضل.
- **`trg_set_tenant_id`**: سبب اختفائه من الشغّالة غير مثبت. الإصلاح واحد في الحالتين (توحيد في الريبو)، فمش مستحق بحث.

## الوظائف المجدولة (فرق حقيقي، مش تفصيلة)

على الشغّالة ٤ وظائف مجدولة شغالة، ومش في أي ملف:

| الوظيفة | كل |
|---|---|
| `refresh_mv_dashboard_counts()` | ٥ دقايق |
| `ops_check()` | ١٥ دقيقة |
| `refresh_enterprise_mvs()` | ساعة (الدقيقة ٧) |
| `nz_dispatch_events(50)` | ٥ دقايق |

**وجدول `cron.job` نفسه مش في الملفات.** يعني بناء من الملفات مش هيكون فيه أي وظيفة مجدولة — النظام الجديد مش هيعمل أي حاجة دورية: لا تحديث materialized views، ولا فحص تشغيلي، ولا توزيع أحداث.

وبعدهم: **`nazra_retention` + الأربع دوال بتاعته** — مبنية وواقفة (مش مجدولة)، لكن موجودة على الشغّالة ومش في الملفات.

**مكانهم في الترتيب: مجموعة خامسة بعد الأعمدة والسياسات.** لسه ما اتقاسوش بالبصمة (جدول `cron.job` في schema `cron`، خارج نطاق المقارنة الحالية اللي على `public` و`private`).
