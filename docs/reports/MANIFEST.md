# MANIFEST — حزم المستندات والتكلفة (H08 · H11 · H13 · H15 · H16 · H18)

> ## ⛔ قاعدة إجبارية قبل أي تنفيذ على المنشورة
>
> **قبل `INV-WH` وقبل أي حزمة بتعتمد على أعداد: قراءة جديدة على القاعدة الحيّة.**
>
> مش عشان القرارات غلط — القرارات بنيوية وبتفضل صح. **عشان لو الأعداد اتغيّرت، لازم نعرف قبل مش بعد.**
>
> **الحاجتين اللي لازم يتقاسوا حيّة قبل `INV-WH`:**
> 1. **`warehouses`:** كل شركة كام مخزن نشط، وكام واحد منهم عليه صفوف رصيد. لو «مخزن الفرع» بقى عليه رصيد بعد ٢٨ ديسمبر، قاعدة «الافتراضي من بيانات الرصيد» هتختار غير اللي اختبرناه.
> 2. **`invoices`:** كام صف دلوقتي، وكام منهم `warehouse_id` فاضي — عشان نعرف حجم الأثر الحقيقي.
>
> **القراءة دي عليها إنها على الحيّة — مكتوب في مخرجها. واللي مش مقيس حيّة مايتكتبش كأنه مقيس حيّة.**



**صفر كتابة على المنشورة.** كل قياس اتجري على نسخة من قاعدة `postgres` المحلية (PG16).

---

## الترتيب الإجباري الكامل

```
المصالحة (قيد ١٤)            ← خارج هذه الحزمة، صاحبها وكيل المصالحة
        ↓
المرحلة ١أ (قيد ١٥)          ← خارج هذه الحزمة
        ↓
إصلاح apply_dn_stock_on_post ← **جوه 10-documents**، آخر الحزمة (20270101050000)
        ↓
التجهيز                        ← خارج هذه الحزمة
        ↓
00-prerequisites               سكربت إثبات الترتيب
        ↓
01-invoices-core
        ↓
02-accounts
        ↓
03-cogs
        ↓
04-vat
        ↓
05-returns
        ↓
06-vat-correction
        ↓
07-costing
        ↓
08-materialized-views
        ↓
09-guards
        ↓
10-documents
```

**حزمة المصالحة ما تتنفذش بعد المرحلة ١أ** — لأنها بتغيّر أرقامًا مالية على القيد الحالي، والمرحلة ١أ بتوسّعه.

**الترتيب جوه الفولدرات = الترتيب الأبجدي لبصمة اسم الملف، بلا استثناء.**

**الترتيب محفوظ في أسماء الملفات؛ الفولدرات في الـtar كانت تجميع قراءة بس.**

(كان CN21 مستثنى في الآخر لما كان مستني قرار محمد. بعد القرار دخل مكانه الطبيعي في `06`.)

---

## الحزم بالترتيب

### `01-invoices-core/`

**الاعتمادية:** لا شيء

**قرار مطلوب:** لا

| الملف | الحزمة | بتصلح إيه |
|---|---|---|
| `20261228203000_h08b_void_invoice_lock.sql` | H08b-١ | قفل الفاتورة أثناء الإلغاء |
| `20261228203001_h08b_void_invoice_idempotent.sql` | H08b-٢ | إلغاء واحد + ALREADY_VOIDED |
| `20261228220001_h08c_amount_locks_nokey.sql` | H08c | FOR NO KEY UPDATE على المبالغ — صفر جمود مقابل ٣١ |

مرافق: `20261228203000_h08b_void_invoice_lock.rollback.sql` · `20261228220001_h08c_amount_locks_nokey.rollback.sql` · `lostupdate_test.sh` · `new_recompute.sql` · `new_sync.sql` · `orig_recompute.sql` · `orig_sync.sql` · `orig_void_invoice.sql` · `void_race3.sh` · `writers.md`

### `02-accounts/`

**الاعتمادية:** لا شيء

**قرار مطلوب:** لا

| الملف | الحزمة | بتصلح إيه |
|---|---|---|
| `20261230190000_acc01_chart_parents.sql` | ACC-01 | آباء الحسابات 1250 · 1290 · 4120 لكل مستأجر |

مرافق: `20261230190000_acc01_chart_parents.rollback.sql`

### `03-cogs/`

**الاعتمادية:** لا شيء (لكن `10-documents` بتستبدل `approve_invoice_posted` و`nz_invoice_cost_lines` بعدها)

**قرار مطلوب:** لا

| الملف | الحزمة | بتصلح إيه |
|---|---|---|
| `20261231121000_cogs_invoice_cost.sql` | COGS-01-١ | nz_invoice_cost_lines — سطور تكلفة البضاعة |
| `20261231121001_cogs_approve_patch.sql` | COGS-01-٢ | ضمّ سطور التكلفة لقيد الفاتورة |

مرافق: `20261231121000_cogs_invoice_cost.rollback.sql` · `contract.md` · `orig_approve.sql` · `test_cogs.sh`

### `04-vat/`

**الاعتمادية:** لا شيء

**قرار مطلوب:** لا

| الملف | الحزمة | بتصلح إيه |
|---|---|---|
| `20261231150000_cnvat.sql` | CNVAT-01 | عكس ض.ق.م على إشعار الدائن (2120 مدين) |

مرافق: `20261231150000_cnvat.rollback.sql` · `orig.sql`

### `05-returns/`

**الاعتمادية:** لا شيء

**قرار مطلوب:** لا

| الملف | الحزمة | بتصلح إيه |
|---|---|---|
| `20261231170000_ret4120.sql` | RET4120 | SALES_RETURNS 4100 ← 4120 |

مرافق: `orig_ensure.sql` · `20261231170000_ret4120.rollback.sql`

### `06-vat-correction/`

**الاعتمادية:** لا شيء تقني · **الأفضل بعد `04-vat`** (CNVAT-01 بيغطي الإشعارات الجديدة، CN21 بتصحح القديمة)

**قرار مطلوب:** **قرار: يُنفَّذ — البيانات تجريبية**

| الملف | الحزمة | بتصلح إيه |
|---|---|---|
| `20261231180000_cn21_vat_correction.sql` | CN21 | تصحيح ض.ق.م لـ٢١ إشعار قديم — 41,955.76 |

مرافق: `20261231180000_cn21_vat_correction.rollback.sql`

### `07-costing/`

**الاعتمادية:** لا شيء

**قرار مطلوب:** COST6 — قرار متخذ

| الملف | الحزمة | بتصلح إيه |
|---|---|---|
| `20261231195000_wac_function.sql` | WAC-01-١ | دالة المتوسط المرجّح |
| `20261231200000_wac_apply_gr.sql` | WAC-01-٢ | تطبيق المتوسط عند الاستلام |
| `20261231220000_cost_precision.sql` | COST6 | cost_price ← numeric(18,6)؛ الفرق ← 0.00 |

مرافق: `20261231220000_cost_precision.rollback.sql` · `fn_ivmv.sql` · `orig_apply_gr.sql` · `20261231195000_wac_function.rollback.sql`

### `08-materialized-views/`

**الاعتمادية:** MVFIX قبل MVSS (نفس الفولدر)

**قرار مطلوب:** MVSS — قرار متخذ

| الملف | الحزمة | بتصلح إيه |
|---|---|---|
| `20261231233000_mv_revival.sql` | MVFIX | إحياء ٥ MVs + عزل خطأ لكل واحدة |
| `20270101000000_mvss.sql` | MVSS | ملخص المبيعات 12.0M ← 10.3M (المسودات خرجت) |

مرافق: `fn.sql` · `20261231233000_mv_revival.rollback.sql` · `20270101000000_mvss.rollback.sql` · `orig_refresh_cust.sql` · `orig_refresh_ent.sql`

### `09-guards/`

**الاعتمادية:** لا شيء

**قرار مطلوب:** لا

| الملف | الحزمة | بتصلح إيه |
|---|---|---|
| `20270101010000_guard_tenant.sql` | GUARD-TENANT | حارسان بيعدّوا صامتين لما مفيش مستأجر |

مرافق: `20270101010000_guard_tenant.rollback.sql` · `new_exp.sql` · `new_inv.sql` · `orig_exp.sql` · `orig_inv.sql`

### `10-documents/`

**الاعتمادية:** **إصلاح `apply_dn_stock_on_post`** (٠٠) · **COGS-01** — DOC-01 بتستبدل `approve_invoice_posted` و`nz_invoice_cost_lines`، فلازم تتنفذ **بعدها**، مش قبلها

**قرار مطلوب:** لا

| الملف | الحزمة | بتصلح إيه |
|---|---|---|
| `20270101020000_doc01_owner.sql` | DOC-01-١ | nz_invoice_owns_stock + nz_invoice_move_stock |
| `20270101030000_doc01_full.sql` | DOC-01-٢ | ربط الفاتورة بحركة المخزون والتكلفة |
| `20270101050000_dn_stock_deduction_fix.sql` | DN-STOCK | الجسم النهائي لـ`apply_dn_stock_on_post`: تخطّي DOC-01 + فحص كفاية بإجمالي المستند (NT001) + شبكة أمان |

مرافق: `20270101020000_doc01_owner.rollback.sql` · `20270101050000_dn_stock_deduction_fix.rollback.sql` · `orig_approve.sql` · `orig_dn.sql`

---

## بصمات (sha256)

> **بصمة كل ملف في الحزمة مسجّلة في مكان واحد بس: البلوك المولّد في آخر الملف
> (`## بصمات مولّدة من الشجرة`، بين علامتي `BEGIN/END GENERATED HASHES`).**
> البلوك ده بيتولّد من `git ls-files` بـ`scripts/audits/gen-package-manifest.sh`،
> و`--check` بيفشل لو الشجرة اختلفت عنه. **مافيش جدول بصمات مكتوب بالإيد هنا،
> ولا تضيف واحد** — الجداول اليدوية بتتقادم والفارق مش بيبان. لو محتاج بصمة ملف،
> اقراها من البلوك المولّد أو من `sha256sum` على الشجرة.

---

## ملاحظات إلزامية للمراجع

1. **`10-documents` بتستبدل `03-cogs`.** DOC-01 بتعيد تعريف `nz_invoice_cost_lines` (بفحص ملكية) و`approve_invoice_posted` (بنداء `nz_invoice_move_stock` + سطور التكلفة). **لو اتنفذت COGS بعد DOC-01، حركة المخزون بتضيع صامتة.** الترتيب مش اختياري.
2. **`10-documents` لا تعمل قبل إصلاح `apply_dn_stock_on_post`.** مقاس: `ERROR: STOCK_NEGATIVE` من `post_delivery_note`.
3. **قيد مفاتيح الترحيل (١٤ مقابل ١٥): `NOT_MEASURED`.** السبب: القيد ١٥ ما بيتبنيش غير بعد المرحلة ١أ، وكل القياسات هنا على قيد ١٤ (مطابق للمنشورة). المفاتيح المستخدمة (COGS · INVENTORY · VAT_PAYABLE · SALES_RETURNS · AR · REVENUE) كلها داخل الـ١٤.
4. **الرجوع بيرجّع السلوك مش الأرقام.** كل سكربت رجوع في هيدره الجملة دي. التراجع مش بيمسح أثر الحركات اللي اتعملت.
5. **CN21 (41,955.76 على ٢١ إشعار): يُنفَّذ.** قرار محمد: «احنا قلنا البيانات تجريبية للاختبار» — مفيش إقرار ولا عميل متأثر. الرجوع قيد عكسي، مش حذف.

---

## قاعدة شغل مسجلة

**أي تصحيح على بيانات تجريبية يُنفَّذ من غير سؤال.** الحاجة الوحيدة اللي تستاهل وقفة هي اللي بتخرج برّه النظام: **إقرار حقيقي · عميل حقيقي · فلوس بتتصرف.**

---

سلاسل الاعتماد: غير منفذة — صفر مقاس. الحماية الشغالة الوحيدة: `guard_invoice_self_approval`.

---

## تحقق من الترتيب (مقاس)

طُبّقت الـ١٧ ميجريشن بالترتيب أعلاه على بناء نضيف (`create database … template postgres`)، أمر واحد لكل ملف مع `ON_ERROR_STOP=1`:

```
طُبّق: 17 · فشل: 0

CN21        → 2 قيد تصحيحي · 2120 = -1,228,628.94 (المجموع بعد التصحيح)
approve_invoice_posted → فيها nz_invoice_move_stock + nz_invoice_cost_lines   ✔
nz_invoice_cost_lines  → فيها nz_invoice_owns_stock                           ✔
```

**DOC-01 كسبت في الآخر** — يعني لو حد نفّذ COGS بعدها، الاختبار ده هو اللي هيكشفها.

---

## فجوة تشغيلية: مفيش سجل ميجريشنات على المنشورة

`supabase_migrations.schema_migrations` **مش موجودة على قاعدة المنشورة**. الاستعلام المباشر:

```
ERROR: relation "supabase_migrations.schema_migrations" does not exist
```

**اللي معناها:** مفيش سجل يقول أنهي ميجريشن اتنفّذ على القاعدة الشغّالة وأنهي لأ. الوحيد اللي يعرف هو المقارنة اليدوية بين `supabase/migrations/` والحالة الفعلية.

**ليه ده مهم هنا تحديدًا:**
- كل حزمة في التقرير ده **بتفترض المنشورة** — بتقرا كائناتها وبتعدّلها. الافتراض ده ما كانش موثق؛ دلوقتي هو.
- إعادة تسمية ملفين في هذا الفرع **آمنة** تحديدًا لأن مفيش نسخة مسجّلة قديمة هتتصادم أو هتتكرر.
- وأي بناء مستقبلي ما يقدرش يقول «المنشورة على أنهي إصدار» غير بمقارنة يدوية.

**مش محلولة هنا.** تسجيلها للمراجعة، لأنها بتفسّر ليه الحزم مكتوبة بالشكل ده، وبتمنع حد إنه يفترض إن فيه تتبّع ميجريشنات شغّال.

---

## قاعدتان إلزاميتان على كل رقم في التقرير ده

**١) كل رقم جنبه مصدره — واحد من تلاتة، ومفيش رابع:**

