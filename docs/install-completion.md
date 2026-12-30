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

## بند حرج: الحالة المعروفة الصح للصلاحيات مستنتجة، مش مكتوبة

`20261204074000_role_section_baseline.sql` بتبني `role_section_baseline` بـ
`select distinct ... from pg_policies` — يعني القايمة **مشتقة من نص سياسات RLS**، مش مكتوبة صريحة.

**النتيجة المقاسة:** على PostgreSQL **16.2** البناء بيطلع **٤٦ صف** (accountant=6 · admin=22 · hr=2 · sales=9 · warehouse=7) وصف `(accountant, invoices, view)` موجود، فـ`20261216151000_invoice_money_rpc_gate` بيعدّي.
على PostgreSQL **17.12** (بيئة الـCI) نفس الملفات بتطلع بازلاين ناقص، والميجريشن بيسقط بـ`BASELINE_MISSING` عند `(accountant, invoices, view)`.

**الحدّة: حرجة.** ده مش اختلاف في الشكل، ده اختلاف في **مين مسموح له يشوف إيه** — ونفس الملفات بتطلّع نظامين مختلفين حسب إصدار القاعدة.

**القرار المتفق عليه:** القايمة تتكتب **صريحة**، والاستنتاج يفضل أداة تستخدم مرة واحدة لتوليد الملف، والملف بعد كده هو المرجع ويتراجع زي أي كود.

**الحالة: مسجّل، مش منفّذ.** التنفيذ بعد إكمال الحقن.

## البناء المرجعي

**البناء المرجعي بيستخدم ملف بيئة الريبو: `scripts/deploy/local_supabase_env.sql`. مش أي ملف بيئة تاني.**

```
createdb <db>
psql -d <db> -f scripts/deploy/local_supabase_env.sql
./scripts/deploy/apply_files.sh <db> supabase/migrations copy
```

الملف المؤقت `/workspace/build/env.sql` اللي كان بيستخدم قبل كده **اتغيّر اسمه** إلى `env.shim.NOT-REPO.sql`، عشان أي بناء بيستخدمه يبان إنه مش بناء مرجعي. الأرقام اللي بتتقارن بالـCI لازم تطلع من البيئة دي بالذات.

الفرق بين الاتنين مش شكلي: البازلاين مستنتج من نص السياسات (شوف البند فوق)، فأي فرق في البيئة بيغيّر صلاحيات.

**والـCI بيثبت بناء الملفات، مش تنفيذ الوظائف المجدولة.** الصورة اللي بيبني عليها فيها `pg_cron`، فالسطر `create extension pg_cron` بينجح، لكن محدش بيشغّل ساعة الجدولة. يعني بناء أخضر = «الملفات بتطبّق»، مش «الوظيفة بتتنفّذ». إثبات التنفيذ محتاج مرة واحدة على قاعدة حقيقية: الوظيفة تتجدول، نستنى دورة، ونتأكد إنها اشتغلت.

## تصنيف `posting_map_health`: عيب مقابل قرار

`posting_map_health` بترجّع كل حاجة مش متظبطة في تصنيف واحد. ده غلط في الاتجاهين: العيب الحقيقي بيتخفي وسط السلوك المقصود، والسلوك المقصود بيتصلّح بالغلط عشان «الأداة بتقول عيب». استثناء مخفي في الكود = عيب بيتقفل بعيب تاني.

التصنيف بقى من **سجل**، مش من كود:

| التصنيف | معناه | بيعمل إيه |
|---|---|---|
| `DEFECT` | مفيش له تفسير | بيوقف — `posting_map_health_gate` بيرمي exception |
| `PENDING_DECISION` | سلوك مقصود ومسجّل، ومعاه مرجع القرار | بيتطبع وبيتسجل، مش بيوقف |

**الجدول:** `posting_map_decision_register` — صف واحد بيغطي مشكلة واحدة (`problem`) على مفتاح واحد (`posting_key`) بالظبط. مش بيغطي مشكلة تانية على نفس المفتاح، ولا نفس المشكلة على مفتاح تاني. الصف المقفول (`status='resolved'`) بيرجّع المشكلة `DEFECT` تاني. RLS مفعّل بدون سياسات: القراءة والكتابة للـ`service_role` بس.

**الدوال:**
- `posting_map_health` — زي ما هي على لايف، متلمستش.
- `posting_map_health_classified(_tenant_id)` → `(severity, problem, posting_key, detail, decision_ref)`.
- `posting_map_health_gate(_tenant_id)` — بترمي exception لو فيه أي `DEFECT`، وبترجّع الباقي لو نضيفة.

**المسجّل دلوقتي:** صف واحد — `DUPLICATE_ACCOUNT` على `REVENUE+SALES_RETURNS`، مرجعه `NAZRA-DEC-236B`. الحسابين على 4100 Sales Revenue. القرار النهائي عند محمد، والصف مفتوح و`decided_by` فاضي لحد ما يرد.

**القياس على بناء من الصفر (`348/348 · FAILED=none`):**
- المستأجر النضيف: `PENDING_DECISION | DUPLICATE_ACCOUNT | REVENUE+SALES_RETURNS | NAZRA-DEC-236B`، والـgate بتمر.
- بعد حذف تخطيط `VAT_PAYABLE` (عيب حقيقي) مع القرار المسجّل موجود: الاتنين ظهروا بتصنيفين صح، والـgate رمى على `MISSING_KEY:VAT_PAYABLE` بس.
- إغلاق صف السجل: المشكلة رجعت `DEFECT` والـgate رمى.
- صف قرار على مفتاح تاني: ماغطاش المشكلة، وماخلقش finding وهمي.