| المصدر | معناه |
|---|---|
| **بناء نضيف** | قاعدة اتبنت من `supabase/migrations/` من الصفر — الـCI. الرقم بيمثل الشجرة. |
| **نسخة اختبار** | قاعدة محلية `template postgres` فيها تركيبات اصطناعية. الرقم بيمثل سلوك مسار، **مش حالة النظام**. |
| **استرجاع باكاب** | استرجاع محلي لباكاب **٢٨ ديسمبر ٢٠٢٦ ١٢:١١**. الرقم صحيح عن الباكاب، **مش عن المنشورة دلوقتي**. |

**رقم بلا مصدر بيتشال من التقرير.**

**٢) أرقام «نسخة اختبار» ما تتكتبش كأنها حالة النظام.**
«قِست إن المسار بيعكس ٣ وحدات» ≠ «الرصيد الحقيقي ٣٨».
والفرق مش شكلي: الأول خاصية في الكود بتتحقق في أي بيئة، والتاني ادعاء عن واقع متغيّر.

**واللي اتنقل للمراجع من التقرير ده، وبس:** عدم التكرار · التوازن · إلغاء تعبئة الفواتير · و٨٥ جدول شركة من بناء الـCI.
**الأرقام المطلقة (أرصدة حسابات، عدّ حركات، كميات مخزون) اتشالت** — مصدرها استرجاع باكاب ٢٨ ديسمبر أو نسخ اختبار، ومفيش قراءة على المنشورة الحيّة اتعملت.

---

## تغطية الرجوع

**القائمة والترتيب من `scripts/audits/package-migrations.txt`، والجدول بيتولّد من الشجرة — مايتكتبش بالإيد.**
`scripts/audits/gen-rollback-coverage.sh --check` بيرفض أي ترحيل في الحزمة بلا ملف رجوع، وبيفشل لو الجدول اختلف عن الشجرة.

<!-- BEGIN GENERATED ROLLBACK COVERAGE -->
| # | الميجريشن | ملف الرجوع |
|---|---|---|
| 1 | `20261228203000_h08b_void_invoice_lock` | `…h08b_void_invoice_lock.rollback.sql` |
| 2 | `20261228203001_h08b_void_invoice_idempotent` | ← `…h08b_void_invoice_lock.rollback.sql` (رجوع مشترك) |
| 3 | `20261228220001_h08c_amount_locks_nokey` | `…h08c_amount_locks_nokey.rollback.sql` |
| 4 | `20261230190000_acc01_chart_parents` | `…acc01_chart_parents.rollback.sql` |
| 5 | `20261231121000_cogs_invoice_cost` | `…cogs_invoice_cost.rollback.sql` |
| 6 | `20261231121001_cogs_approve_patch` | ← `…cogs_invoice_cost.rollback.sql` (رجوع مشترك) |
| 7 | `20261231150000_cnvat` | `…cnvat.rollback.sql` |
| 8 | `20261231170000_ret4120` | `…ret4120.rollback.sql` |
| 9 | `20261231180000_cn21_vat_correction` | `…cn21_vat_correction.rollback.sql` |
| 10 | `20261231195000_wac_function` | `…wac_function.rollback.sql` |
| 11 | `20261231200000_wac_apply_gr` | ← `…wac_function.rollback.sql` (رجوع مشترك) |
| 12 | `20261231220000_cost_precision` | `…cost_precision.rollback.sql` |
| 13 | `20261231233000_mv_revival` | `…mv_revival.rollback.sql` |
| 14 | `20270101000000_mvss` | `…mvss.rollback.sql` |
| 15 | `20270101010000_guard_tenant` | `…guard_tenant.rollback.sql` |
| 16 | `20270101015000_inv_wh` | `…inv_wh.rollback.sql` |
| 17 | `20270101020000_doc01_owner` | `…doc01_owner.rollback.sql` |
| 18 | `20270101030000_doc01_full` | ← `…doc01_owner.rollback.sql` (رجوع مشترك) |
| 19 | `20270101050000_dn_stock_deduction_fix` | `…dn_stock_deduction_fix.rollback.sql` |
| 20 | `20270101060000_tenant_isolation_stock_path` | `…tenant_isolation_stock_path.rollback.sql` |
| 21 | `20270101070000_acl_baseline` | `…acl_baseline.rollback.sql` |
| 22 | `20270102164000_h08_restore_invoice_approval_gates` | `…h08_restore_invoice_approval_gates.rollback.sql` |

**22 ميجريشن · 18 ملف رجوع · الفرق 4، كلهم مذكورين فوق بتغطيتهم.**
<!-- END GENERATED ROLLBACK COVERAGE -->

---

## INV-WH — حزمة مستقلة، وقبل DOC-01

**`invoices.warehouse_id` فاضي في ٢٢٨ من ٢٢٨ فاتورة** (مصدر: استرجاع باكاب ٢٨ ديسمبر).
**السبب:** مفيش مسار بيكتبه. المسارين اللي بيكتبوا `invoices` — `save_invoice_with_items` و`convert_order_to_invoice` — الـINSERT في الاتنين مفيهوش `warehouse_id`.

**فخ:** جوه `20261209142300_invoice_paid_amount_single_writer.sql` فيه بلوك `v_wh` بيدوّر مخزن — **بس ده جوه دالة إلغاء إشعار دائن تانية في نفس الملف**، مش جوه `save_invoice_with_items`. اللي يقرا الملف بسرعة هيفتكر الإصلاح موجود.

**الحل trigger، مش استبدال الدالتين:** استبدال دالتين مش ملكي (~٤٠٠ سطر لوحدهم) بيغطي المسارين اللي لقيناهم بس. الـtrigger بيغطي **كل** مسار بيكتب `invoices`.

**وبند عكس المخزون عند الإلغاء** trigger برضه على `AFTER UPDATE`، البضاعة ترجع لمخزن الخروج نفسه، عكس واحد لكل فاتورة، ورفض `INV_WH_VOID_NO_WAREHOUSE` لو المخزن ناقص.

**مفيش تعبئة للفواتير القديمة. صفر صفوف.** التاريخ مش بيتخترع.

## بصمات مولّدة من الشجرة