## تريجرات الدفعات: موجودين على لايف، مش موجودين في الملفات

| التريجر | التوقيت | الجدول |
|---|---|---|
| `trg_guard_payment_customer_matches_invoice` | BEFORE INSERT OR UPDATE | `payments` |
| `trg_sync_payment_cash_movement` | AFTER INSERT OR DELETE | `payments` |

الدالتين كانوا اتنقلوا في `20261229172000` بس محدش ركّب عليهم تريجر. موجودين ومش موصولين = الحماية مكتوبة ومش شغالة.

**والفهرس كان ناقص كمان، وده اللي بيكشفه التريجر مش بيكفيه.** `sync_payment_cash_movement` بتكتب بـ`ON CONFLICT (reference_type, reference_id) WHERE reference_type='payment'`، والـON CONFLICT محتاج فهرس فريد مطابق. الفهرس ده موجود على لايف باسم `uq_cash_tx_payment_ref` ومش موجود في الملفات. من غيره التريجر بيفشل وقت التشغيل:

```
ERROR: there is no unique or exclusion constraint matching the ON CONFLICT specification
```

يعني **أي دفعة نقدية بتترفض**. الفهرس في `20261229180000` قبل التريجرات.

### القياس (`349/349 · FAILED=none`)

| # | الاختبار | النتيجة |
|---|---|---|
| A | إدخال دفعة بعميل مختلف عن عميل الفاتورة | مرفوض `INVOICE_CUSTOMER_MISMATCH` |
| B | تعديل دفعة لعميل مختلف | مرفوض `INVOICE_CUSTOMER_MISMATCH` |
| C | دفعة نقدية على صندوق → حركة خزنة | حركة واحدة بـ7.50 بالظبط |
| C2 | حركة تانية لنفس الدفعة | مرفوضة `uq_cash_tx_payment_ref` |
| D | دفعة `bank_transfer` | صفر حركات |
| E | حذف الدفعة النقدية | الحركة اتمسحت معاها |

### مش موجود على لايف أصلًا — بند منفصل

`client_expenses` مفيهاش **ولا تريجر** على لايف (`0`)، والدالتين `block_client_expense_status_change` و`force_client_expense_pending` موجودين ومش موصولين. مش عيب تثبيت: العيب موجود في الإنتاج نفسه. **مش وصلتهم في البناء** لأن كده البناء هيبقى أشد من لايف، وده تغيير سلوك محتاج قرار. مسجّل كبند منفصل.

## قاعدة: نقل دالة حماية مش نقل حماية

**أي دالة حماية بتتنقل من لايف، لازم يتسجل معاها تلاتة. من غير التلاتة، التنقل مش محسوب:**

1. **التريجر اللي بيركّبها** — بالاسم والتوقيت والجدول.
2. **الفهرس اللي بتعتمد عليه** — لو بتكتب بـ`ON CONFLICT`، الفهرس الفريد المطابق.
3. **الاختبار اللي بيثبت إنها شغالة** — نداء حقيقي بيرفض اللي المفروض يرفضه، مش مجرد وجود الدالة.

الدالة موجودة ومش موصولة = صفر. والفهرس الناقص = الدالة بتفشل وقت التشغيل، والخطأ بيبان عند أول دفعة حقيقية مش عند البناء.

## `expenses`: ثقب على أي قاعدة مبنية من الملفات

**الاسم `expenses` مش `client_expenses`.** التريجرين اللي بيقفلوا تغيير الحالة موجودين على لايف ومش موجودين في الملفات:

| التريجر | التوقيت | الدالة |
|---|---|---|
| `trg_block_client_expense_status` | BEFORE UPDATE | `block_client_expense_status_change()` |
| `trg_force_client_expense_pending` | BEFORE INSERT | `force_client_expense_pending()` |

**المسار بالاسم:** `authenticated` عنده GRANT على عمود `status`، وسياسة `Tenant users can update expenses` بتسمح بتعديل أي صف في نفس الشركة لأي حد عنده `check_section_permission(uid,'expenses','edit')`. مفيش حاجة تانية في الطريق. النتيجة على بناء من غير التريجرين:

```
UPDATE 1     -- status: pending -> approved
INSERT 0 1   -- status=approved, approved_by = نفس المستخدم
```

يعني عميل عادي بيعتمد مصروفه بنفسه. **ده ثقب إنتاجي على أي تثبيت جديد، مش حماية ناقصة في العمق** — لأن المسار كامل ومفتوح، والتريجر هو الحارس الوحيد.

### القياس على بناء من الصفر (`351/351 · FAILED=none`)

| # | المحاولة | النتيجة |
|---|---|---|
| 1 | `authenticated` + `expenses:edit` يعمل UPDATE للحالة | مرفوض `EXPENSE_STATUS_CLIENT_FORBIDDEN` |
| 2 | `authenticated` يدخل مصروف `status='approved'` و`approved_by` نفسه | الصف بيتحفظ `pending` و`approved_by` فاضي |
| 3 | مسار `SECURITY DEFINER` (postgres) يعتمد | `UPDATE 1` عادي |

## الفيوبن اللي كانوا ناقصين

| الفيو | بتعمل إيه |
|---|---|
| `money_gate_unguarded` | بتصنّف كل دالة `get_*` مالية: `gated` / `platform` / `UNGUARDED` |
| `v_invoice_totals_exceptions` | الفواتير اللي مجموع بنودها أو إجماليها مش متساوي |

التعريفين من `pg_get_viewdef` على لايف حرفيًا.

**نتيجة `money_gate_unguarded` على البناء:** `UNGUARDED` = `get_customer_balance_discrepancies`, `get_user_limits`. مسجلين كبند منفصل، مش من نطاق التثبيت.