<!-- BEGIN GENERATED HASHES -->
```
62800b7f035db1f34080c7698f88d041583016734c3dfd038469ab558f79710e  docs/reports/01-audit-documents-cost.md
2d042e1943a297899f14abb5bae9ca5ed54d15dd05e2dd32f1d0521b98689006  docs/reports/02-audit-detail.md
c09f3bd32ab1ae0708accbec3d68b81c270018630cbedf93bdb17223115a5821  docs/reports/03-queries-for-published.md
2b986646e71a267b8fa224717db068b73fb30756e062a4f46ab3a28f03708e73  docs/reports/04-state.md
434e34f366cc2a64edacf8e4203971b28975098c7e3ce33bb5dfea95429477dc  docs/reports/05-decisions.md
1750e94947c6482bffffc9113b42c0c3f30809e7147cc15a8e5ff45cd345716f  docs/reports/baseline-968946d1.md
3e4fd9798cdbb3408a2f5118d03ccb31ce7f75e4995009a4c1584b498eff9eac  supabase/migrations/20251224113132_45851229-ef2f-4fec-81c0-21bfd56e0b5d.sql
9f8f4870e472a2cc0998cd82ed5ef8566033346c5d052aebccd1799b33d057b1  supabase/migrations/20251224185930_cbe646d3-1139-47c7-9d1a-bba16863f653.sql
7bc8f4239d6e8942ce5f75ba4f5f36dc0fad28392ac8006b7b3765bb725b6fee  supabase/migrations/20251225000751_2e263f32-7a21-4a8a-a86a-0daf5f8ac1d8.sql
d6f3f578bb804994dba8b88f985c56d6a5caa39a2a17d85e71a411a1bb1e9bfd  supabase/migrations/20251226085426_fc835db8-954d-44a9-a967-9838609170e0.sql
52315d0a75db9fd1954718b55fe9faadb11e8afb3dd9aee6b12f5c615bcea012  supabase/migrations/20251226094739_0b4f583b-5165-4b72-adf0-0ac2646402e0.sql
b15b6042f12ef31de1d2657deb37db6c7a221611c4d278e618821d397b31f7c3  supabase/migrations/20251226111742_68e43bcc-947c-4fc3-b729-3757e3accd61.sql
0ac65cc5e0b09841723b600674e3b9a8abf8d8b1266b795402326e9c9438b06b  supabase/migrations/20251226155754_806a2015-32c8-4e76-9371-4e19cb63e01a.sql
822e862c6c923314f7d4a1259c96659ddc5c7722a0fa6c694a58ed6fe96b9613  supabase/migrations/20251226163849_52da85f2-8471-4f2a-89b9-3663d44dc4f6.sql
7dacdbdc60982ed237198a2b7e3c683af042b881c3ceda2c348718fd4176ec30  supabase/migrations/20251227005013_87c62f59-d17d-4b1a-981e-bb7081917491.sql
257120b206c08a09b7926069dfef1bec812fc1a58ef5e8f5edfbe22ce5913217  supabase/migrations/20251229102546_6f53ab7c-09b2-4b10-bbed-7b5fd66ad5ce.sql
9f7f78c4047a075b61671cd3ef60e53cf0aa14d0bf19a034957e6fd3902b22c5  supabase/migrations/20251230064032_7ff2970b-2cce-4768-970f-bcb8c07061ef.sql
78b6fc560fe06373ac46aa58a1836ab73cf3892fa0f90b0e9636f87458387d25  supabase/migrations/20251231074655_303683e8-9f85-49d2-9c93-0826c22f1eb5.sql
d88f80042b8fa4c2e8e59b02a363bc612090f626727856c6f43d80add6df5aea  supabase/migrations/20260102083402_c234ccc3-e6a6-448f-b869-6fa46a47e8ef.sql
6772ffd4b74c3f9e3fa63dc0311e1026085aada33225ba2156ed467c0f7578bf  supabase/migrations/20260105012753_6429051f-8208-4317-ae99-695e723cfb63.sql
9ff59bf5436cea2ec3b1f20f964c61d9e4e93e043b3baf2292212b871bb2aa27  supabase/migrations/20260106225722_0d4a5c23-7e8a-43db-89ea-6fef1a1903cf.sql
5040d710decde6f0f7851de3c9991823330325806315b0a4d2ccc30f4a4dbe32  supabase/migrations/20260110214806_7f3a8a4e-aede-4de9-bea2-08ec4cfcc9f9.sql
8a41d3b7dc35ab423f7df58fe7c2e066f726e2f9e175aa3a0a57c8628368e29b  supabase/migrations/20260110214824_a1184b56-31ba-4069-9a17-8a6bfea6f88f.sql
547d907c4ed358f2262eb8c7239a5099241781f20e8a10a83eb449c988b92d4f  supabase/migrations/20260121003341_2291034c-7383-4ed8-b486-0e0ce6266da0.sql
4fb190e623b0c207ceacc810a79a9b4d5cc4e1923528a23f692e300a779762bf  supabase/migrations/20260121003352_ba486ad0-6e06-4862-a5a8-d7d662d323d5.sql
b5463674536b9cf8a6e78bebd9ab41b2c43761fdd0223b44952bd251a485e7ff  supabase/migrations/20260126065722_a1e477ad-4a96-4486-b568-7b1e246dde9a.sql
57bfc562f4ec258a3f626299cc2bdb2ef0b17ff244ddd547bc0cefb96dfbd230  supabase/migrations/20260127063603_ffd662c7-e6f7-4b83-8763-873c91ccf915.sql
391c5663b7c1a3a27d2a5f3c45d4fd916c894e738b24d16065708ebb41925a39  supabase/migrations/20260201100726_b3844ae9-7ede-45b9-96b6-3b0d6802d09f.sql
a62b91a4f63f705c4e9f6fd572a9ed682a969d9d356586cd3b08f5d51298c6f9  supabase/migrations/20260203051448_2f79ddb9-d997-4d88-afd4-b04e4cf73e87.sql
e34afc4ac7df0c65e11672dfe12aa645728bab82c79d805e6c2a605e06ef0928  supabase/migrations/20260203051502_c9897026-c817-48b7-bf7e-f4d80503d307.sql
3efda814390bd34f81cfd5109686f8cb9b8ed29e393b2164f7f8c4a88c579555  supabase/migrations/20260203052132_65e15247-39a6-4985-b03f-10fc247320aa.sql
65059e2dc76190ddbb937ab20e3697465af22cfe6aae61e59fa127a17e8218e1  supabase/migrations/20260203063444_bfabe687-0666-48b9-a8c1-8c66a70d6dac.sql
6123110b6036eba8112a2ad2ddcad207cf0bca70474910a287c8d6c9570a47e7  supabase/migrations/20260203080704_fcb5ea97-0638-4359-8726-84e376e27793.sql
27fa746f26bacff94d9fe2490cd31278b880b001fc08112c4b97a8be7dc125c8  supabase/migrations/20260204082253_84b67e3a-40d0-4efd-a255-867964715f80.sql
aa9af506051522a9fa2704960818c74e168a9ce859f53733fd893742be75d21a  supabase/migrations/20260204082321_8cc1ff2a-8150-4931-a913-458fc7bf0d42.sql
70c6e2e1ed72ed747e3fc63edeae30942f87d44228d5ac6eef6862c59839b924  supabase/migrations/20260204082343_5fe9b2c3-1ebc-4389-8ab8-51c48a580b2f.sql
e29287b9182a5d5bbbe6914ff4054537cbc9f95c6de44961883eb7c28ce60326  supabase/migrations/20260204082414_b2129338-97bf-459d-8761-ae6854c7d898.sql
0f99ffaa2413eb26499ca35d9036142f94608b9152eff6c9bd3d534ce9089370  supabase/migrations/20260204082449_1a7916fa-3d47-434e-906f-6b29e37adfa1.sql
b486ca67144278fb7cfbf022db6505150c2ae103243ea81f6ebcc53d4259f5dc  supabase/migrations/20260204082512_2b7d2b18-d1ba-4058-a22e-a70f8721b27b.sql
b9a4b047c862467f5ae1973a9f6f4839700062ee4bc6e833ae5404aabdccf5b3  supabase/migrations/20260204082538_204d010d-7bad-4428-a6c7-13dc4454e34b.sql
82a6996dba97ea022a55e71f3fa717b70d08da7e11c22e1bc670d1522aa4a203  supabase/migrations/20260204082608_2fdf5a98-1aad-4a92-b4d9-8e28c202bf40.sql
3d93e79bcc446318b89927c02751b1a6d6ff89748b80e3d4fbfccfe0b0aaea0c  supabase/migrations/20260204082623_21bf94cc-60c3-494c-85fb-c0c9c4e8a4cc.sql
4a428e92ee9d79f0089d2fe3ec3de27993337ced49ee77343117cd9db7f52faf  supabase/migrations/20260204082733_d3e3acc0-4ab4-4674-a10b-23123eb40700.sql
d3eb524b9e53a2c2cc3429f3ba95c848db1660dfb1ea6dced8d660d41999c535  supabase/migrations/20260204082948_dec34ea4-4008-40de-a72f-6ced3de0ba52.sql
ebfb113fd9603e0791bc4daea89c35f1bba5c34a607691052c5663d84a32d250  supabase/migrations/20260207003356_cac7a45d-ce6a-4a1e-b349-935abb1364b6.sql
8eb3a2eeb67b928f21e230bed1ee0217be2db1ab017a15e2a475a346d685801e  supabase/migrations/20260212074256_de13b4d0-b6ae-4118-887f-65985c684e81.sql
994eddaef5e5780a4731a8a7861fa578fd6e3ee03dbdddda866db7babcb42e59  supabase/migrations/20260221163620_fcb7e274-246a-4b3a-90ef-049c6f8deb25.sql
be64a184c66d911f72228172c09c4de95835a132495bf00f1438c199e80a0f3a  supabase/migrations/20260228052935_96586421-4b0b-4ad5-87fa-94d518067199.sql
988488e4441fbf612f0d6b0f5c3c74211d0d7a240a9ecb2166b85822963899e1  supabase/migrations/20260228111254_613b19a9-02c3-4515-b6cb-216ed034b9ab.sql
39208367195c7d7ec61bd258b15508fe7911ebc7284d9d75220f84e357b7933c  supabase/migrations/20260306102822_620c717d-d156-44f6-9f4c-2753476df080.sql
3e73ddc4d99310589d035d4f905d475cb5bebdb42cf5f5c21858ad5219b54938  supabase/migrations/20260311015156_4d373d7d-909c-4626-a400-21d69c1e23a8.sql
eb61f7d29b6adca3899887e8d726d49a685a6536d2bc38e491facc4ed594f835  supabase/migrations/20260311015208_f906a9a3-f751-4c43-a443-8ccbbcaa1ae7.sql
b2c12704fb5e5eddd60746de54d253f3307d55a1dae479bf8b1998a235218487  supabase/migrations/20260325235850_5ba62c74-a62f-4dff-b650-92e23eedc2e7.sql
79f3161e7d1dce21c30e21e26a870f0202bb3e607a3f4ae1771bd15fda55bbb2  supabase/migrations/20260327054453_3798ecae-d1fb-40f4-a98e-34b889c46002.sql
9a1ae6f79ae38ae8878985aa857cec696d26fb1cf830819ae4578d0cf6bfd558  supabase/migrations/20260327055841_eeddff61-db40-40ab-82fe-8109e1327569.sql
54b8e108be302e0a44a71291c8f0400f6c6b6f525533dd6b1173ca96ddb1e56d  supabase/migrations/20260327055853_62e70f29-f36a-4948-84cb-ea21375e0db7.sql
a09644658f2545e1af86915c61dd96117577572002ad9992d47490e235bd198e  supabase/migrations/20260327110426_0069c192-59b2-45d8-9851-fd58a8084bfc.sql
51c9dc801caeea550b37a5571ffa720149a1dbabbe43228e15beecb1a71ec244  supabase/migrations/20260327110913_78ccce0c-227b-4097-b70f-be72f73c3b4e.sql
e5776bbfe6df1661371247d9a47151128c40a47816a470fc80819be7df9d19f3  supabase/migrations/20260328070445_3ad7eada-f3df-4cc5-a591-c5c0430be9c0.sql
22a934caf1f8ea75fe334d1c9009bd940b6cc7a6913b2704fb28c1ad0137aa94  supabase/migrations/20260328083614_cbe6c3da-147f-48ab-8a1b-a35b771f4a75.sql
51f47a1ce1b448135b5b68ac5c6a893412ce16d8f98a551e7c81a45727502dd2  supabase/migrations/20260328083800_da856a96-0a35-4add-bd41-2098f84b64eb.sql
3d7e356e014a8b89f6fe976ac31ac2098490dd0f55427532082b66a05abee45d  supabase/migrations/20260328104131_7363b8bd-2499-4da2-93a2-de8c96f58581.sql
689f63733933054b102e79e6eff73077e9ea37cb0531cb7dce47427b3b0e5130  supabase/migrations/20260328105358_7f454c44-b4a8-4ca9-abb7-abfc47668843.sql
aea4cc7c374e11458fb31cce0756d2b759b5c483620603b2d5d569cb59e47b69  supabase/migrations/20260328110130_c8b0a8a9-8716-4c5e-9289-2b6a85b96608.sql
47e5c1e5390b69e7a06f8680a0095fd605ee11bc4e0585e8991c17073cb5c429  supabase/migrations/20260329060014_2eaa90a6-32e6-4a74-a3ca-5cd1b6715499.sql
40839ac93d327c82d24e94c75f5225212eb0e12a00f99508c3ea998c199b7d38  supabase/migrations/20260329071252_57974f3a-34de-48b6-a7cb-2664e19ab097.sql
01920d0ff21a7d09a342197691a790b5ed27aaa3973a1cf117ca64a884a081ba  supabase/migrations/20260331010438_5211c886-558e-4937-8a7c-21cee7fd9690.sql
a75a3e7165c940e40929404201e4fbd2a106c7859e23ace4b54e59d35ccd5ecc  supabase/migrations/20260331010505_11997e0e-dd8e-4a3d-9f65-a488be4bf596.sql
05f258d2c085e79c39a3460b06d181d560e0987ea27fc72250d3f6b745296b2b  supabase/migrations/20260331082906_686f7463-9998-4a60-8882-fefc2c258022.sql
e74c7be2f663aa4396aa73f42ddb4d1cb9d0d4daa904d4362f5d8746299e00d9  supabase/migrations/20260331122217_28bc0959-8db9-4c43-ac23-5ad0cb398178.sql
61ee512f99d9ee6db9f9d76c5be31b9e4a6b471cb52b11060a15c633e81bb389  supabase/migrations/20260331122806_bc587c97-ba80-4afe-be3f-972bdcebca89.sql
5e92a925c18185cc485df02070e3dbddefe945bd6d0ff8f17f4fbfbd6639c030  supabase/migrations/20260331170337_0a3373f2-c30d-4d71-a426-5fe45f68b65f.sql
d4cd5aaf5985e43f740bf7d158f4516c0472b4002af6f6b9190fc9a70b1aafc3  supabase/migrations/20260331171015_d0a3ad75-fa4a-4ecc-9095-c267d8b58bb7.sql
a21a0bf0aba99d57df1585277250eb3a0a16b6f13c7de025e73d6dce6c4e1264  supabase/migrations/20260331172522_82ee9ab9-1969-448f-ac0d-e28b5fd65761.sql
226a7c6d03caa9d8333ad6eead71c687cded854fc378a7fa31b7e54b18024d93  supabase/migrations/20260331173504_675b7879-c620-4aaa-9ecd-c512715f7758.sql
3fc24bfae10f636866e0cbd08ce65b611f4a576028837a3b540179d760c17725  supabase/migrations/20260331173522_95b0ff33-d753-41e0-b7c0-ffb2e6294969.sql
2ea228babe179699f5897d2eaf2974699fcd3badb4b7238c9e53ee06a7ae328b  supabase/migrations/20260331182507_ed3ab2a7-6f1b-45c7-89e3-45c87f89f5e4.sql
5517e456a8cad36b2f727e5777c63942d3b15428945f536847f23cb104d9920e  supabase/migrations/20260401163333_69a6b225-1f64-4455-a54e-fdcbdeeb2a5e.sql
c4776042e0f7ab4f689c4fb444f8e20500f33c98e762b708ac7729360346e603  supabase/migrations/20260402151633_206531bc-478f-4b04-b1e9-92979ee84447.sql
757ecdb87aee6da059a8eee3e9831dbf6e9c13ba824097ba22c46f4189e86473  supabase/migrations/20260402214831_56614237-9710-441f-91b4-ecd63bf3017a.sql
11449ab6e44621d9f2e728329e9ab0011420e34551590c12efddda72c6a04c48  supabase/migrations/20260403061647_857c3b96-6293-4839-8765-820d86d95b8a.sql
acab7f50627afb78a6f8c4471b98da999d19caf9ad7257bf446af671721f6a33  supabase/migrations/20260411065714_ab245714-496a-49cf-b357-9462fe0cd1fc.sql
46d3bd72be2b4c4674fc904a1bffdc5a3773a92b96f3933507409d5d334f7db6  supabase/migrations/20260422060334_0e218b85-063b-4e02-a8ca-f759d1b1f4e1.sql
b577cfee3847b6e5c5520a6333b4811f4785d8f875e3eb8c53c3a83392a275b3  supabase/migrations/20260424171600_29aa2b73-d5e1-484d-a97b-4d66eae770ff.sql
0c8d2016dbbfe1c865354512e1a3ae0c1a8512362d3d3d0fc56e4398b854d810  supabase/migrations/20260424172824_a22c14e6-c313-41b7-9394-79e8c4ade57a.sql
eadc5492b99aa6eca8ffe086adecac4f001b41584a8eaaf1fe4501e1e2184043  supabase/migrations/20260424173900_2e1d397b-5cf7-4699-8e51-1f6a975673c3.sql
648259b9e30633c50a9590112336414b628c9031eddc4430a4b67e3379f25134  supabase/migrations/20260424173929_acad6d0d-4f87-4364-bf7a-f196cc991e90.sql
f8d3dc15b05d3974e923dec5ece357a3c23b9b6510e2df0472ac89f1843dae4b  supabase/migrations/20260424173955_87005982-5113-4df9-b134-b311f301d96f.sql
492fbd64e0bab6809dc69b69a4b4c1fd24df4ae65dcd92a99783f1c9d90173a9  supabase/migrations/20260424181526_1e0d9c54-960a-4d82-b35d-455eff4f33f1.sql
d4961235a369fd4dd4859f5eb5c6afa214854622ab0790fe97a0230688b4065c  supabase/migrations/20260424181619_f5ccd8c9-1e1b-421c-8ed3-9a676c764861.sql
73812b8734530e9b44277cc5cd81497ee73c338ade4be9ea7336c3e093084b09  supabase/migrations/20260424184154_4a890a74-7664-4192-bb41-3175cb6c3b32.sql
b6517ba8b9fcfe6759c25e94eaa07c465f07f1a337b8debbabed3610d0f12ae4  supabase/migrations/20260424184236_23c3b17a-382a-4cb9-a9db-b16e70bd6e81.sql
179f1048516f0abceacb7c9fa11e2327a7cc9e0461ec2debf5e8a8a3930b0a82  supabase/migrations/20260424185140_5689e2ed-df7b-4bdd-adb8-8528d02876af.sql
4e8b8c485490cef67031e1ffa4135f08b207df3c5c19a08ca477fe52db0fb1f7  supabase/migrations/20260424185338_1599dd09-dbf5-4f1e-b38c-e71f9530de2d.sql
d4cc0fe4bd2ca18259b2acb3747bfd1220c620dac6d7fc6c1b062f301d1e0348  supabase/migrations/20260424185500_dc890546-8a62-497d-ac1c-3ab7c8c3cba2.sql
e960da52b67b45048a3578de1b94561fc328814de54e186d349a140514f27e7d  supabase/migrations/20260424190033_e0f05a5b-5b96-46dc-b8e8-1255d8300612.sql
efaf84b07d666b2f4d6ce9a567660e19b8391be21e930ee21543a8b9e74d3fec  supabase/migrations/20260424190059_58c27573-1341-4b65-9506-4e027c421834.sql
7041e699ada9447b8edba73822055937d67fdd584ee13341066393a60579d95b  supabase/migrations/20260424190230_a7b683a2-7ade-4850-a1f3-5322f32bd629.sql
5e249cb6e60f8a7b6a748ce240e890375a8ecebbb5af79c26c066d6b33a84ebc  supabase/migrations/20260424190804_d0b0d18f-04f7-4f5e-87bf-55d65aeffde4.sql
421877bbc1b334bf221952485b85ea888d0aed46c84ff0dd34bea6b8e2fbe2e2  supabase/migrations/20260424191305_fc9c9359-b441-48be-901e-5cbd3a384ddc.sql
bfacdd3aa4d3dac3970eb35a2d74ae77e9a157204f6278735ea78b9af08d9fbe  supabase/migrations/20260424193242_e2468e37-8be1-4a8e-9197-cbe2d524a4c7.sql
3416c6cb6caf86b4698e46e3a6b0f3d31362cf6010f4c70863005025697fb8cd  supabase/migrations/20260424193338_677ed91a-7487-4bbe-9eea-600f5c525284.sql
aea8d6b30cc5be489de5ed01e6883486122cfaa243e0ea0382652d2837df37fd  supabase/migrations/20260424223052_6c78a0fd-9682-479c-a040-24b3c8bdbd01.sql
17c5423c43fb59d379b0c497ddc2c70c7deebe3e22f0e48751d85cbdc751eb7a  supabase/migrations/20260424223709_3325b145-4a64-40c3-97f7-a2dbe6840767.sql
2f084c17b4b8b93f0953635115c13d43896a253aafb26e2576b4a764a0f55087  supabase/migrations/20260424230703_45b4dcd1-cd4e-44ca-abd7-26d16793b322.sql
ce305429a733581250354735f5f285e37a511ac2e26fada2abc04f154c576814  supabase/migrations/20260425065253_1cf9534c-5899-4fe7-b141-1efa4af59364.sql
a0e287d592eab93d86ac227f059b8de792dd148b8fcfdc2fc4da60ad20d3c60a  supabase/migrations/20260425065411_2d97fc12-c93a-4fe8-8390-f600bdcd0a8e.sql
b00ad76000719fb0ae1e8760ecb2d10be21b16167ed3d26f83117721abe9a22c  supabase/migrations/20260425065721_46b1e421-3f4a-4c25-92a1-2303a9b62f17.sql
bb98a50091dccb409f77d63ae47b8857764eefbb3fbd86ac34d85aee7b049f28  supabase/migrations/20260425065859_1c3b8215-41da-4dfc-8980-51c477aab137.sql
1acca4f7b293dc3afc265043bbcedbe24d8d580dec39ea79fad95d9fbbac0f82  supabase/migrations/20260425070024_2d21e9e5-d9c3-40bd-9e89-8c0cb57b1b89.sql
5fdb4a49d43b93c0ffd0569463c7230adcaccb8b55f46621c611fa438ea52991  supabase/migrations/20260425070206_5ca62247-a0a5-4d43-9b0c-f98f32d7c8b2.sql
635e353aff74ab5ef560fa9555799759586eea14e6da6cff07c123f9457a70bd  supabase/migrations/20260425070329_2f86a51a-34ce-474a-8d6c-689eb4d3f19e.sql
a3c07aa2ca9a1dc1c90e0e0241d0ed70377e31895e56bc2b262cc161a94444ec  supabase/migrations/20260425070428_6d75ec65-eb53-4cab-aa37-1da543737871.sql
c38123170e85457d3ac51b9f37d14ea2263c54664aa5495421eb3d672291cab6  supabase/migrations/20260425070532_cfffcac3-2e12-433b-a39f-5a857f406ff5.sql
6c0594fb419b303ccec35e2476e2dcfd31ea28d43c0ef92fcb3ee740f5fa213c  supabase/migrations/20260425213528_79ca89aa-6eda-4476-95d8-5484c46909c6.sql
5286c6c0ae35d08876b7898b5b5251e23f6b31459b3e1a0e476b6f6b96128767  supabase/migrations/20260425214216_1dc01ac3-a24d-424e-a1b2-7071100aad3d.sql
00173fd879ca9371cd37bd428309c61f4f54db7714e5a11341123214182c81cb  supabase/migrations/20260425214432_b04e4779-ba9e-4b7d-93d4-c832baa8738e.sql
76d268a8ab0667310eafea0b7c71b58981773ef1fd9ed26d4c9fc67c05b78f3b  supabase/migrations/20260425214555_ca2a0244-f0f8-4ad7-8449-a812ec11bddc.sql
6dbbd45cd9e27725bd4a59ed9dcea49d16181e6f8130f478ed4d3ee684dfaf6a  supabase/migrations/20260425214741_7dc461b8-eade-43aa-99a1-1b3ed8fd505e.sql
61f9af751ac6060fa51781b35160346c64fc8457763a1ab93530d63f2a8628b0  supabase/migrations/20260425214948_e211d783-94d2-43c6-b1bf-1ba9e8b22fa8.sql
09771f59498fadcd40e8d98431f846e25364b58f3db87c2a39029ff3e0ddc3b3  supabase/migrations/20260425215101_356ad610-385e-480f-947f-c3a811c104f1.sql
cd762b0dd99ee3659b24fe1b63ddd95d3c88566180510ceee75ff74039bf0947  supabase/migrations/20260425215204_db0f4bc1-5e6d-407f-80f3-e6c6d052d0e3.sql
07eaef05ec43a787c5625fbe3c82b5a21ee4dc2e6a572f8c7a14ae14e49b5416  supabase/migrations/20260426025315_167d6dc6-5e89-4260-9a2a-28aeaa5bd6ef.sql
b324e9cd80b92ec68160c0ab9216d188891de88899ab1f38566a2cd43db15cf1  supabase/migrations/20260426025450_f1bfb3ad-ce73-4ad0-84f3-e44095938c65.sql
9e00155581bf017009004d77bb4afa7fa519c5f2be7e9c258f331522c5beb5f6  supabase/migrations/20260426025641_1f80ebee-c14c-4134-af68-26ecafab48ca.sql
71d8b5458c49aff9d2d0b370466c3eed03852e00b23c9cf953064e805ab61d45  supabase/migrations/20260426025758_51a19310-6fd5-4565-8f8d-b3a7137dc79f.sql
2d4d699fc7a9e35eda8c71a9e54bb3544716a0a0763bd374936481ca7799b09a  supabase/migrations/20260426085223_69826bbc-e77e-4ffe-b695-46e0afd1e139.sql
cd390ff79d47fe9fecde1dcf5a87032d418c463ad47c75492da55df4f9178b48  supabase/migrations/20260426090048_f2d005af-7fe3-4d3f-926c-7b3357cf083c.sql
dec7a4748b3d41c017867de111b88a9ecf918b0e8dc0e874a10836a800c6b2b1  supabase/migrations/20260427231448_52c2783b-1e12-46b0-9bac-64193d05fe43.sql
b04562575b53261846ec3db5121b09aa0264fb43f01def5adad30d2eb8a22856  supabase/migrations/20260505222500_e3d2c748-144c-4618-84d1-af2f8231aabc.sql
d759537c1957b3ff748af6b566ab28a4d54f6a985c76f0821fb0bdd33b8635e6  supabase/migrations/20260505222544_89f78873-272a-47c0-aea7-f4eff0ca3921.sql
d2e30735effec11816dc318b5b9c2a3604dde3e08b316b2191764d9a459594cb  supabase/migrations/20260506045232_a1f46d87-8806-4646-ac24-d781b71291ec.sql
bf3a157765c4b427c43f6e7b3d1dd224b3450ef28fdb1701903abb6c8811ec8d  supabase/migrations/20260506051935_509190cf-52e3-4620-960c-ebe64cf1311d.sql
4c3784d2fd6974a6180697d8d6eb1f854d5b0fb097fbe25f876bd6b9a3f1ff35  supabase/migrations/20260506052159_dc3c82bf-f73d-456c-9fbd-24c3ff121460.sql
03224a1b89584b1122a6f0266b573605823f55c47040774f16b37100a0ebb426  supabase/migrations/20260506052652_e3ecfd72-d5b6-4715-a37e-8fa98ca5cc2c.sql
62ff06b1d76bd33662cf9b19cad61b747f743aab07de8614121397f112804def  supabase/migrations/20260506054353_25532c45-c133-4172-adba-05a7a474afe0.sql
e8ac477856ad49e0c5354918fac57ecfe3c8f8b6845838d6bc024768cb169ffe  supabase/migrations/20260506054853_7997cbab-f249-4c3d-8ea5-69d7882bcd46.sql
73d4efcdbe7d5c7f5450f4e95ca20af4cdcb48711370be179d288da4fa764ced  supabase/migrations/20260506055056_0c98aaba-0f33-4b30-93b9-79fcd4fdeba2.sql
296917deddf0f8da01e7606ae2273f14a5ec3c3cbac3cfac43b74cd20b980a7e  supabase/migrations/20260506061750_0406e551-f9f3-4352-8f5c-092c786c08d6.sql
e0605c28e90fa4cdacd7b42944f0b49bdb81071b2cc7e4e25a1e4431e1d152c2  supabase/migrations/20260506143057_a6ec21e0-21df-4310-b79d-bef61bc5a2df.sql
2f0924c69f20b965c3fff4737d45bdc24be0c99acc2071065992aa0853ef01f3  supabase/migrations/20260506143402_aa08ab09-c713-4d2e-a89a-2cf270811b0a.sql
3302b3fe18d3c3312195a53d7319f107031175867a9bcfcfdcebe430bfff2c32  supabase/migrations/20260506143640_9054e204-d2b2-4a3e-86ee-c6e036225e15.sql
3ab4226ccbc1690af5c17dad72f2dc450d5ba3ee736e369199e47b60db7ed140  supabase/migrations/20260506143716_6ec64f9a-6a1f-47ba-848b-4e034bbe5b0e.sql
6c85003a367b8fa2264fe5170e5d739c75c8d6c65b384100cb182c2e9f1dc52a  supabase/migrations/20260506150046_79dbda31-8ed6-44b8-b8fe-6626f21d0e79.sql
f52f3a97327b37dd73b9c0e3b45633b18ca45f4880088ecd71ebadb3337484c8  supabase/migrations/20260506150112_c5e68290-40a5-4327-a09a-71a8dc9427ed.sql
7d505545f98240475663968b92b2f759fe8393252c137db62cd48f54c75c3ec1  supabase/migrations/20260508075140_f544bdaf-eee7-474c-a74e-a4fec2ed1f4c.sql
091add43febe8a1fe0e561924dd62554f23f6b226cef0d0527944a0ce9fd0211  supabase/migrations/20260508075210_91991af4-7dce-44eb-b6b7-3fb6293dad18.sql
a06dbe6e932bdc56581cc888f7d471b4e35c7066a0d87ef0603a3edc270e737e  supabase/migrations/20260508113658_76866206-5b08-42a7-9107-d428ace75762.sql
357984496831d6393552246f50c0ad1f9010b8fefd658654a8afabcabbd84989  supabase/migrations/20260508235510_faa3ee83-6fae-466f-ae4e-8adcf9bd898d.sql
de7676191a603ebfc25a42039f3ea62254b350136c4ac5f4a50c3efe9d828138  supabase/migrations/20260513235750_3b1b20d3-067a-4e53-b2a9-efd5fe355177.sql
e9fc782d3fae79364c2126e5a42011858dd6386d70d2c5dddc143417344c089a  supabase/migrations/20260514055255_b0e50809-0998-4eba-b1d2-af73ca95a8bc.sql
00f34fb8c8f8609ffde1e6efba6f6084db5f9984bc46f222f579cf5ac40c507e  supabase/migrations/20260514055458_19eb1d76-d9b9-4441-9d2b-05f707e5192b.sql
7eb5b5a4bb699dad2f6a811be9f77a09c799a7eaee822a41cad14e71c5296531  supabase/migrations/20260514055514_b6e98efe-6e30-4750-af2e-4c865fccf7b7.sql
4923d9943f4fba3b4772a4268370b87547a6829a047d666ce77bbbd3af6294b1  supabase/migrations/20260514055529_34f4a1fb-68c7-4423-8e45-60f279beb81f.sql
60f4a95182b0ab91e6a21d6f9c278d88cc247d6bc3b7de75daa3a3083e806740  supabase/migrations/20260516214342_d7655bd6-d5d4-42e6-93ea-ecba505d2881.sql
cccaaef186715cbc73100e882856243abb79409064d9782a230e7a2a45eeb486  supabase/migrations/20260516214359_9ccb7fd3-d8ff-47b8-9c61-416856510376.sql
55f8f6137cb1963e9ef9f88a55f657f5bbda0583c28b2c062d8ca6372805c9ec  supabase/migrations/20260516214722_4f98aff1-d4ea-4386-bbb7-f4571f4fe4b7.sql
e0a8d79c535778631674d414652b6188ac901e587f3187d40e65197bf4b64f6e  supabase/migrations/20260516231755_85be0010-4134-413a-b44a-e5ef29123e04.sql
24f383eb12f8ecfc77acd438d2ef14296ff79c461755493368bddb100b610a02  supabase/migrations/20260516232212_eb35588f-3eb6-4eef-9a53-841a941bf993.sql
1e1c7af31aa037a06a2db115bf6f77ad4b8efc921a587931e833fc0dafc02a43  supabase/migrations/20260516234324_b0eff893-3d05-45e8-b3d8-a37aef675c84.sql
db00df7359a4b1705f00e0a7790ddd86e659cdea7dfe18e26e6c7fa2b7a0c2c7  supabase/migrations/20260517004419_aca4926e-b72e-4ff3-a19c-687a640148bc.sql
c3d66796ad6d2ef4f446555a959f5111de550f52f1e3856b8307fe9ecbfcdd56  supabase/migrations/20260522144122_ebd434e3-effd-45c4-9bfb-d13c21c4c590.sql
0595bb6f72e5ffc446eaf4eeb4983153c5c34444f92ff2e1c11e7f59920a3060  supabase/migrations/20260522145032_153dc4de-db7c-460c-880e-d8401271587a.sql
d5970bbeececbd3f6fe48aa24ee75b7a9b8527bfa14f499e966bef815f4825d7  supabase/migrations/20260522161554_efc763dc-dfba-46ab-a6fc-7be7f0dd0a73.sql
dfa571f18e4eaf758a8b94489de6384d490346591467dce3f06712f61164c31a  supabase/migrations/20260525084631_e575f727-5d15-4b5f-a0d2-04c938c4e2b9.sql
c876c1d7be1ed1bcf5fe16adc9f441616478c6a6fe907bc2062317b8b8aab516  supabase/migrations/20260525121341_df329458-1f91-4d1e-be53-d0beb3b570bd.sql
5bd5d1e5d72a8673dbcffdaba610499074ca3c957adb20d8f088a1c5269ecf3d  supabase/migrations/20260525143221_7476460c-5dac-490e-a552-26cf201f0f59.sql
4397692b76ba8b46377b62e1f2b6a76de4e20e536670a432e366a71b3732257d  supabase/migrations/20260525144652_387e4121-76f6-4113-889d-0c4b61774015.sql
b4414fc8ce5e1cbf94c89eabf8f393504abd3cc273d7bd841b44cbcfe19043fa  supabase/migrations/20260525231318_36614ad5-71b5-4bc0-a3cd-e805c84346cf.sql
8e7eda35be53147d98b5b145e5611add42bfb499379caffe0dd061c4b4f45a1d  supabase/migrations/20260526062031_45eb041c-f90e-4dd4-a9a4-98c7213c953c.sql
4277f77e784990df641883138a5fea92f447dc170ccac1c42ae54600c36885cc  supabase/migrations/20260526074442_2fce4b6a-3930-4836-aac5-6acef07de663.sql
67359275626e3469b8109a5da0fbe578c1648545493ea6614ad44199f7e6bfd5  supabase/migrations/20260526074619_202979b9-1cb7-4a8a-8897-d1c6505fd0ad.sql
f4cc38a998f00691d543cbf4ef884f49f4baa0a5fd3d8c11c58bf14616091336  supabase/migrations/20260526081514_7e11cf32-cd25-4811-bbaa-1007e42c1c73.sql
a97c5976022d02a948ecf66065068e64c870b6af3011286df50232a46dc8f573  supabase/migrations/20260526081529_65787db8-0f9f-4e75-97f4-058f71c0031e.sql
47878cf73d8dfd18dd9e2a7ce472450f5fd45659d6107014f0e27e19acb24d40  supabase/migrations/20260526084059_cbcf5841-558c-4d0b-9990-9dac889f7b6a.sql
7eaa187789f850eee9cec1b336db6a02a21f810e897b79c385149870406175d8  supabase/migrations/20260526154602_01bdd8fc-d770-4585-ae9e-39017400b718.sql
ca24743b50069bafb67b9eb4863028521eca968380a85ac00bd405ca33e7ccc2  supabase/migrations/20260531035131_686d2d73-0fc6-4a25-9059-b8aa7f1e8341.sql
821b68a02d9fc2b364e1f27f5ccc4a6d3a1e3da37514359d9c0867b7c9ad4dc3  supabase/migrations/20260531042141_ef0b5a24-3ec5-4cad-9af5-e4813fea2723.sql
39e2bacef70939a6dd137857a34c4938249d080df2f2510b9ce79ff7b3c4c221  supabase/migrations/20260609065518_713926f3-1afc-4c76-8b6e-63fbee74d2c2.sql
82bdb3476897a4dc301c855c73bbd1b0c923acb1bc57597c1fd9c2188e13f8cb  supabase/migrations/20260616092639_ba99eb7f-46fa-4aa5-8e1f-3e6dd439ba6e.sql
4c7ec5b813069116147d3444f930d4a11e2d757fc783da9c93d0fd1b2553160d  supabase/migrations/20260616092833_d43ef49f-8619-4ee8-929d-3dfe34b3494b.sql
1a22a7246ff6b512b5025046178146b9349d5ff42093bd103bc7df1c918b86cb  supabase/migrations/20260616092902_b24b7c71-7f20-46f4-8f49-7357d8ea081c.sql
518cee6f6a732440583adcd2fa33450f530b8d0bc4fb297de22d4be45ce5b95e  supabase/migrations/20260617204717_bad2156c-cdb3-473b-8a76-c4fadb9c9c49.sql
da2afe757734e075c37e97323af67752767de2cc7e84f1ff34d63dd30dcaeaf9  supabase/migrations/20260617205624_4e4aecf6-aadc-4dcd-ae81-0ca8a7a34a19.sql
1ffc211548d4352b94fff690da85f4078db85ae6c3b58c43539cd3ebd0bfaf16  supabase/migrations/20260619195247_0e02527b-91ea-408e-8040-f3a1fe912e06.sql
1df3a3b5bb7ac1372fef772947a5f1e6304c330927de864761d64f3708fc66bd  supabase/migrations/20260620051946_5373efaa-9f24-4b84-b8de-2655813e1f7d.sql
74d3bb7352814f249420fd8f34a1d430019d031c6f18713a012fbbe94f8f805d  supabase/migrations/20260630164748_045ebc12-3075-462c-9f20-87b4e625590e.sql
71e774b7761f97e12b5989ac92b120021850825fb8798b486cf75d0be81f79e5  supabase/migrations/20260826005336_c1ece1f7-6520-48b3-9f7a-b11116890882.sql
df4be79221c50db86f90652d93220644db6fdbb1ef3a9eacf795aaceed9eade0  supabase/migrations/20261204055000_effective_section_permission.sql
ef8f3dc34afb965e5d46a3022985c1fa6724ca2b0ccba17a4295ba9f12c58a3e  supabase/migrations/20261204060000_check_section_permission_honours_overrides.sql
1fdb7c2d6dd0a131c6bc8f1a4a2c57e5939d8bd469ccc61f36da069f58dacc7b  supabase/migrations/20261204061000_permission_functions_search_path.sql
2fe4a44e4f56d2a79e51180f99d92ba1bdf776e8c7d2d529a1da562fe8de331a  supabase/migrations/20261204072000_missing_objects_tables.sql
6e1662b625d169ba922b99b7984b63cb75676bd0c50f9a81ef85b67451d2cdb2  supabase/migrations/20261204073000_explicit_deny_guard.sql
c803433d6e561f2767f5a78ecc80c1387c690593f3fe6c66f9b5dd77eefd3e6b  supabase/migrations/20261204074000_role_section_baseline.sql
ea28620d364ef5094823d2b3143582dfda1ee35599aa7497dbb0b285b8f5ab2b  supabase/migrations/20261204075000_save_user_permissions_rpc.sql
7181ed32a1185b9b18a2e35d43e53cecf8a7e9c44b85a111d4a9199585c9ca9a  supabase/migrations/20261204075100_missing_objects_functions_triggers.sql
4766112725a295e6bc0fcc8fc5c060799e2add348f9cc824d790fe04162e67cf  supabase/migrations/20261204075200_seed_permission_catalog_and_writer_allowlist.sql
02830a903969fd8a6f50efdceebb71dbb9f81d421fea797f6cb74da45ce4443e  supabase/migrations/20261204076000_sensitive_access_count.sql
cbc0d0de56ed9cd2332237004f92333be3743bede7251fce3f5c4dc8e950acea  supabase/migrations/20261204077000_remap_orphan_section_keys.sql
166174e6662ac48fd1f93276d04074b616938abdd3bda5f99a74e4377bfabe12  supabase/migrations/20261204078000_seed_role_sections_test_tenant.sql
fe62cc1dcdb104bfb6d2ea0653d95c8f8771e73fac71513927c895ebdae52635  supabase/migrations/20261204079000_function_permission_fixes.sql
2bd26e1d9bdfd46d9b8f44919419177a003a777937d8ab7129d7a51cd0c811ad  supabase/migrations/20261204080000_price_list_section_checks.sql
557f96e1b0afd12aa788ea34558cf82bed62337ef4c711720755f56a1646eda8  supabase/migrations/20261204081000_open_tables_section_checks.sql
181d7cbddd9589d6e786b189c205262c9fdc1357000c12dccdf29a1449a35db9  supabase/migrations/20261204082000_my_section_access.sql
4abb9de92f0a3ff2be09d74f5869a93d9e6d83d5d70b348a8beb22ddb4dec0d4  supabase/migrations/20261204083000_narrow_viewer_role.sql
f30c98486aff0af475e8c6ce78d9bd91169d099893d068dc8862b55076708ced  supabase/migrations/20261204084000_save_user_permissions_tenant_check.sql
868b9f6551f7faafade9ca00828d9ee5c316e908fe33b1e3b2e35f5916cd487a  supabase/migrations/20261204085000_definer_tenant_filters.sql
21192aa4a3023bd0adb758ede0994629e22bcf96caa62c36ee6ef00054f2463d  supabase/migrations/20261204086000_company_settings_section.sql
a25753bee8f4b27bb0c1df7c35563e30419cce2c6d20fbff571d095ed2340e22  supabase/migrations/20261204087000_company_settings_accountant_read.sql
3e42776bbe56833f67fcefb5f6a3b52cb51f32f8096c36615bef6a6d355fcf0e  supabase/migrations/20261204088000_financial_tables_read_gates.sql
6a14a77b4f151bef6df5446c6ccb143f8d060ba456d0fa542e95e44db165eecd  supabase/migrations/20261204089000_revoke_public_execute.sql
6b269230e031e1ac0e6475fc11fac95a1b9d9950dee6a4e533ec7ad4974df568  supabase/migrations/20261204090000_remaining_definer_tenant_guards.sql
6d3084c189a31b4b44ccb2581ffe9a2cd209b09662fe819045d306fba3377751  supabase/migrations/20261204091000_drop_ambiguous_returnable_overload.sql
7d2049fecf8a14cefadf3360db9bfc3d386eb4cb935ff9893e63e2214dcf6c05  supabase/migrations/20261204092000_role_limits_schema.sql
f54195555f78299c969b29de4ca4583e7272711fd962fc636ae0d7123cd8d681  supabase/migrations/20261204093000_role_permissions_page_truth.sql
4cfbd82bb77c02d9d0b5bbd8ffeac706aed85abfc6ccacfd469c2157ed857cf6  supabase/migrations/20261204100000_guard_profile_activation.sql
d22c1ac727bee0706ce2bf1cc2b4ec19ff608cb843853fc386f9c052b56862d4  supabase/migrations/20261204101500_restore_snapshot_source_file.sql
f926eb25b7bf3c2af6d6f289a0d4c53e7e18c678216016c527e9909b5f74ee39  supabase/migrations/20261204102000_restore_snapshot_log_integrity.sql
9241b18c61bdb633cc99acd320851b5c1fbe7a1f9583d204b6b1343cdba69f36  supabase/migrations/20261204110000_set_user_active.sql
6ea8e2d20a9a471ef07d927a6a41c4089f34b0b0b5a16da1e2f9142a3db0bf09  supabase/migrations/20261204113000_approval_records_insert_guard.sql
6131fcfdd179e3146d37d97212008c126275cd04d1fce25c41bb617c7493b764  supabase/migrations/20261204114000_journal_function_role_guard.sql
a5fc4269182e10ca7bd91ae923357190e35beb054782401fe3ef39184d1db246  supabase/migrations/20261204120000_fix001_chunk1_customer_profile.sql
036f90de8ca9390a1bcb926be9b4179135eada7577454292ff01e6571c0efff7  supabase/migrations/20261204130000_fix001_chunk2_line_item_reads.sql
b05b2e3c3a19e6f6801dfd08a4745cf00b9913418a8e94f4ecdc8de8cf8aaaf8  supabase/migrations/20261204140000_fix051_revoke_public_function_grants.sql
13bac9ba5f5175bd43b7d16595485d260f8eb59b77a32bf7c431471322474ae9  supabase/migrations/20261204150000_fix050_active_check_on_every_request.sql
57d5cfed39a816f653cfb6b2ddd07998b56eb3bb88ab38a47cfa17e93178ecde  supabase/migrations/20261204160000_fix001_chunk3_master_data_and_attachments.sql
f442022ddb2ef9f4c4fedaa9f8cc670e23eea53bebd339452cf605a4a255fb63  supabase/migrations/20261204170000_money_field_permission.sql
dbf8fe89edecc86306d11a615279199f0ec2bc52f68027abb66bdbc6c4f3182a  supabase/migrations/20261204180000_fix036_journal_functions_service_role_only.sql
133c876f46f8142c0433554fb538bb042a6657705800517a37f330c191b1fdd1  supabase/migrations/20261204190000_fix035_recalc_account_balance_reference.sql
d3b54861c7e4c1ea795b49234f5ac0afd9e05d0d09631844f7ece118ec42c95b  supabase/migrations/20261204200000_fix034_void_invoice_tenant_and_role.sql
c49f02e43cb1d77a72e24262931c558707e5e41d842843fba977611a8bea39f0  supabase/migrations/20261204210000_definer_sweep_tenant_guards.sql
b2becb1e8e5a35adeecf38437330d77469e11191360c100783427079b36992ce  supabase/migrations/20261204220000_fix036_revoke_journal_helpers.sql
6d4a97e9e8957f1e83a1b4da4dacc974ad089ecfd4a96d4e5eb1d27d155f08a6  supabase/migrations/20261204230000_attachments_warehouse_delivery_proof.sql
9ff1d00fc67075bf8f7774fb163dd643767c4314a74462fafd04f20915087d98  supabase/migrations/20261204240000_definer_sweep_pass2.sql
0bc3c592387cc3dba83bcc99e68d1837977048f2e2827d6eb423055080350a41  supabase/migrations/20261204250000_fix051_regression_is_active_member.sql
1f368bc1efaa1d87007adcbfb0ef184397ee3e35d9466b67f78fd6d2fc907f73  supabase/migrations/20261204260000_definer_user_id_helpers_self_only.sql
c3cf8e6555854a2335bc0141e38d06c04c6cf91f3a5c66f98b7d7c3cc5d2ff27  supabase/migrations/20261204270000_default_privileges_functions.sql
d77fc25bdeb2192dcd9534836a7314aab5656112e81996e36bcff18f3b1ebaf3  supabase/migrations/20261204280000_fix044_item_tables_follow_parent.sql
4bead87f85d7b1b3225d13401f42fe00c32095dbd5dc999a1933720694295e94  supabase/migrations/20261204290000_line_items_follow_parent_section.sql
72e6047f3e3c1aed369bb0b1dbf38d9d5bb486c094fb8e39438afd4af9ba1c8f  supabase/migrations/20261204300000_fix035_recalc_role_guard.sql
c5e11c349e5f37f105563c62c9004f4ac358dd542d5bbd2ea26f1d317bd9af87  supabase/migrations/20261204310000_fix048_quotation_save_section.sql
e261ab7323df44215c3178e814754ce7ddc8097e5e21df1747897bc3309ce50c  supabase/migrations/20261204320000_fix019_linked_delete_rules.sql
0bcd01cbbaad7baf5c8b1d060947dbfdd596192930458106a305df4d7e5431da  supabase/migrations/20261204330000_fix022_approval_requests_read_and_freeze.sql
bd05fba4e272e011b957597e6f29a75d93a4588fcd8688387ba24d75948f6573  supabase/migrations/20261204340000_fix022_resolved_requests_not_deletable.sql
f6eceffa9135e2cbda74812e6ceb3c2bcbe099f337706e3c924130eb63cb585a  supabase/migrations/20261204350000_fix022_chain_read_scoped_by_type.sql
758dd0a7bd0e8bae93f979cb611ed2d4bcb11772f7ed3d8e1a68e10b7d70e49b  supabase/migrations/20261204360000_approval_insert_state_and_ppi_atomic.sql
42cbe1ed1ed7b8cc7a752f69d7eb1025ff827c6842df71315d9cd126b03dd99a  supabase/migrations/20261204370000_fix079_freeze_posted_document_lines.sql
434ef3b50de9f0a3a453ff46ba47951f086abb46fe731eee3e5a2832be31f154  supabase/migrations/20261204380000_parent_doc_status_scoped.sql
75100f445da2aa4149c73fc1a226dc9ac20c2e0c1a3dad829b453902e427eff6  supabase/migrations/20261204390000_parent_doc_status_service_context.sql
d25e52bddc1149a60cd6edf253d15ca55f3729130ce34d164358a64e8aab9bc9  supabase/migrations/20261204400000_guard_private_state_functions.sql
9727202ad10747d7ca7e41a28f48f98671475f10fdaf38d4d8437561e655bf3e  supabase/migrations/20261205000600_document_numbering_counters.sql
b1798387a697f33f35a114f6d909e6e4492f62df3f9643957af1f7e2e16a37bf  supabase/migrations/20261205000700_document_numbering_triggers.sql
03447d4601ffc72b8d71b6e080f8e3056fb9bb3d0c34cbb2ccb6556ae9ceda4a  supabase/migrations/20261205000800_doc_number_uniqueness_per_tenant.sql
85c1177bf37f819a405215d9753a497f2bccddde2d531d53808d71974618778f  supabase/migrations/20261205160000_add_period_reopen_and_tenant_notification.sql
1701a081bfb38b7140b75fceaa52f6af7310550ec19e0e88b0ad4b8272c4ff90  supabase/migrations/20261205160100_guard_credit_note_overpayment.sql
fedad2fcca525838672d157b053569d368b393d69494a14a7b8f0b8e12885759  supabase/migrations/20261205170000_cash_register_balance_single_source.sql
85001061f2c8c984a319286f9b5ac034344f7b28cf91a441aa3597e9d548c823  supabase/migrations/20261205180000_set_tenant_id_default_triggers.sql
40924862987f559f5f217abce501be81dbde9483ca189b6dcc0ae5413265ba23  supabase/migrations/20261205180100_policies_missing_from_migrations.sql
db46e962814296e72a27438522c83af01549907df8cfe8c06dedc28776bbe349  supabase/migrations/20261205180200_disable_old_number_generators.sql
0ff437cbc8224b87ce702f28fda87f11fc893f7e2e2fb2cbdf361244000de37a  supabase/migrations/20261205180300_constraints_indexes_defaults.sql
17f649f97eaf7c52cadfe49bba51c926e815accff696a80075d631f003949f19  supabase/migrations/20261205190000_customer_balance_single_source.sql
23598f952a3a7b39b7880b1ab65ef0bc46a338a54f5771ac8415c019a2985ac2  supabase/migrations/20261205200000_supplier_balance_single_source.sql
c2f2957cd68e07350eaa37266cc498e2a9cf7ae792cf173127b70291cb5a998a  supabase/migrations/20261205210000_account_balance_single_source.sql
548bee3a11cf84c72646a220ccdb1e8836a23d8728d82dd3b93ff5be7f404c5f  supabase/migrations/20261205220000_save_invoice_with_items_live_baseline.sql
1ca528680d32156d9ddedf5e6bf5b22e005d162f4c2333147eb0d853dc40c298  supabase/migrations/20261205220100_cash_invoice_auto_payment.sql
338f297d3d8d50577b4c96ab27695ec824fbfc64612ec3448a9ea1f4ca753596  supabase/migrations/20261205230000_cash_invoice_register_link.sql
9aacd049b203ed564cb292df78ed03158e96ae4312e0cb919c35934b6a84cfa1  supabase/migrations/20261209125000_repo_sync_00_tables.sql
3cbda999d35193427f2368e4515ff1fa850a44baa19ae6fdef654773b27d1082  supabase/migrations/20261209125500_repo_sync_01_columns.sql
eb3d00e1febed8c064e8b3892df71d8db7814ca6e375d97e690a542b8695c7ec  supabase/migrations/20261209130000_repo_sync_02_functions_missing_13.sql
a632047a5c0d23df88a42500c731980b7b53a6e71cbddd31fe37f07692d5fa15  supabase/migrations/20261209130500_repo_sync_03_triggers.sql
ae29959a53ff645531d532ee277cdabefca636f19291d4454a66fb7dd7ae888b  supabase/migrations/20261209131500_repo_sync_04_functions_stale_32.sql
875f5e096d2caad245113b5db5d17003625faaf6d41f210267a21de9d633b888  supabase/migrations/20261209132000_repo_sync_05_get_customer_statement.sql
4b59da24b5517235f21a494a3893015cb396514c0a8019d8bdfee496d10bb7c7  supabase/migrations/20261209140000_repo_sync_06_prevent_posted_journal_mutation_live.sql
64c82c8dacfc0ac6400483e01420ea9fd727323fdb381ac7fc21715f21750049  supabase/migrations/20261209142300_invoice_paid_amount_single_writer.sql
118d92e3a4ce49d92c930da6bd1159a633d9dcc54d1f8af518169e883ad463d8  supabase/migrations/20261209144000_cash_movement_from_expense_approval.sql
544e46e211dc4090d7547b7c2257e42e495fc6c5006db042e02c0e22ad975b49  supabase/migrations/20261209145000_invoice_approve_permission_guard.sql
78ed61a6cc79b9d2d593fd9aedc0ecf4b9265e1bec6663fe1657343b4cc6bce6  supabase/migrations/20261209170000_accounting_posting_atomic.sql
93e6ae082c6d0247edffb9c9ebc4c95362900ab5beb87229cef57d0bc9e6598f  supabase/migrations/20261209193000_repo_sync_live_functions_six.sql
971bd6caf42147e0eb8d17adc7851bf580a05886504058d79a530ebaa5799112  supabase/migrations/20261210400000_revoke_anon_on_public_sequences.sql
24dbf823b359af2e42f1ec40d58bce23a6e1cdec3f2bda80214328154e4fa266  supabase/migrations/20261216090000_save_role_field_permissions.sql
991af62b56ed3a2926f2bcd6bed29cdb9d6f2b1a70b88a72256fd0521ce5c9cb  supabase/migrations/20261216120000_fiscal_periods_ensure_current_2027_2028.sql
f7124b5a488065e56e7550e6361eb64adca9cb0d11b370616af9f8e647d196ea  supabase/migrations/20261216120500_role_section_permissions_whitelist.sql
3d8c382b6f6e91677d85937614cb044d5271173d1a9a5aec84672d398c437a05  supabase/migrations/20261216143000_field_catalog.sql
ac5f31ac558c0fdd559f7ae949b5afeae8c1f5010ec1e6487507c77b3c67212f  supabase/migrations/20261216144000_save_role_field_permissions_catalog.sql
bcadca820364491c8c973e698090170c7de9e01b871859268bb7170f98d73967  supabase/migrations/20261216145000_dead_field_rows_report_only.sql
635f453d5989816fafceaac1d2b18b44e2dac883755700275efee2e7a10e3a50  supabase/migrations/20261216145500_field_catalog_reader.sql
7af1d25212c0dcfc0201e2a98323432c6ef6ec1c617a5a8de1c3273078ca7ce4  supabase/migrations/20261216146000_field_permission_reason.sql
9228ab3d38a7d364b859eef2560a270c7d2a67e30e8cb739010d0a6cbc283797  supabase/migrations/20261216147000_seed_role_field_permissions_on_role.sql
f84b378ee335d82bbbc87f5eb1e7d5f2f5d782e38c7a52a005b73cd8ed2892a4  supabase/migrations/20261216148000_backfill_field_permissions.sql
5561694b97871dd7b653ca21f89b760fd948ca6b8bca3b00cbbf961fe7127356  supabase/migrations/20261216149000_seed_money_field_grants.sql
7c1ba4f056f040a34375ef67821040bb90251003c403364bb4cc3e96d81ba854  supabase/migrations/20261216150000_fix_new_user_custom_role_assignment.sql
4ecc9c3b1e8a0d1672a55e95d5ec7cfad672af834f016d019830bd821229329e  supabase/migrations/20261216151000_invoice_money_rpc_gate.sql
7a15397b552cc9abf1fff8c34994add46dc7966f276cc8c6561259845de718e2  supabase/migrations/20261217190000_tenant_appearance_settings.sql
41c22d875d28f45e8a0e7b0e70e05dfe73ee7f8b4df28e1b7f0589601419fbfa  supabase/migrations/20261227120000_app_denial_log.sql
61aa19008bd762a6415c8f6daa987a876ee62da7c616e2ab8a3d4cf164f0e5bf  supabase/migrations/20261228140000_h07a_post_document_atomic_contract.sql
d732f209def3370d5df29edbef36bb1b7ea17d035586cbbb994afe19605a7efc  supabase/migrations/20261228143000_h07d_recompute_balance_active_payments.sql
5ae5e6d714cacc2ef29edceabb5d1f339c42a036b0b51deb520127ef78332543  supabase/migrations/20261228160000_h04_invites_and_overrides_audit.sql
d961efca7795f49fea39c8aa09bcfa46a3603ba7a7460500079a53cbe722c13b  supabase/migrations/20261228165000_migration_log.sql
9ce8e3d9d002630e3d8b08818ebb19cfd9d39902aa489d2abae036c8eeba8e48  supabase/migrations/20261228170000_h21_backup_ledger.sql
b15a7df9bfd91c86d81bdb20cbb282ddb8bd78e16004c5f328440f89cf849484  supabase/migrations/20261228174500_h03b_limits_wired.sql
4a6aa63c79f9c4dc57fcf9fc6f2de3a2ffe589a92926d8a2b2d36f80eda881ea  supabase/migrations/20261228180000_h08_doc_guard.sql
502ea7e89efb85b54882d0903d970b1114c4d4fdcebf520d5bf3a815c4dc1662  supabase/migrations/20261228181000_33_stock_guard.sql
64ff969140e6a5d6949b012b3ce8c72f9f015476dc5d3182f7c02b1a923e5bdb  supabase/migrations/20261228182000_h15_quote_counters.sql
06e7981dced15fc925e3017c430cbe6a3f3a50a9028570843b3f9c08b59bade0  supabase/migrations/20261228183000_h15_quote_single_path.sql
ffa2d894c03769fb466074b376a66cc66c38c0c333114ee9a4f5cc516c721d60  supabase/migrations/20261228184500_h16_credit_note_posting_log.sql
b3c9ea0f90a6ca6a613b50e9e8b50c5ace49fb616d4103a0fcf5862850690078  supabase/migrations/20261228190000_h13_three_way_gate.sql
93cf68315cebd168432aa3bf24fb0b98f29190433f904870f75bc50ba623b1c4  supabase/migrations/20261228193000_h22_ops_alerts.sql
6e48da837a0e0f36ec75367679854e854fe01d634a52f41279bac6a76a1dbc90  supabase/migrations/20261228193500_h22_ops_check_cron.sql
bcd707b378932b7fb2b67aed7454b810ea6f1b667f7868aa76d448c2bb155321  supabase/migrations/20261228194000_h22_refresh_mvs_cron.sql
a33964429d520f106d5fa7851e318d64237528cb6866325a774bb8deb9cf483e  supabase/migrations/20261228194500_hdate_a_invoice_date.sql
d84fc4cff75b20862c22dedad970ba3b005e15387673f852eb6e5e6fe57c1af7  supabase/migrations/20261228195000_h22_refresh_mvs_add_customer_stats.sql
ad96c0ed91e565fe876f3f7df7142213f6f0f0a68dbd8b66994c76fba25352cb  supabase/migrations/20261228200000_h22_audit_retention_5y.sql
fa4137e28a51587c35d2384f616f59873dbb33c01cf13708bb589848f2149e24  supabase/migrations/20261228203000_h08b_void_invoice_lock.sql
037429ac79e0ef9386349bc6d7eeb60370642ab1489626b30eab0491034ffe49  supabase/migrations/20261228203001_h08b_void_invoice_idempotent.sql
d34bacc38e063b3546e49c25e6ccb31a73d814d5de6ff79164e14ea8ca8eaf27  supabase/migrations/20261228205000_hdate_b_fix_journal_dates.sql
8e6efa42586a0d256d235675fa84b65fa28eb2b3082abe3ec594101f4c578002  supabase/migrations/20261228210000_h01_single_company_provisioning.sql
9e9bef0e931503e1e4a1648b10efc2142a41e472fa5a62cef2b8e2807f5b3892  supabase/migrations/20261228220000_repo_sync_ulim_family.sql
0db84cd380d724992fbbfd38c39796efee110678becd82f4e80e27c8f75dacb7  supabase/migrations/20261228220001_h08c_amount_locks_nokey.sql
da54773eff050b590a8caa1331813566d683de63437e797808fa92773537efc0  supabase/migrations/20261228223000_repo_sync_ulim_triggers.sql
f62a8416da07219a43669b1651b2d5dca55d77ed276e6ea2b0e9b9126b9c04b7  supabase/migrations/20261228230000_nz_dispatch_events.sql
e9c959c32b20a06df79d7cd5ef3ae508009a0f33225287082fe33d7cd4623e8c  supabase/migrations/20261228250000_perm_clv_grant.sql
3c3a194ad9be91974247f3cae2ac4fff9d092fafe120b27d944a7e397865f233  supabase/migrations/20261228260000_h08_doc_guard_meta_command_removed.sql
344e89320401e7000e0dcb810b0ba3d88ab97c02062d586dd060a4a152d94033  supabase/migrations/20261228261000_33_stock_guard_meta_command_removed.sql
f378cd8f737dce7282c25e4a87166d96678a54212bc622889c9683ca8e4295a4  supabase/migrations/20261228262000_h15_quote_single_path_meta_command_removed.sql
5a73727034d7c96a8243f2f4ce3c7c62e33f2a8d4dbaa8c69cbfc343bf46d1eb  supabase/migrations/20261228265000_hdate_b_guard_skip_without_posted_journal.sql
5092d41cedc1973744a8ce1461fc5608f8bfeed31fe2abc0cefeab2aec348d6f  supabase/migrations/20261228270000_backup_runs.sql
b9f7d89549c032c4dfd5f82472bfe074a4bbd2f851f7dc21caba84680a623c3a  supabase/migrations/20261229000000_posting_policy_activation.sql
4e9704cd6aa45b628c3f9568ed8adc28cc276ac94aa5bc2cab8edcc7488dc96a  supabase/migrations/20261229010000_repair_log.sql
a5af3904329be87d7df14963c94e14a3e921a5392dcc0c3d7ca5252080255581  supabase/migrations/20261229011000_repair_metrics_snapshot.sql
fafa2c1284df9fd4eb8e683001d65c0042b1e73104b824c6fa3f6c80235c5fc5  supabase/migrations/20261229012000_migration_log_grants.sql
678a98967a8dbf558fd6b8ee9a79078142fb6d053631af01981c476f5266af48  supabase/migrations/20261229013000_repair_metrics_snapshot_write_guard.sql
718660068b60feaa1e7985a97d736ba4e1da902fae07e77b5b1718b4a9de8aa1  supabase/migrations/20261229020000_document_posting_log_client_write.sql
6bdb728078cc27536aedb544d01c1359e05b79743737ab8e7abcd35b0f15cac8  supabase/migrations/20261229021000_revoke_truncate_public.sql
44ec238d8cba43d3561f03eb78c35ebb0610b415de6f66ca4723145aac72b88e  supabase/migrations/20261230021000_h01a_provisioning_foundation.sql
389648c8d40ffcd77b5a6d8e0b58ee63c9f30edb424bb81a93015a76dfa8589a  supabase/migrations/20261230022000_h01a_fix_seed_system_roles_on_tenant_insert.sql
7aaa862c6a615a90c399d8a90667f6424c087ab0986ce50e2fcb964520852892  supabase/migrations/20261230060000_repo_schema_completion.sql
9d6f9e7ee3e09b162ecb3dcb133fa131ec7b4ebc47e4fc868f4a9a5322ead8da  supabase/migrations/20261230071000_deployed_only_constraints.sql
2c5bbf46b86a5566dd203ea55312cfac1f31ad511e44e4ae3613b8e7b324d746  supabase/migrations/20261230072000_deployed_only_policies.sql
8788e2e692000221f9875e22498fd39ce13a804ca3f2cf56423fc66343b186e7  supabase/migrations/20261230090000_rls_and_truncate_guards.sql
e0ed1a040ccea0f3ac276fb04db5f92cacdbc64788daa57f3ab5f29c35d979c3  supabase/migrations/20261230100000_supplier_payments_doc_number_trigger.sql
64c417d82cbc8b9ed653139886a93227fef55c2cb85e4fe8f51a0aa75734565e  supabase/migrations/20261230110000_post_goods_receipt_posting_log_status.sql
f96268f4b9ee0110ab19e7966a170d5c3c69aa3eb68f8b6399f51179ec9f255b  supabase/migrations/20261230190000_acc01_chart_parents.sql
79e4aa12d170a3419aa6193a9fbf153242c51ab8dc093139399d86ca6953fc5d  supabase/migrations/20261231121000_cogs_invoice_cost.sql
9fbcd2759f263316a25225197314f2da01199fa3189f9e541b89d42550e6a841  supabase/migrations/20261231121001_cogs_approve_patch.sql
9a887f8b1357254f30454af8b13020d5cb613110c646794c0c99e5faeea5e248  supabase/migrations/20261231150000_cnvat.sql
b73562cc541d6475b8a1d17f0037cf9c1242a8a74b9b2150c4f06391322b0593  supabase/migrations/20261231170000_ret4120.sql
6afba449558eeb40338d79f6300bf560d6cf9bc3a7df204bda3e7e82387b2fdf  supabase/migrations/20261231180000_cn21_vat_correction.sql
74ae05e3630cc47cf2c78718e3f5baaada48f723b8554bd73d31b29659170f12  supabase/migrations/20261231195000_wac_function.sql
b771de54c882b6438afcd489b55b076bf09760aa79ec17b0f9a02c3f40aad2af  supabase/migrations/20261231200000_wac_apply_gr.sql
ec3d07ecd22ff794cadf0c31b03ec3cb8a1eb1ab981ffcf86f4c334d628a4e3d  supabase/migrations/20261231220000_cost_precision.sql
f265f8a16e1dcc56b8d10f8cad178833bfcc35a6630b80f877152698e785d47b  supabase/migrations/20261231233000_mv_revival.sql
1792a062913115f5cfb8442856c5468cf1dd2890c88085bd8c769e97b6e6beb0  supabase/migrations/20270101000000_mvss.sql
7ad4b4c7d544aedee620fceb4473439a533263bed7f05b3c0b7e6893bbc57fc1  supabase/migrations/20270101010000_guard_tenant.sql
9899a8bedb6f01525a1e741d6c18a5ff61e29c56c26f8a63b358b918d2dd6ef7  supabase/migrations/20270101015000_inv_wh.sql
c505a546ece3729f60cec952421982d7bed4e062a5115d9a7064b18c74cc33bf  supabase/migrations/20270101020000_doc01_owner.sql
a8d6c221e040494767264a14a0f23cc502e90398434a6eee21caa665a05b113a  supabase/migrations/20270101030000_doc01_full.sql
8e27c672401ef5123b3674acfd180ce2a666eceda63d1c59fb6623c6d5228640  supabase/migrations/20270101050000_dn_stock_deduction_fix.sql
1d3c00c7a32ca304322000ff2e65fd4e59687fcd2972bf7c995b11b0ca41cc19  supabase/migrations/20270101060000_tenant_isolation_stock_path.sql
0f12cd1e33cb0cac78146286fcb99f846534029b754c3e566cb3934c2bfc3071  supabase/migrations/20270101070000_acl_baseline.sql
236a787421e782c4c14831141d7cb2c528d161bff2e11b4f2e4ea8efbc379457  supabase/migrations/20270102164000_h08_restore_invoice_approval_gates.sql
8f774af973d516228e750e313699ed97a10afbf40c9a691aa21f211547dfb55f  supabase/rollbacks/20261205000600_document_numbering_counters.rollback.sql
64c837be14088f6344a63a8b752c59437cf5ef5aa19873b7016f20958a32e41d  supabase/rollbacks/20261205000700_document_numbering_triggers.rollback.sql
84c54c8129271aa072eb858c9eae2855c3b42ab9ff291e037abb9d8393d08668  supabase/rollbacks/20261205000800_doc_number_uniqueness_per_tenant.rollback.sql
eefadd43548fe595ae0abff14f541406adcac280f08585381615c950c7cbdbb6  supabase/rollbacks/20261209142300_invoice_paid_amount_single_writer.rollback.sql
66e4a66ad1afded54497428b9207ccaf334ae55434eec9098af299acea891cb1  supabase/rollbacks/20261209144000_cash_movement_from_expense_approval.rollback.sql
ab1ebec4de7616b698c2d4bcd068b2f1ba92af7e6272da13ec1ee9cb7a24c674  supabase/rollbacks/20261209145000_invoice_approve_permission_guard.rollback.sql
fa1df75d47f5f4ba4fd37319d0ac749852eb5b90070406eda5f13179958781ec  supabase/rollbacks/20261216120000_fiscal_periods_ensure_current_2027_2028.rollback.sql
0dd471b267dd5270150b985da1f734096a11387bcb334cfa2d28a037b26459e0  supabase/rollbacks/20261228160000_h04_rollback.sql
2d61c6d1500c934937508844d7028fb4067374c793b0f411eeccd381d466214b  supabase/rollbacks/20261228174500_h03b_rollback.sql
85b629c75168a01f702352cfb0ad27587535d9e0406edce3ef37189b793d068f  supabase/rollbacks/20261228181000_33_stock_guard_rollback.sql
5c1a7262bf0351e7febb9480bac07b5fc108db580cceff44f846ce73362b573b  supabase/rollbacks/20261228184500_h16_rollback.sql
cf81d9f215a011847be82b36e2c52e2fe99a45b6821fb9bc045b610562d6a9aa  supabase/rollbacks/20261228190000_h13_rollback.sql
5c5fd097f8874af994ced4fc8f08460e734a2029225877cc75d78c5e09984020  supabase/rollbacks/20261228193500_h22_ops_check_cron_rollback.sql
94a8a7cc7590d72fe80c6b40b3d8d7333d7870c5d1012ccfacc37a017efc71fe  supabase/rollbacks/20261228194000_h22_refresh_mvs_cron_rollback.sql
e82605928e640b8d0caa160371cd8f0c9e06b9303500321fec60ed00f8f70619  supabase/rollbacks/20261228194500_hdate_a_rollback.sql
90376df8229ce688f499293ef0a1a0bfd3a0c1485bde7cb0f42701a2c609ecb4  supabase/rollbacks/20261228200000_h22_audit_retention_5y_rollback.sql
84943a23e46d58ac8ca04d3733e7bfc58a080147a61898a27f0eb600d2248669  supabase/rollbacks/20261228200000_hdate_b_rollback.sql
9c8188d5f3aa9a403b225e5ffae4631529e7448f346a13913d85d5906a023e58  supabase/rollbacks/20261228203000_h08b_void_invoice_lock.rollback.sql
821f3055e10723ad7ff42a94688bde2c76ab7a9a89d2c6aef2daf0504f09f25d  supabase/rollbacks/20261228210000_h01_single_company_provisioning_rollback.sql
d09c8f30672b4c4ec83c73ca6ea41cfb18056705171ca226f1e19987b7feb0e9  supabase/rollbacks/20261228220000_repo_sync_ulim_family_rollback.sql
757828d9b1eddb614c38a60187dbb7116b9d00ea779f104e306befeae632e40f  supabase/rollbacks/20261228220001_h08c_amount_locks_nokey.rollback.sql
ba3af0a43787423d0b3f5c771da0a2b412de0f4ca2872173bab9c72a843cb6f0  supabase/rollbacks/20261228223000_repo_sync_ulim_triggers_rollback.sql
18083538e06ba2537d0d3549f6f446fca133c55142b0018f97d0024e2f5c6786  supabase/rollbacks/20261228240000_perm_gate_rollback.sql
8a5972193957df96acebb118ae36d8e1ac636a01a176b8044ab9392727a19356  supabase/rollbacks/20261229010000_repair_log_rollback.sql
92ad716df219b583359ca696a30f02afc4e56cd208e262781709dc1b5e034675  supabase/rollbacks/20261229011000_repair_metrics_snapshot_rollback.sql
e4c8b53b3db866c254ee87f24fe0bc4cc964681b8d029f6413f5a367f735b8ac  supabase/rollbacks/20261229012000_migration_log_grants_rollback.sql
f74440a007e4cda0344bc24ae25c892aff0ce873ca7746780946fd7315931b0b  supabase/rollbacks/20261229020000_document_posting_log_client_write_rollback.sql
e691cf6b40040f1adecb4820bc70a8b47ed55609717418c071b879c2693d5d8f  supabase/rollbacks/20261229021000_revoke_truncate_public_rollback.sql
57358585aa3ae2a5e0d43a7ca691e2878a62f360b77f534b34d8cc10e92b782d  supabase/rollbacks/20261230060000_repo_schema_completion.rollback.sql
6efd92206c5089e8f2135bdf52cd742be0d3627d63c6e2a4fe0ec7ab13c72877  supabase/rollbacks/20261230071000_deployed_only_constraints_rollback.sql
da6448db6cbc4ddc315dc9ebe597eae671b79ba66fc95ed1fa9546fce8833c20  supabase/rollbacks/20261230072000_deployed_only_policies_rollback.sql
1a23222b18798452060b81034ff57939811306a6eaed9cbec0ddc55ab168e1f1  supabase/rollbacks/20261230090000_rls_and_truncate_guards_rollback.sql
a1fd8fad20ded0c526da9d74ca0572eac4217a838cfb840bd868d0ae1efe7bb0  supabase/rollbacks/20261230100000_supplier_payments_doc_number_trigger_rollback.sql
c354bc623de26228200de8eb54d1715b8e222f9e26070cfd1c3e24f2e52c73a8  supabase/rollbacks/20261230110000_post_goods_receipt_posting_log_status.rollback.sql
a7c06d817200583e1531b0f9fdb308e2046901906041ce2d4ccca6941c55ac2c  supabase/rollbacks/20261230190000_acc01_chart_parents.rollback.sql
2cdfc94f4430b7a7bc255468ca59dc844532497897a4eabaf063d629bc81c02d  supabase/rollbacks/20261231121000_cogs_invoice_cost.rollback.sql
431408904ffc225d8c961b44c4e85fa13e3a4cbb7946d897703b846e75c08cf8  supabase/rollbacks/20261231150000_cnvat.rollback.sql
87c1d8a9a0741b6d246798dfca14326cfcd0a5c09e833812b642b2c62c3e45d5  supabase/rollbacks/20261231170000_ret4120.rollback.sql
68d0b7cb9e3eb50e84da462683e46522eee06a6cd5c4d769f200b2ab4ec09c6d  supabase/rollbacks/20261231180000_cn21_vat_correction.rollback.sql
a4a5ad470f30bdf171544377ebb62014290d73cc81b5eafcd10d8a4a89c7c2e0  supabase/rollbacks/20261231195000_wac_function.rollback.sql
190116cfc7eca5ae1ddfd335b0c25c302433807a064581f65eb68f3d3c7d9d99  supabase/rollbacks/20261231220000_cost_precision.rollback.sql
adb069b3bfb331ac34e39078ad2bf1ce916cc80091c893ba6c67a53d64e72d25  supabase/rollbacks/20261231233000_mv_revival.rollback.sql
df09ca080d4233329dee338a72e76a6c506223b567612934c4233b08bedb450b  supabase/rollbacks/20270101000000_mvss.rollback.sql
c094c652fc5324632093399eb0f9ee2ff30b4e1cac50d888076aa88e351d37ef  supabase/rollbacks/20270101010000_guard_tenant.rollback.sql
5c3117ae43ded108379639b3dcd5dcbf55124fc43f64685581ded3ac5f5e6ab6  supabase/rollbacks/20270101015000_inv_wh.rollback.sql
29482ef48d057ba1e3b73c6e7d5f59f975715d2e3e6a775cb772604726b7abda  supabase/rollbacks/20270101020000_doc01_owner.rollback.sql
efcd49d6bd44d668af0ebe1ff79e9b506264808d287c2db43c22c1978485c2dd  supabase/rollbacks/20270101050000_dn_stock_deduction_fix.rollback.sql
34d52587865ea2d9335bc568b6974579501a221f8dd0f23b13de210e54ff0eff  supabase/rollbacks/20270101060000_tenant_isolation_stock_path.rollback.sql
278d9c3f2a6eb9cfae192328f24b1d8c4e822649dbdce58dd45738b8f1bbab18  supabase/rollbacks/20270101070000_acl_baseline.rollback.sql
92d0bb23cf4151ea71407a8845336c6667183e7b9fcf4fad0fbf07911899c775  supabase/rollbacks/20270102164000_h08_restore_invoice_approval_gates.rollback.sql
95930414dd19d7e3be89e687f743c46ff2583742ccd30c8c633c43a1d7887ce5  supabase/verification/00-prerequisites/README.md
e79d5205106d7a300446a54a216fb015497e0eb36adc0ab19fc560d9a0577abe  supabase/verification/00-prerequisites/apply-package.sh
03d329a0d0b423e76176633a0b63549f474d9f227d6da050fe94ea949bed9110  supabase/verification/00-prerequisites/prove_order.sh
f58d0b4bd3ea94363f325c37cc0079acf47b589c482c0f14f4637b32ed200bcf  supabase/verification/01-invoices-core/acl_allowlist.txt
2479873239fa3259ff79cc0890655d38f9aa0215c65527124dd80a5833fe87db  supabase/verification/01-invoices-core/acl_baseline.sh
ecf0aa4082a209e0a658574aff222cdeb2560c1481c2e982cda29c7b28ab2022  supabase/verification/01-invoices-core/acl_call_test.sh
ca3e733eb7f29cc522ee2cb0766c02f3f9933587d29807981c2181ee449d7a87  supabase/verification/01-invoices-core/acl_extension_placement.sh
f6df64221c657446bf994a4c88e963f64757fc6009b95b71387fdab7443bf4fc  supabase/verification/01-invoices-core/acl_fresh_build.sh
f3f8c133c1574c4a1fa2b324c8bd54408809d7b896bf74b9990ed3717b7be55a  supabase/verification/01-invoices-core/acl_guard_check.sh
1ea06182e53387855145eaa32e2e4e18d2c6c0934c2335d80f9aeed06d7127ce  supabase/verification/01-invoices-core/acl_guard_reject.sh
5cae4175bdcbf0e1e67f4d41a151053373a78a558ea8df97b3c6c5fc996980b3  supabase/verification/01-invoices-core/acl_impact.sh
0ae79648e87ac13bd072a03267a8b38216a4be816a5b9157ffdd5b8ed3cfdf7b  supabase/verification/01-invoices-core/acl_legacy_migration_test.sh
0128ffaf7e523781c27d13cf11b9fc32aadc0e3f908cf6894188448542bcfdf7  supabase/verification/01-invoices-core/acl_run_log.sh
467c2f8cbc224da53d5e6d49ec9d469078119c09ef3a1089dcc9c8c3a23a6b8c  supabase/verification/01-invoices-core/deadlock_8x4.sh
e5709ee87a9525cd7860cb5cf1467949100d3a57fe0942903447608eef069988  supabase/verification/01-invoices-core/h08_pinned_run.sh
2074659aaba51ea06d280720624b6aa22620cff097aa58887f97073955747718  supabase/verification/01-invoices-core/lostupdate_test.sh
c1c4d25d00154bf73babe0bbba8814fe1d6c6f2823a560253953f31a8a804cf3  supabase/verification/01-invoices-core/new_recompute.sql
f116cad3313fc430f1305d20c2adcaa35190895deed81fa0034d5457e4c7954a  supabase/verification/01-invoices-core/new_sync.sql
6f8319ad9039d98c2ac7c942d5c64a7f41cae41011bdaafa5dd07d0b5a64a8bd  supabase/verification/01-invoices-core/orig_recompute.sql
931300bb43e3eadec874fd9da22091cd4812d57764f828814db6efa244e66798  supabase/verification/01-invoices-core/orig_sync.sql
dc73d093a76f0dfa959910bb9ac48247bb6f213d9f1abbb95c4f83af3fa70a7b  supabase/verification/01-invoices-core/orig_void_invoice.sql
f23923ab5516e9ed47722e6384626a22386041c20c2d06238fdba114b7783d58  supabase/verification/01-invoices-core/test_invoice_approval_gates.sh
7150f2681d56f26d306fdce13da8dc8bec741c0cbe8ce173eab7dc201344aff1  supabase/verification/01-invoices-core/void_race3.sh
148824b8b6a3820c7d229e8799d2e2d45d1064328c8e8af242de4c7baa250624  supabase/verification/01-invoices-core/writers.md
c1bfa17599a3ed246d061af8074366d5a68536f2f57542b929fc5a5699d761b0  supabase/verification/01-invoices-core/writers_enumerated.sql
2dff5d7baeedc4b8b64ad3ef54261f7b86c0f588cccc4bca91f528d00b5025e2  supabase/verification/02-inv-wh/test_inv_wh_default_warehouse.sh
9e4ef88aba75561686a093a825dc3000e5d5bd32573cb180557d8b9dde2affa1  supabase/verification/02-inv-wh/test_inv_wh_default_warehouse_edges.sh
410dccacae76e294c0827cd23c8ed12137f1bc761ce179e155c3d7e97d1258e7  supabase/verification/02-inv-wh/test_inv_wh_save_path.sh
a768febdaebd24d859c5594ab5676c240a74d7a8fd17f32b9b854c7b2b43cc38  supabase/verification/03-cogs/contract.md
a500543c76bb8a0ba7efc27150e897dbed945a7e6057661cc77298edbe70891d  supabase/verification/03-cogs/orig_approve.sql
73553070ce37cfc7fd7bf4de63a842c1f2d954910d6b20995e457d2f82e7dfe3  supabase/verification/03-cogs/test_cogs.sh
ffa2d894c03769fb466074b376a66cc66c38c0c333114ee9a4f5cc516c721d60  supabase/verification/04-vat/orig.sql
af09b8e57cc6b038f96b009c153d060199866c860dc3a51494ae199bf63f8f15  supabase/verification/05-returns/orig_ensure.sql
3c8711b4073cb47c5a8cb449a89317d745f42d02ce1016057f1dbb5ad07d0ce8  supabase/verification/07-costing/fn_ivmv.sql
8b5b05b94c6fa4e6d912d97d4bc9e3f58426e84a9035dc350429d29169fb7dd1  supabase/verification/07-costing/orig_apply_gr.sql
5e1c034982c80e149deaa43aeeacd405ef83ae886815ea6cdd1c53bc48611655  supabase/verification/08-materialized-views/fn.sql
67c461d9f916ca54b26e232403398a13aeb29c8f91b160573ed373145f23ecd4  supabase/verification/08-materialized-views/orig_refresh_cust.sql
f5ca65002f1c6a33c18800aba8d497967129aefdffc7da4fe88c718b108fbdf2  supabase/verification/08-materialized-views/orig_refresh_ent.sql
75973845ba71ab4d229cb494469d903d37ab5ee737a5d3504c219135ba465ea4  supabase/verification/09-guards/new_exp.sql
c40bcd4870adf6c8e3c1d86586a01a119662e70a0c6a8be3c94e72908c4f6b01  supabase/verification/09-guards/new_inv.sql
b2542652d4846043502242e2573c2c759dfcd98e593a2cb899b157adc2c07532  supabase/verification/09-guards/orig_exp.sql
95b02875479cb24944b33df875ac56c241939a202ffa8bea692f22d426a3748e  supabase/verification/09-guards/orig_inv.sql
a500543c76bb8a0ba7efc27150e897dbed945a7e6057661cc77298edbe70891d  supabase/verification/10-documents/orig_approve.sql
44180fc725d7b2929b05c696640d77e3cbaf85ce2dc88ffff82dd2e7fad1ddf9  supabase/verification/10-documents/orig_dn.sql
c59e7871572ed0d0434966013ed027bcb4f172bac0520f50bcb0102f6d11f4ab  supabase/verification/10-documents/rollback_chain.py
f4464b0ff6daf204960334f75e094ba0b3510d2d2c46d728b753ce2bb11bec9e  supabase/verification/10-documents/test_dn_stock_merge.sh
82ab91cc779bdb68e12dfb768f561083bf5c13d280bb21ba494e3be791d26b4f  supabase/verification/10-documents/test_dn_stock_rollback.sh
443b0c55499a0b333625b84ea33a6d015efa86873be791794a0900e20be689de  supabase/verification/10-documents/test_dn_tenant_isolation.sh
ff0f2837cfd95dee84998b0f053ea34cbbe4b7c5254593d3228ff0d2cc930361  supabase/verification/10-documents/test_invoice_tenant_isolation.sh
5efb4dcf0418e1c5d10c3d103542764ef73c75f4f8a0774dd78cd08ac5bea679  supabase/verification/10-documents/test_package_rollback_chain.sh
6f91e0ddad1764dea3b341741f42c3737878365ec3cb8d19ec72c7622f049e48  supabase/verification/20261205000700_acceptance_one_doc_per_family.sql
d88a5f818636c02bd0b8fbf96e24937afe224d358a5d6241c4a3711bf9c568e1  supabase/verification/20261205000800_acceptance_two_tenant_isolation.sql
f8e9f1911b7c34b0ba24424f71c42ebbe4bf122e3b51f943ceedbd2533345dc8  supabase/verification/document_numbering_concurrency_test.sh
43f8e0599c0c7047a78da5ae7953614efe0b9fdbbe17635dbd0c3b5f0be75377  supabase/verification/document_numbering_concurrency_test.sql
d02cec6c3a150ee30a91c726d072ffa05cc99477b154e1b1f33690130cb1f2af  supabase/verification/fingerprint_hdate_b.sql
```
<!-- END GENERATED HASHES -->