**نتيجة `v_invoice_totals_exceptions` على البناء:** صف واحد — فاتورة الـrehearsal نفسها (`subtotal=100`, مفيش بنود, `lines_sum=0`). الفيو شغالة؛ الصف عيب في بيانات الاختبار مش في الفيو.

## ١٥ سياسة موجودة على لايف ومش موجودة في الملفات

**منهم اتنين حرّاس على مسار الفلوس:**

| الجدول | السياسة | النوع |
|---|---|---|
| `payments` | `zzz_no_direct_payment_insert` | RESTRICTIVE INSERT · `with check (false)` |
| `cash_transactions` | `zzz_no_direct_cash_tx_insert` | RESTRICTIVE INSERT · `with check (false)` |

**المسار بالاسم:** مستخدم عادي عنده `payments:create` (سياسة `Tenant users can create payments` بتسمح) بيدخل صف في `payments` مباشرة عبر PostgREST. التريجرات بتسمح لو الفاتورة معتمدة، والصف بياخد رقم مستند، والفاتورة بتتحول لمدفوعة. مقيس على بناء من غير الحرّاس:

```
INSERT 0 1   -- PAY-2026-00003, amount=1, status=active, invoice_id موجود
```

بعد إضافة الحرّاس: `new row violates row-level security policy "zzz_no_direct_payment_insert"`، ونفس الحالة على `cash_transactions`.

**الباقي ١٣ سياسة** SELECT/INSERT/UPDATE على `custom_roles`, `document_posting_log`, `expense_categories`, `product_categories`, `quotes`, `role_field_permissions`, `role_section_permissions`, `tenants` (٤), `user_tenants`, `warehouses`.

بعد الإضافة: **مفيش سياسة على لايف ناقصة في البناء** على الـ١٤ جدول.

### الاتجاه التاني: ٢٨ سياسة في البناء ومش على لايف — **تفضل زي ما هي (قرار)**

`custom_roles_tenant_restrict_select`, `tenant_read`, `dpl_no_client_*`, `document_posting_log_tenant_restrict_*`, `quotes_tenant_restrict_select`, `rpi_read_tenant`, `posting_map_read_tenant`, … إلخ.

دي جاية من ميجريشنات في الريبو لايف ماخدها. **البناء أشد من لايف فيها.**

**القرار: تفضل في البناء.** الاتجاهين مش متساويين:

| الحالة | الحكم |
|---|---|
| في البناء ومش على لايف | **الريبو سابق لايف.** الملفات بتقول اللي المفروض يكون. تتسجل وتنفّذ على لايف لما الدفعة تروح بمراجعة الشريك. |
| على لايف ومش في البناء | **عيب تثبيت.** بيتقفل في البناء. |

**وقاعدة:** مفيش تظبيط بيخلّي البناء يطابق لايف لو لايف أضعف. المطابقة مش هدف؛ الأمان هو الهدف. لو لايف أضعف، لايف هو اللي بيتحرك.

## أعمدة: `tenant_id` — البناء فيه default وNOT NULL، لايف لأ

| الفرق | عدد الجداول |
|---|---|
| لايف `NULL` بدون default → البناء `NOT NULL DEFAULT get_current_tenant()` | ٢١ |
| الاتنين `NOT NULL`، والبناء زوّد default | ٦ |
| الاتنين `NULL`، والبناء زوّد default | ٢ |

يعني ٢٩ جدول في البناء عندهم `DEFAULT get_current_tenant()` مش موجود على لايف. **القرار: تفضل في البناء** — الريبو سابق لايف، والاتجاه صح.

**جدولين مختلفين:**
- `tenant_appearance` (٢٤ عمود) في البناء ومش على لايف → **يفضل** (الريبو سابق لايف).
- `_backfill_20261205_sales_role` على لايف ومش في البناء → **مش ميجريشن**. ده جدول دفعة واحدة اتساب. **التوصية: يتشال بعد مراجعة الشريك**، مش إنه يتنقل للبناء.

## الوظائف المجدولة

لايف فيه ٤ وظائف `pg_cron`، والبناء كان فيه ٣:

| الوظيفة | الجدول | الأمر |
|---|---|---|
| `dispatch-domain-events` | `*/5 * * * *` | `select public.nz_dispatch_events(50)` |
| `ops_check` | `*/15 * * * *` | `select public.ops_check()` |
| `refresh-enterprise-mvs` | `7 * * * *` | `select public.refresh_enterprise_mvs()` |
| `refresh-mv-dashboard-counts` | `*/5 * * * *` | ` SELECT public.refresh_mv_dashboard_counts();` |

**الناقص هو موزّع الأحداث.** الدالة `nz_dispatch_events` كانت متنقلة في البناء بس محدش بيشغّلها، فالأحداث بتتكدس ومحدش بيوزّعها — نفس صنف «موجود ومش موصول». بعد الجدولة: `{"processed": 3, "failed": 0}` على ٣ أحداث في البناء.

لو `pg_cron` مش مثبت، الميجريشن بيطلع `warning` صريح بدل ما يسكت.

### `nazra_retention`

**مفيش أي كائن بالاسم ده على لايف** — لا دالة ولا وظيفة مجدولة ولا جدول. اللي موجود هو `activity_logs_retention_allowed()` و`run_activity_logs_retention(p_tenant uuid, p_retention_days integer, p_batch integer)`، والاتنين في البناء. يعني البند مغطّى، والاسم مختلف.

## `purge_old_activity_logs` — مسار المستأجر

اتقاس على بناء من الصفر: ٥ صفوف عمرها ٤٠٠ يوم + ٥ صفوف عمرها يومين، للمستأجر نفسه.

```
run_activity_logs_retention(tenant, 90, 1000)
-> {"guard": "enabled", "tenant_rows_deleted": 5, "orphan_rows_deleted": 0}
after: old=0 new=5
```

المسارين مقيسين دلوقتي: المستأجر (فوق) والصفوف اليتيمة (قبل كده).

## سطر لكل حارس: بيحمي إيه

اسم الكائن مش بيقول دوره، والاسم اللي بيبدأ بـ`zzz_` أو `trg_` مش بيقول هو الحارس الوحيد على إيه. كل حارس في الملف ده لازم يتكتب جنبه سطر واحد بالدور:

| الحارس | بيحمي إيه |
|---|---|
| `zzz_no_direct_payment_insert` | يمنع أي مستخدم `authenticated` من إدخال صف في `payments` مباشرة — يعني مفيش دفعة تتعمل من غير المسار اللي بيعمل القيد والحركة. `with check (false)` = الباب مقفول خالص، والمفتاح مسار `SECURITY DEFINER` بس. **أي حد يوسّع مسار الإدخال هيكسرها من غير ما يعرف إنها كانت شغالة.** |
| `zzz_no_direct_cash_tx_insert` | نفس الحالة على `cash_transactions`: مفيش حركة خزنة تتعمل من برّه، عشان الرصيد يفضل متساوي مع الحركات. |
| `trg_block_client_expense_status` | يمنع العميل من تغيير حالة مصروفه (pending→approved) أو كتابة `approved_by`/`rejection_reason`. |
| `trg_force_client_expense_pending` | أي مصروف يدخله عميل بيتحفظ `pending` مهما بعت — يمنع الاعتماد الذاتي من أول إدخال. |
| `trg_guard_payment_customer_matches_invoice` | الدفعة لازم تكون بنفس عميل الفاتورة — يمنع تحصيل فاتورة حد على حساب حد. |
| `trg_sync_payment_cash_movement` | أي دفعة نقدية لازم يبقى معاها حركة خزنة، والحركة بتتمسح مع الدفعة. |
| `uq_cash_tx_payment_ref` | حركة واحدة بس لكل دفعة — يمنع مضاعفة الرصيد لو المصدر كتب مرتين. |

## فحص الوصلات — `scripts/deploy/check_links.sql`

الصنف اللي اتكرر تلات مرات في يوم واحد، وكل مرة بشكل مختلف:

| الشكل | إيه اللي بيحصل |
|---|---|
| دالة حماية متنقلة ومفيش تريجر بيركّبها | الحماية مكتوبة ومش شغالة |
| دالة بتكتب بـ`ON CONFLICT` والفهرس مش موجود | بتفشل وقت التشغيل، مش وقت البناء |
| دالة موزّع ومفيش وظيفة مجدولة بتنادي عليها | الأحداث بتتكدس ومحدش بيدري |

**الفحص التلاتة في ملف واحد، على قاعدة مبنية من الملفات:**

1. **كل دالة `RETURNS trigger` لازم فيه تريجر بيركّبها** — من `pg_proc.prorettype`، مش من قايمة أسماء.
2. **كل `ON CONFLICT` بعمود مستهدف لازم يقابله فهرس فريد بيغطي نفس الأعمدة** — المطابقة على نص تعريف الفهرس عشان الأعمدة التعبيرية زي `COALESCE(variant_id,...)`.
3. **كل وظيفة في `cron.job` لازم تنادي دالة موجودة.**

كل صف في التقرير = وصلة ناقصة، والبوابة بترمي `exception`. **الاستثناءات بتتكتب صريحة في `_links.known` بالاسم والسبب**، مش بتتسكت في الكود — استثناء مخفي = عيب بيتقفل بعيب تاني.

**القياس على البناء (`354/354 · FAILED=none`):** صفر وصلات ناقصة، واستثناء معلن واحد:

| الوصلة | السبب |
|---|---|
| `auto_assign_default_tenant` | دالة trigger مفيش تريجر بيركّبها — **كود ميت على لايف كمان**. مش عيب تثبيت؛ بند منفصل. |

**التشغيل:**
```
psql -d <db> -f scripts/deploy/check_links.sql
```

## آخر تريجرين على لايف

بعدهم **مفيش ولا تريجر على لايف ناقص في البناء** (لايف ٣٢٠، البناء ٤٥٢).

| التريجر | بيحمي/بيعمل إيه |
|---|---|
| `platform_admins.trg_audit_platform_admins` | أي إضافة أو شيل أو تعديل في `platform_admins` بتتسجل في سجل التدقيق — من غيره حد بياخد أدمن منصة ومفيش أثر مين عملها. |
| `supplier_payments.zz_doc_number_supplier_payments` | بيرقّم دفعات الموردين. التعريف من لايف حرفيًا: نداء بمعاملين `('SPAY','payment_number')`. |

**الـ١١٢ تريجر الزيادة في البناء** متسجلين كسؤال مفتوح بالعدد، مش بالتصنيف: القايمة بالأسماء لسه جاية من الوكيل المستقل. القاعدة: تريجر في البناء ومش على لايف = الريبو سابق لايف، **إلا لو بيمنع كتابة غلط على جدول فلوس أو صلاحيات — ساعتها بيتسجل حتى لو الريبو سابق، لأن لايف هي اللي محتاجة تتحرك.**

## 236ب — مرتجعات المبيعات حساب لوحده (`SALES_RETURNS → 4120`)

**القرار (محمد، «أعمل الصح»):** المرتجع بيتخصم من حسابه، مش من حساب الإيراد.