---

## خاصية تشغيلية: حارس تكافؤ الرصيد يوقف المعاملة كلها، لا السطر

`private.nz_stock_assert_balance` مربوط بتريجر مؤجل:
```
20261228181000_33_stock_guard.sql:105
CREATE CONSTRAINT TRIGGER trg_nz_stock_balance
  AFTER INSERT OR UPDATE OF quantity ON public.product_stock
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION private.nz_stock_assert_balance();
```

**معناه:** عند الـCOMMIT، كل صف رصيد اتلمس لازم يكون مساويًا لصافي حركاته (وارد − صادر لنفس الصنف والمتغير والمخزن). **ولو مش متكافئ، المعاملة كلها بترفض — مش السطر بس، ومش بتحذير.**

**الأثر:** صف رصيد واحد منحرف بيمنع **كل** مستند بيمسّه — إذن تسليم، فاتورة، إشعار دائن — بلا نجاح جزئي وبلا تحذير مسبق.

**الحالة المقاسة (استرجاع باكاب ٢٨ ديسمبر):** ٨٠ صف رصيد · **صفر منحرف** · صفر نسبة. **يعني مفيش مستند متوقف دلوقتي بسبب الحارس ده.**

**وده مقصود، مش عيب:** الحارس بيحوّل الانحراف الصامت لرفض صريح. **المسار الموثّق لإصلاح أي انحراف هو `public.nz_stock_adjust`** — بيسجّل حركة `adjustment` مع الرصيد، بدل التعديل المباشر على `product_stock`.