**إيه اللي كان:** الحساب 4120 «مرتجع مبيعات» موجود في الدليل، بس مفتاح `SALES_RETURNS` في `posting_account_map` كان بيشاور على `4100` (إيرادات المبيعات). فكل مرتجع بيتخصم من نفس حساب الإيراد.

**التنفيذ:**
1. `private.seed_tenant_chart`: `SALES_RETURNS → 4120`، و**4120 بيتزرع قبل الخريطة جوه نفس الدالة** — لو بعده الـjoin مش هيلاقيه والخريطة تطلع ناقصة.
2. المستأجرين الموجودين: 4120 يتزرع لو ناقص، والخريطة تتحول لـ4120.
3. صف القرار `NAZRA-DEC-236B` اتقفل: `decided_by='محمد'`، `decided_at`، ونص القرار. **القفل هو الحالة اللي بترجّعه**: لو التكرار رجع، `posting_map_health` بترجّع `DEFECT` والـgate بترمي.

**القياس على بناء من الصفر (`355/355 · FAILED=none`):**

| الحالة | النتيجة |
|---|---|
| مستأجر جديد بعد الزرع | `ZERO FINDINGS` · `SALES_RETURNS → 4120` · `REVENUE → 4100` · الـgate بتمر (٠ صف) |
| صف السجل | `resolved · محمد · 2026-12-29` |
| رجّعت الخريطة لـ4100 | `DEFECT | DUPLICATE_ACCOUNT` والـgate رمت `DUPLICATE_ACCOUNT:REVENUE+SALES_RETURNS` |

**مش مقيس لسه:** قيد فاتورة مرتجع فعلية (مدين 4120 مش 4100) — محتاج فاتورة مرتجع في الـrehearsal. **والقيد التصحيحي للمرتجعات المرحّلة قبل القرار:** ميجريشن منفصلة، لأنه بيكتب قيود على بيانات قائمة ومحتاج قياس على بيانات حقيقية الأول. الأصل بيفضل مكانه، والتصحيح جنبه، ومين عمل إيه بيبان.

## `SPAY`: الـdefault كان بيغطّي على التريجر

**الحكم:** التريجر صح، الـdefault هو الغلط.

`zz_doc_number_supplier_payments` مركّب على `supplier_payments` بينادي `assign_doc_number('SPAY','payment_number')`. والعمود `payment_number` عليه `DEFAULT 'PAY-' || to_char(now(),'YYYYMMDD') || '-' || lpad(nextval('payment_seq'),4,'0')`.

**الـdefault بيكسب دايمًا:** التريجر بيقرأ القيمة اللي الـdefault حطّها، يشوفها مش مطابقة لشكل `^SPAY-`، ويسيبها. التريجر شغال ومش بيعمل حاجة — **أسوأ من غيابه، لأنه بيوهم إن فيه حماية.**

**الإصلاح:** الـdefault اتشال، التريجر فضل.

**القياس على البناء (`356/356 · FAILED=none`):**

| المستند | الرقم |
|---|---|
| دفعة مورد | `SPAY-2026-00001` |
| دفعة عميل في نفس اللحظة | `PAY-2026-00002` |

**آمن:** `supplier_payments` فاضية على لايف (صفر صفوف)، فمفيش رقم قديم بيتأثر. **لايف متلمستش** — الميجريشن في الريبو وتتنفّذ مع الدفعة بعد مراجعة الشريك.

## فحص الوصلات: خمس فحوص، ومنهم تعارضات مش نقص

| # | الفحص |
|---|---|
| ١ | كل دالة `RETURNS trigger` ليها تريجر بيركّبها |
| ٢ | كل `ON CONFLICT` بعمود مستهدف ليه فهرس فريد بيغطيه |
| ٣ | كل وظيفة في `cron.job` بتنادي دالة موجودة |
| ٤ | عمود حالة العميل عنده `UPDATE` عليه ومفيش تريجر بيمسكه |
| ٥ | **عمود عليه `DEFAULT` بيولّد رقم، وفيه تريجر `BEFORE INSERT` بيرقّمه** |

الفحص الخامس هو اللي بيمسك صنف `SPAY`: **مش «ناقص»، ده «موجود ومتعارض مع نفسه»**. الفحص اللي بيدوّر على الناقص مش هيمسكه أبدًا.

**اتأكدت إن الفحص الخامس مش بيمرّ على الفاضي:** رجّعت الـdefault يدويًا على قاعدة البناء → البوابة رمت `1 وصلة ناقصة` وسمّت العمود والتريجر. شلته → نضيفة. **الفحص مقيس في الاتجاهين، مش بس بيمر.**

**نتيجة الفحص الرابع — ٧ جداول، محتاجة قرار (بند ٥):** `approval_records` · `dispatcher_event_executions` · `domain_events` · `payment_promises` · `pdf_export_jobs` · `restore_snapshots` · `tenant_projects` — كلها عميل عنده `UPDATE` على عمود الحالة ومفيش تريجر بيمسكها. مسجّلين صريحين في `_links.known` بسببهم، ومطبوعين في كل تشغيل.

## بند ٤: `auto_assign_default_tenant` — كود ميت

دالة `RETURNS trigger` مفيش ولا تريجر بيركّبها، **على لايف والبناء**. مش عيب تثبيت؛ كود ميت على الاتنين. مسجّلة صريحة في `_links.known` لحد ما تتشال أو تتوصل بقرار.

## قيد فاتورة المرتجع — مقيس

فاتورة مرتجع `confirmed` بمبلغ ٢٥ على مستأجر البناء، ثم `create_journal_for_credit_note`:

```
{"success": true, "journal_id": "13a49288-..."}
lines on 4100/4120:  4100 D=0.00 C=100.00 | 4120 D=25.00 C=0.00
debit 4100: before=0.00 after=0.00
debit 4120: before=0     after=25.00
```

**المدين على 4120 مش على 4100.** الـ`4100 C=100.00` هو قيد الفاتورة الأصلية، مش المرتجع — والمدين على 4100 مازادش ولا مليم بعد المرتجع.

## قاعدتان في الحكم على أي وصلة

**١. قبل ما تضيف تريجر يمنع كتابة، اسأل: الكتابة دي المفروض تكون مسموحة لأي حد؟**
لو لأ، العيب في المنح مش في غياب التريجر. التريجر بيمنع الغلط جوه صلاحية موجودة؛ لو الصلاحية نفسها غلط، التريجر بيسيب الباب مفتوح ويحط حارس على أوضة جواه.

**٢. أي بوابة جديدة، أول تشغيل ليها على حالة مخالفة متعمّدة.**
لو مارماتش، البوابة مش جاهزة، والرقم اللي بتديه مش رقم. الفحص الخامس في `check_links` عدّى على الفاضي أول مرة (كان بيقرا جسم الدالة، والعمود جاي من `TG_ARGV`)، واتصلح بعد ما جرّبته على الحالة المخالفة.

## بند ٥: سبعة جداول — عميل عنده `UPDATE` على الحالة، مصنّفين

| الجدول | النوع | الحل |
|---|---|---|
| `approval_records` | سجل اعتماد | **append-only**: صفر `UPDATE` لأي حد، التغيير بقيد جديد جنبه (زي `repair_log`) |
| `payment_promises` | وعد سداد | تغيير الحالة من جهة الشركة بس — العميل ميقفلش وعده بنفسه |
| `tenant_projects` | شغل، مش فلوس | تريجر بيمنع العميل من تغيير الحالة كفاية |
| `pdf_export_jobs` · `restore_snapshots` · `dispatcher_event_executions` · `domain_events` | تشغيل داخلي | **تضييق المنح** — العميل مالوش لازمة عنده `UPDATE` عليها أصلًا |

**مفيش واحد فيهم اتعمل لسه.** التلاتة أنواع مختلفة والحل مختلف، فمش بيتقفلوا بتريجر واحد.

## بند ٥ — اتنفذ بالتصنيف التلاتي

| الجدول | الحل | القياس كـ`authenticated` |
|---|---|---|
| `approval_records` | append-only: سحب `UPDATE/DELETE/TRUNCATE` + تريجرات على UPDATE/DELETE/TRUNCATE | `permission denied for table approval_records` |
| `payment_promises` | تريجر: تغيير الحالة من جهة الشركة بس | `PROMISE_STATUS_CLIENT_FORBIDDEN` |
| `tenant_projects` | تريجر: العميل مبيغيّرش الحالة | `PROJECT_STATUS_CLIENT_FORBIDDEN` |
| `pdf_export_jobs` · `restore_snapshots` · `dispatcher_event_executions` · `domain_events` | تضييق المنح: `SELECT` بس للعميل | `permission denied for table domain_events` |

**مسار `SECURITY DEFINER` لسه بيكتب** (`UPDATE 1` للاتنين) — الحارس بيقفل العميل مش النظام.

### الحارس اللي كان هيمرق على الفاضي

أول نسخة من تريجرين `payment_promises` و`tenant_projects` كانت `SECURITY DEFINER`. جوه دالة definer الـ`current_user` بيبقى مالك الدالة (`postgres`) مش المستدعي، فالشرط `current_user in ('authenticated','anon')` بيبقى `false` دايمًا — **التريجر مركّب وبيشتغل ومارماش حاجة: `UPDATE 1`**. اتشال `SECURITY DEFINER`، والاتنين بقوا يرفضوا.

**الدرس:** `SECURITY DEFINER` بيغيّر `current_user`. أي حارس بيفحص `current_user` مينفعش يكون definer.

## الفحص السادس: `success: true` في مسار فاشل

**الشرط:** الدالة بترجّع `'success', true` ومفيش فيها `raise exception` خالص — يعني أي فشل جوّاها بيرجع نجاح، واللي بينادي مش بيعرف إن حاجة ماحصلتش.

**النتيجة على البناء: ٩ دوال** — عيلة `create_journal_for_*` كلها (`invoice`, `payment`, `purchase_invoice`, `supplier_payment`, `goods_receipt`, `delivery_note`), و`reverse_journal_for_credit_note`, `reverse_stock_for_credit_note`, `nz_dispatch_events`.

كلهم **بند قديم في السجل**، مش عيب تثبيت. مسجّلين صريحين في `_links.known` بسببهم. **متصلحوش** لأن تصليحهم تغيير مسار خطأ على مسار فلوس — محتاج قرار وإصلاح منفصل.

## التسعة: مين بينادي ومين بيقرا الرد

**الفحص السادس لقي ٩ دوال بترجّع `success:true` ومفيش فيها `raise`. القياس على المستدعين بيقسّمهم تلاتة مختلفة تمامًا:**