**تحذير للاختبار:** `session_replication_role = replica` بيتخطى التريجرات، فالكتابة على `product_stock` بيه بتعمل انحراف حقيقي. أي تركيبة اختبار بتستخدمه لازم تتصلح قبل أي ترحيل.

<!-- BEGIN GENERATED ROLLBACK ORDER -->

### ترتيب الرجوع

الرجوع بيتنفّذ **بترتيب معاكس للتطبيق**، ملف واحد في المرة، وبنفس الجلسة:

```
18. supabase/rollbacks/20270102164000_h08_restore_invoice_approval_gates.rollback.sql
17. supabase/rollbacks/20270101070000_acl_baseline.rollback.sql
16. supabase/rollbacks/20270101060000_tenant_isolation_stock_path.rollback.sql
15. supabase/rollbacks/20270101050000_dn_stock_deduction_fix.rollback.sql
14. supabase/rollbacks/20270101020000_doc01_owner.rollback.sql
13. supabase/rollbacks/20270101015000_inv_wh.rollback.sql
12. supabase/rollbacks/20270101010000_guard_tenant.rollback.sql
11. supabase/rollbacks/20270101000000_mvss.rollback.sql
10. supabase/rollbacks/20261231233000_mv_revival.rollback.sql
 9. supabase/rollbacks/20261231220000_cost_precision.rollback.sql
 8. supabase/rollbacks/20261231195000_wac_function.rollback.sql
 7. supabase/rollbacks/20261231180000_cn21_vat_correction.rollback.sql
 6. supabase/rollbacks/20261231170000_ret4120.rollback.sql
 5. supabase/rollbacks/20261231150000_cnvat.rollback.sql
 4. supabase/rollbacks/20261231121000_cogs_invoice_cost.rollback.sql
 3. supabase/rollbacks/20261230190000_acc01_chart_parents.rollback.sql
 2. supabase/rollbacks/20261228220001_h08c_amount_locks_nokey.rollback.sql
 1. supabase/rollbacks/20261228203000_h08b_void_invoice_lock.rollback.sql
```

**دوال معرَّفة في أكتر من ملف رجوع في الحزمة — آخر ملف بيشتغل هو اللي بيفوز:**

| الدالة | ملفات الرجوع اللي بتعرّفها (بترتيب التطبيق) | لازم تتراجع الأول |
|---|---|---|
| `apply_dn_stock_on_post` | `20270101020000_doc01_owner` · `20270101050000_dn_stock_deduction_fix` · `20270101060000_tenant_isolation_stock_path` | **16** — `20270101060000_tenant_isolation_stock_path` |
| `approve_invoice_posted` | `20261231121000_cogs_invoice_cost` · `20270101020000_doc01_owner` · `20270102164000_h08_restore_invoice_approval_gates` | **18** — `20270102164000_h08_restore_invoice_approval_gates` |

<!-- END GENERATED ROLLBACK ORDER -->