| الدالة | مين بيناديها | المستدعي بيقرا الرد؟ | الحكم |
|---|---|---|---|
| `record_supplier_payment` | `create_journal_for_supplier_payment` | **لأ** — `PERFORM` والتعليق بيقول «Never blocks the payment» | **حرج: دفعة مورد بتتسجل من غير قيد** |
| `cancel_credit_note` | `reverse_journal_for_credit_note` | بيمسك الاستثناء في `v_journal_result`، **ثم بيكمّل ويحوّل الحالة لـ`cancelled` ويرجّع `success:true`** | **حرج: إلغاء مرتجع من غير عكس قيده** |
| `confirm_credit_note` | `reverse_stock_for_credit_note` + `create_journal_for_credit_note` | بيحوّل لـ`confirmed` الأول، بيمسك الاتنين، **ويرجّع `success:true`** | **حرج: تأكيد مرتجع من غير عكس مخزون ولا قيد** |
| `post_goods_receipt` | `create_journal_for_goods_receipt` | أيوه — `RAISE` جوّه البلوك، و`EXCEPTION WHEN OTHERS` بيرجّع **`success:false`** مع سبب | سليم |
| `post_delivery_note` | `create_journal_for_delivery_note` | نفس النمط | سليم |
| `post_purchase_invoice` | `create_journal_for_purchase_invoice` | `RAISE EXCEPTION 'JOURNAL_FAILED'` | سليم |
| `nz_dispatch_events` | الكرون | بيقرا `->>'success'` وبيسجّل الحدث `failed` | سليم |

**`post_goods_receipt` مش من الصنف الحرج.** الـ`RAISE` جوّه بلوك بيمسك كل حاجة، بس الـhandler بيرجّع `success:false` مع السبب قبل ما يعمل `RAISE` لأي حاجة تانية. يعني الفشل بيوصل للمستدعي.

**التلاتة الحرجة بس هما اللي يتصلحوا.** الإصلاح واحد للثلاثة: `success:false` مع سبب، و`raise` لما الفشل بيسيب البيانات غلط — يعني `record_supplier_payment` ميتنفّذش من غير قيد، و`cancel_credit_note`/`confirm_credit_note` ميتحوّلوش لحالة نهائية قبل ما القيد والمخزون ينجحوا.

## الفحص اللي بيقيس حاجة مش هي اللي بتتغير

في القيد التصحيحي، أول نسخة من الفحص بعد التنفيذ كانت بتقارن `sum(debit_amount)` على 4100. والقيد التصحيحي **بيداين** 4100 — فمجموع المدين ما بيتغيرش. النتيجة: الفحص كان هيمرق على تصحيح غلط، ويرمي على تصحيح صح.

اللي أنقذ الموقف إن سكريبت الرجوع كان موجود: الفحص رمى، والـrollback رجّع كل حاجة، ومفيش صف اتكتب.

**القاعدة:** الفحص اللي بيقيس حاجة مش هي اللي بتتغير بيمرق على الفاضي. **وكل فحص يتجرّب على الحالة اللي المفروض يرفضها، مش بس على الحالة اللي المفروض يقبلها.**

الفحص بقى يقارن الرصيد الصافي `debit - credit`. والقياس بقى:

| الحالة | 4100 (صافي) | 4120 (صافي) | مدين/دائن |
|---|---|---|---|
| قبل | 2231.00 | 0 | — |
| بعد التصحيح | -100.00 | 2331.00 | 4822.00 / 4822.00 |
| بعد الرجوع | 2231.00 | 0 | — |

`cn=21 corr=1 rev=1` — القيود الأصلية ما اتلمستش في الحالتين.

## الـ١٢: أولويات ١–٤ اتنفذت

### ١. `has_role(uuid, app_role, uuid)` — فيتشر مكسور
التلاتية مكانتش في البناء، و`create_invite` و`revoke_invite` و`activity_logs_retention_allowed` بينادوها. أضفتها من لايف بالحرف.

### ٢. `_has_posted_journal` — حارس أضعف
لايف: تلاتية بمعامل شركة افتراضي `NULL`، والشرط `tenant_id = COALESCE(_tenant_id, get_current_tenant())`.
البناء: نسخة بمعاملين بتقارن بـ`get_current_tenant()` بس — يعني حارس الدفعة المرحّلة بيشوف الشركة الحالية مش شركة الصف.

**الـdrop كان لازم:** لو سبنا الاتنين، أي نداء بمعاملين يبقى غامض والعشرة اللي بينادوها هيفشلوا. التلاتية بالـdefault بتخدم الاتنين. و`prevent_posted_payment_mutation` اتنقل من لايف بالحرف (بتمرق الشركة صريح).

**القياس:** تعديل مبلغ دفعة مرحّلة → `23514: لا يمكن تعديل البيانات المالية لدفعة مرحّلة`. حذفها → مرفوض.

### ٣. صلاحيات سجل التدقيق
البناء كان بيمنح `authenticated` ست صلاحيات على `audit_trail` وستة على `activity_logs`. اتسحبت، وبقى: `audit_trail` = `SELECT`، `activity_logs` = `SELECT` + `INSERT`.
**القياس كـ`authenticated`:** القراءة شغالة، و`delete from public.audit_trail` → `permission denied`.

### ٤. القيود

| القيد | القياس |
|---|---|
| `chart_of_accounts_code_key` — `UNIQUE (tenant_id, code)` | تكرار كود → مرفوض |
| `invoices_approval_source_check` | `approval_source='bogus'` → `violates check constraint` |
| `invoices_warehouse_id_fkey` — FK على `warehouses(id)` ON DELETE RESTRICT | مستودع عشوائي → `violates foreign key constraint` |
| `payments_amount_positive` | `amount=-5` → `violates check constraint payments_amount_positive` |

### `custom_roles_name_key` — **اتوقف، ومحتاج قرار**
`UNIQUE (name)` موجود على لايف. **مقيس إنه بيمنع تجهيز شركة تانية:** `provision_tenant` بيرمي `duplicate key value violates unique constraint custom_roles_name_key`، لأن أسماء الأدوار الستة هي نفسها في كل شركة.
وعلى لايف الأدوار موجودة لشركة واحدة بس (`a0000000` = ٦ صفوف، `b0000000` = صفر) — **يعني القيد عمره ما اتجرّب على شركة تانية.** متضافش في البناء لحد القرار.

### ٥. الاسمين المختلفين — مسجّلين، مفيش تغيير
- `posting_account_map_key_chk` ↔ `posting_account_map_tenant_id_posting_key_key`
- `ulo_select_self_or_admin` ↔ `ulo_select_own_or_admin`

**نفس الحاجة باسمين.** أي مقارنة بعد كده لازم ما تعدّهمش ناقصين.

### `money_gate_baseline` — جدول اتساب
قراءة على لايف: مفيش أي دالة ولا view بتقراه (`prosrc` و`pg_get_viewdef` للاسم = صفر). **مسجّل: يتشال بعد مراجعة الشريك، ومش بيتنقل للبناء.**

### `create_payment_posted` — موجودة على لايف، والفحص جواها
`create_payment_posted(p_payload jsonb)` · `prosecdef=true` · المالك `postgres` · `proacl = postgres=X, authenticated=X`.
**جسمها بتفحص الصلاحية داخليًا:** `IF NOT public.check_section_permission(auth.uid(),'payments','create') THEN RAISE EXCEPTION 'PERMISSION_DENIED'`. كمان بترفض `auth.uid()` فاضي و`invoice_id` فاضي ومبلغ ≤ ٠.
**يعني الفحص مش في الـEdge بس** — أي حد بينادي الدالة مباشرة عبر PostgREST بيعدّي على نفس الفحص.

## `custom_roles_name_key`: قيد بلا شركة — مانع للبيع

على لايف: `UNIQUE (name)`. وأسماء الأدوار الستة نفسها في كل شركة. يعني **الشركة التانية مستحيل تتجهز**: أول دور هيتعارض مع دور الشركة الأولى. مقيس على البناء: `provision_tenant` رمى `duplicate key value violates unique constraint custom_roles_name_key`.

وعلى لايف الأدوار موجودة لشركة واحدة بس (٦ صفوف)، والتانية صفر — **القيد عمره ما اتجرّب**.

**الإصلاح في البناء:** `custom_roles_tenant_name_key` = `UNIQUE (tenant_id, name)`.

**القياس:** تجهيز شركتين ورا بعض، كل واحدة بتاخد أدوارها الستة بنفس الأسماء، مفيش تعارض:
```
{"roles_created": 6, "accounts_created": 36, "posting_keys": 15, "periods": 3, ...}
roles per tenant: 6 · 6 · 6 · same names in all three
```
**على لايف لسه `UNIQUE (name)`** — التصحيح محتاج دفعة.

## ملف التصحيح: خمس اعتراضات من المراجعة، وكلها اتصلحت واتجرّبت

| الاعتراض | الإصلاح | الاختبار اللي بيرفض |
|---|---|---|
| رقم الشغالة مكتوب في مثال التشغيل | الملف مفيهوش أي رقم حقيقي؛ المتوقع معامل `-v expected_total=` | — |
| الرجوع بيمسح كل تصحيح | الرجوع بقى بالـ`id` (`-v correction_journal_id=`) مع فحص النوع وفحص «معكوس بالفعل» | `ROLLBACK_NOT_A_CORRECTION` على قيد مرتجع · `ROLLBACK_ALREADY_DONE` على معكوس |
| مفيش حارس ضد التكرار | فحص `ALREADY_APPLIED` قبل أي كتابة، بمرجع الدفعة | تشغيل تاني → `ALREADY_APPLIED`، وعدد قيود التصحيح فضل ١ |
| صفر بيرجّع نجاح | `NOTHING_FOUND` لما القاعدة فيها صفر والمتوقع مش صفر | متوقع ٠ والقاعدة ٢١ → `CORRECTIVE_COUNT_MISMATCH` |
| الرقم مش القايمة | بيبني قايمة الـ`id`s، ويقارن العدد، ويجمع المبالغ، ويحط الـ`id`s في وصف القيد | متوقع ٢٠ والقاعدة ٢١ → `CORRECTIVE_COUNT_MISMATCH` · مبلغ غلط → `CORRECTIVE_AMOUNT_MISMATCH` |

**الرقم المالي مش مكتوب في أي ملف بيدخل الريبو.** الريبو عام، ورقم مالي لشركة في ريبو عام = تسريب.

## عطل حيّ في `approve-expense` — منطقة ميتة

`denialContext` كان معرّف بـ`const` في سطر ٢٠٧ وبيتستخدم في ٨٧، نفس النطاق. يعني **كل طلب معاه توكن صحيح بيرمي `ReferenceError` ويرجّع ٥٠٠ قبل أي فحص صلاحية وقبل أي قراءة.** اعتماد المصروف كان مش شغال لأي مستخدم.

**الإصلاح:** `correlationId` و`denialContext` اتنقلوا فوق أول استخدام (قبل `const userId`).

**وفي نفس الدالة، حاجتين القياس أثبتهم:**
- كان بيفحص الدور بس (`has_role('admin')` و`has_role('accountant')`). يعني دور مخصص عنده `expenses.approve` مرفوض، وأدمن اتسحبت منه الصلاحية بيمرق. **بقى:** `check_section_permission(uid,'expenses','approve')` **مع** فحص الدور، مش بداله — عشان محدش يتقفل بره.
- `check_rate_limit` كانت بتفشل **مفتوحة**: `if (rateLimitAllowed === false)`. أي خطأ أو `null` بيمرق الطلب. **بقت `!== true` في ٧ دوال.**

**القاعدة:** البوابة اللي بتفتح لما تتعطل أسوأ من اللي مش موجودة — لأن اللي مش موجودة بتتعرف، واللي بتفتح لما تتعطل بتوهم.
