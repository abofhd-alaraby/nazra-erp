# MANIFEST — حزم المستندات والتكلفة (H08 · H11 · H13 · H15 · H16 · H18)

`head = 77829e2e15ab44f72d83ff51d3d24fbccbdf62b4 (main) · البيئة = بناء نضيف / قراءة على المنشورة · التاريخ`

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
إصلاح apply_dn_stock_on_post ← خارج هذه الحزمة، وكيل الفلوس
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

| الملف | الحزمة | البصمة | بتصلح إيه |
|---|---|---|---|
| `20261228203000_h08b_void_invoice_lock.sql` | H08b-١ | `fa4137e28a51587c…` | قفل الفاتورة أثناء الإلغاء |
| `20261228203001_h08b_void_invoice_idempotent.sql` | H08b-٢ | `037429ac79e0ef93…` | إلغاء واحد + ALREADY_VOIDED |
| `20261228220001_h08c_amount_locks_nokey.sql` | H08c | `0db84cd380d72499…` | FOR NO KEY UPDATE على المبالغ — صفر جمود مقابل ٣١ |

مرافق: `20261228203000_h08b_void_invoice_lock.rollback.sql` · `20261228220001_h08c_amount_locks_nokey.rollback.sql` · `lostupdate_test.sh` · `new_recompute.sql` · `new_sync.sql` · `orig_recompute.sql` · `orig_sync.sql` · `orig_void_invoice.sql` · `void_race3.sh` · `writers.md`

### `02-accounts/`

**الاعتمادية:** لا شيء

**قرار مطلوب:** لا

| الملف | الحزمة | البصمة | بتصلح إيه |
|---|---|---|---|
| `20261230190000_acc01_chart_parents.sql` | ACC-01 | `01608070c3f98a2a…` | آباء الحسابات 1250 · 1290 · 4120 لكل مستأجر |

مرافق: `20261230190000_acc01_chart_parents.rollback.sql`

### `03-cogs/`

**الاعتمادية:** لا شيء (لكن `10-documents` بتستبدل `approve_invoice_posted` و`nz_invoice_cost_lines` بعدها)

**قرار مطلوب:** لا

| الملف | الحزمة | البصمة | بتصلح إيه |
|---|---|---|---|
| `20261231120000_cogs_invoice_cost.sql` | COGS-01-١ | `79e4aa12d170a341…` | nz_invoice_cost_lines — سطور تكلفة البضاعة |
| `20261231120001_cogs_approve_patch.sql` | COGS-01-٢ | `98dd1399bb61e1b8…` | ضمّ سطور التكلفة لقيد الفاتورة |

مرافق: `20261231120000_cogs_invoice_cost.rollback.sql` · `contract.md` · `orig_approve.sql` · `test_cogs.sh`

### `04-vat/`

**الاعتمادية:** لا شيء

**قرار مطلوب:** لا

| الملف | الحزمة | البصمة | بتصلح إيه |
|---|---|---|---|
| `20261231150000_cnvat.sql` | CNVAT-01 | `7431cc350c27d775…` | عكس ض.ق.م على إشعار الدائن (2120 مدين) |

مرافق: `20261231150000_cnvat.rollback.sql` · `orig.sql`

### `05-returns/`

**الاعتمادية:** لا شيء

**قرار مطلوب:** لا

| الملف | الحزمة | البصمة | بتصلح إيه |
|---|---|---|---|
| `20261231170000_ret4120.sql` | RET4120 | `b73562cc541d6475…` | SALES_RETURNS 4100 ← 4120 |

مرافق: `orig_ensure.sql` · `20261231170000_ret4120.rollback.sql`

### `06-vat-correction/`

**الاعتمادية:** لا شيء تقني · **الأفضل بعد `04-vat`** (CNVAT-01 بيغطي الإشعارات الجديدة، CN21 بتصحح القديمة)

**قرار مطلوب:** **قرار: يُنفَّذ — البيانات تجريبية**

| الملف | الحزمة | البصمة | بتصلح إيه |
|---|---|---|---|
| `20261231180000_cn21_vat_correction.sql` | CN21 | `6b7dd52a409e7247…` | تصحيح ض.ق.م لـ٢١ إشعار قديم — 41,955.76 |

مرافق: `20261231180000_cn21_vat_correction.rollback.sql`

### `07-costing/`

**الاعتمادية:** لا شيء

**قرار مطلوب:** COST6 — قرار متخذ

| الملف | الحزمة | البصمة | بتصلح إيه |
|---|---|---|---|
| `20261231195000_wac_function.sql` | WAC-01-١ | `05bd3e2dc362f823…` | دالة المتوسط المرجّح |
| `20261231200000_wac_apply_gr.sql` | WAC-01-٢ | `4ae7f55d77ff5d0b…` | تطبيق المتوسط عند الاستلام |
| `20261231220000_cost_precision.sql` | COST6 | `5a744f0adccc5a31…` | cost_price ← numeric(18,6)؛ الفرق ← 0.00 |

مرافق: `20261231220000_cost_precision.rollback.sql` · `fn_ivmv.sql` · `orig_apply_gr.sql` · `20261231195000_wac_function.rollback.sql`

### `08-materialized-views/`

**الاعتمادية:** MVFIX قبل MVSS (نفس الفولدر)

**قرار مطلوب:** MVSS — قرار متخذ

| الملف | الحزمة | البصمة | بتصلح إيه |
|---|---|---|---|
| `20261231233000_mv_revival.sql` | MVFIX | `a99d46e5360ddca9…` | إحياء ٥ MVs + عزل خطأ لكل واحدة |
| `20270101000000_mvss.sql` | MVSS | `b9a805d5ab080047…` | ملخص المبيعات 12.0M ← 10.3M (المسودات خرجت) |

مرافق: `fn.sql` · `20261231233000_mv_revival.rollback.sql` · `20270101000000_mvss.rollback.sql` · `orig_refresh_cust.sql` · `orig_refresh_ent.sql`

### `09-guards/`

**الاعتمادية:** لا شيء

**قرار مطلوب:** لا

| الملف | الحزمة | البصمة | بتصلح إيه |
|---|---|---|---|
| `20270101010000_guard_tenant.sql` | GUARD-TENANT | `83c562399418cd10…` | حارسان بيعدّوا صامتين لما مفيش مستأجر |

مرافق: `20270101010000_guard_tenant.rollback.sql` · `new_exp.sql` · `new_inv.sql` · `orig_exp.sql` · `orig_inv.sql`

### `10-documents/`

**الاعتمادية:** **إصلاح `apply_dn_stock_on_post`** (٠٠) · **COGS-01** — DOC-01 بتستبدل `approve_invoice_posted` و`nz_invoice_cost_lines`، فلازم تتنفذ **بعدها**، مش قبلها

**قرار مطلوب:** لا

| الملف | الحزمة | البصمة | بتصلح إيه |
|---|---|---|---|
| `20270101020000_doc01_owner.sql` | DOC-01-١ | `c505a546ece3729f…` | nz_invoice_owns_stock + nz_invoice_move_stock |
| `20270101030000_doc01_full.sql` | DOC-01-٢ | `1b27af0b27020d57…` | ربط الفاتورة بحركة المخزون والتكلفة |

مرافق: `20270101020000_doc01_owner.rollback.sql` · `orig_approve.sql` · `orig_dn.sql`

---

## بصمات كاملة (sha256)

```
95930414dd19d7e3be89e687f743c46ff2583742ccd30c8c633c43a1d7887ce5  00-prerequisites/README.md
03d329a0d0b423e76176633a0b63549f474d9f227d6da050fe94ea949bed9110  00-prerequisites/prove_order.sh
fa4137e28a51587c35d2384f616f59873dbb33c01cf13708bb589848f2149e24  01-invoices-core/20261228203000_h08b_void_invoice_lock.sql
037429ac79e0ef9386349bc6d7eeb60370642ab1489626b30eab0491034ffe49  01-invoices-core/20261228203001_h08b_void_invoice_idempotent.sql
0db84cd380d724992fbbfd38c39796efee110678becd82f4e80e27c8f75dacb7  01-invoices-core/20261228220001_h08c_amount_locks_nokey.sql
9c8188d5f3aa9a403b225e5ffae4631529e7448f346a13913d85d5906a023e58  01-invoices-core/h08b-rollback-v3.sql
757828d9b1eddb614c38a60187dbb7116b9d00ea779f104e306befeae632e40f  01-invoices-core/h08c-rollback.sql
3fdb06846316c5746d12bd6c5da661590f0847aa609d063f31688398875117e2  01-invoices-core/lostupdate_test.sh
c1c4d25d00154bf73babe0bbba8814fe1d6c6f2823a560253953f31a8a804cf3  01-invoices-core/new_recompute.sql
f116cad3313fc430f1305d20c2adcaa35190895deed81fa0034d5457e4c7954a  01-invoices-core/new_sync.sql
6f8319ad9039d98c2ac7c942d5c64a7f41cae41011bdaafa5dd07d0b5a64a8bd  01-invoices-core/orig_recompute.sql
931300bb43e3eadec874fd9da22091cd4812d57764f828814db6efa244e66798  01-invoices-core/orig_sync.sql
dc73d093a76f0dfa959910bb9ac48247bb6f213d9f1abbb95c4f83af3fa70a7b  01-invoices-core/orig_void_invoice.sql
e7e07e7194e10edfc9f9eb8f3e2b1135976c469a2d64c3e96ce020cdc48c4993  01-invoices-core/void_race3.sh
57f8aa022e1ea4ada438dea1b5a8e43b4b3314af6237de1d4db4a2197a9c69c0  01-invoices-core/writers.md
01608070c3f98a2a1101b8f61e1f15379adc29b6114899376c498a645e7c723b  02-accounts/20261230190000_acc01_chart_parents.sql
070470efe822922d0c64a3e1219fd412bd7c4f62ec17b97cfe9b9142be42839b  02-accounts/acc01-rollback.sql
79e4aa12d170a3419aa6193a9fbf153242c51ab8dc093139399d86ca6953fc5d  03-cogs/20261231120000_cogs_invoice_cost.sql
98dd1399bb61e1b887b5455a1653bf0b54211086a72d2e9fb15e412afa9c9676  03-cogs/20261231120001_cogs_approve_patch.sql
2cdfc94f4430b7a7bc255468ca59dc844532497897a4eabaf063d629bc81c02d  03-cogs/cogs-rollback.sql
a768febdaebd24d859c5594ab5676c240a74d7a8fd17f32b9b854c7b2b43cc38  03-cogs/contract.md
a500543c76bb8a0ba7efc27150e897dbed945a7e6057661cc77298edbe70891d  03-cogs/orig_approve.sql
89d37d43dcfe00e703dae297a2c80971da4053640246718940a0079bd9735c6d  03-cogs/test_cogs.sh
7431cc350c27d775d3bd0b43a3bce0a432c97c8a9636a8af7e6d5ba9eb21a3fe  04-vat/20261231150000_cnvat.sql
431408904ffc225d8c961b44c4e85fa13e3a4cbb7946d897703b846e75c08cf8  04-vat/cnvat-rollback.sql
ffa2d894c03769fb466074b376a66cc66c38c0c333114ee9a4f5cc516c721d60  04-vat/orig.sql
b73562cc541d6475b8a1d17f0037cf9c1242a8a74b9b2150c4f06391322b0593  05-returns/20261231170000_ret4120.sql
af09b8e57cc6b038f96b009c153d060199866c860dc3a51494ae199bf63f8f15  05-returns/orig_ensure.sql
87c1d8a9a0741b6d246798dfca14326cfcd0a5c09e833812b642b2c62c3e45d5  05-returns/ret4120-rollback.sql
6b7dd52a409e72479449489e4bf789e4fefb684838af5a17aa6c06563d4b4266  06-vat-correction/20261231180000_cn21_vat_correction.sql
b8371c1b4ecebaf2e1d2cf6a24873d1ffee82c74b62a3c49f77ff2f7fe14f8b1  06-vat-correction/cn21-rollback.sql
05bd3e2dc362f8233ad4d685fa1f41a42fe5dea45a09842108fd61e2acc1bf9e  07-costing/20261231195000_wac_function.sql
4ae7f55d77ff5d0b6ac6c9d88f755a599431fc5ce4c8a8e1c53e80bd21f33326  07-costing/20261231200000_wac_apply_gr.sql
5a744f0adccc5a31f58f4cc8da20974d1f653e3507d4bf8636255cde204046bc  07-costing/20261231220000_cost_precision.sql
003367a69c6bca7dd127acb8d436b8b7422cd3b1a83540249be4b02ea3fe349b  07-costing/cost6-rollback.sql
3c8711b4073cb47c5a8cb449a89317d745f42d02ce1016057f1dbb5ad07d0ce8  07-costing/fn_ivmv.sql
8b5b05b94c6fa4e6d912d97d4bc9e3f58426e84a9035dc350429d29169fb7dd1  07-costing/orig_apply_gr.sql
a4a5ad470f30bdf171544377ebb62014290d73cc81b5eafcd10d8a4a89c7c2e0  07-costing/wac-rollback.sql
a99d46e5360ddca910938ffcad09eaf1419451be42b250536e078c5f4016c68d  08-materialized-views/20261231233000_mv_revival.sql
b9a805d5ab080047ef63411210f44d2501322ad6cd7731efdc93d200eca54078  08-materialized-views/20270101000000_mvss.sql
5e1c034982c80e149deaa43aeeacd405ef83ae886815ea6cdd1c53bc48611655  08-materialized-views/fn.sql
33d2b6e5f1a20847619994b8ab9ca3645fd44af0213313dd1b521e16d778629b  08-materialized-views/mvfix-rollback.sql
bfc2f993d49b91f453ec9de44f054a6b9ce17f5bc7372353a65588092465d7d6  08-materialized-views/mvss-rollback.sql
67c461d9f916ca54b26e232403398a13aeb29c8f91b160573ed373145f23ecd4  08-materialized-views/orig_refresh_cust.sql
f5ca65002f1c6a33c18800aba8d497967129aefdffc7da4fe88c718b108fbdf2  08-materialized-views/orig_refresh_ent.sql
83c562399418cd10644b4c9c36628a71a4026ded24a1d8893416402ea3725fae  09-guards/20270101010000_guard_tenant.sql
c094c652fc5324632093399eb0f9ee2ff30b4e1cac50d888076aa88e351d37ef  09-guards/guard-tenant-rollback.sql
75973845ba71ab4d229cb494469d903d37ab5ee737a5d3504c219135ba465ea4  09-guards/new_exp.sql
c40bcd4870adf6c8e3c1d86586a01a119662e70a0c6a8be3c94e72908c4f6b01  09-guards/new_inv.sql
b2542652d4846043502242e2573c2c759dfcd98e593a2cb899b157adc2c07532  09-guards/orig_exp.sql
95b02875479cb24944b33df875ac56c241939a202ffa8bea692f22d426a3748e  09-guards/orig_inv.sql
c505a546ece3729f60cec952421982d7bed4e062a5115d9a7064b18c74cc33bf  10-documents/20270101020000_doc01_owner.sql
1b27af0b27020d57e8fdfdd8f16f838e4200f9648c507077766c4823a3072d54  10-documents/20270101030000_doc01_full.sql
29482ef48d057ba1e3b73c6e7d5f59f975715d2e3e6a775cb772604726b7abda  10-documents/doc01-rollback.sql
a500543c76bb8a0ba7efc27150e897dbed945a7e6057661cc77298edbe70891d  10-documents/orig_approve.sql
44180fc725d7b2929b05c696640d77e3cbaf85ce2dc88ffff82dd2e7fad1ddf9  10-documents/orig_dn.sql
62800b7f035db1f34080c7698f88d041583016734c3dfd038469ab558f79710e  _reports/01-audit-documents-cost.md
2d042e1943a297899f14abb5bae9ca5ed54d15dd05e2dd32f1d0521b98689006  _reports/02-audit-detail.md
c09f3bd32ab1ae0708accbec3d68b81c270018630cbedf93bdb17223115a5821  _reports/03-queries-for-published.md
01d53e8e90671e2540d9b48dc85bf8beee168b6b590ec658816d7f478f375d5c  _reports/04-state.md
434e34f366cc2a64edacf8e4203971b28975098c7e3ce33bb5dfea95429477dc  _reports/05-decisions.md
```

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

## تغطية الرجوع: ١٨ ميجريشن مقابل ١٤ ملف

**كل الحزم ليها رجوع. أربع ميجريشنات مالهمش ملف بنفس الاسم، وتغطيتهم مشتركة مع ميجريشن تاني في نفس الحزمة.**

| الميجريشن | ملف الرجوع |
|---|---|
| `20261228203000_h08b_void_invoice_lock` | `…203000_h08b_void_invoice_lock.rollback.sql` |
| `20261228203001_h08b_void_invoice_idempotent` | ← `…203000_h08b_void_invoice_lock.rollback.sql` (نفس حزمة H08b) |
| `20261228220001_h08c_amount_locks_nokey` | `…220001_h08c_amount_locks_nokey.rollback.sql` |
| `20261230190000_acc01_chart_parents` | `…190000_acc01_chart_parents.rollback.sql` |
| `20261231120000_cogs_invoice_cost` | `…120000_cogs_invoice_cost.rollback.sql` |
| `20261231120001_cogs_approve_patch` | ← `…120000_cogs_invoice_cost.rollback.sql` (نفس حزمة COGS-01) |
| `20261231150000_cnvat` | `…150000_cnvat.rollback.sql` |
| `20261231170000_ret4120` | `…170000_ret4120.rollback.sql` |
| `20261231180000_cn21_vat_correction` | `…180000_cn21_vat_correction.rollback.sql` |
| `20261231195000_wac_function` | `…195000_wac_function.rollback.sql` |
| `20261231200000_wac_apply_gr` | ← `…195000_wac_function.rollback.sql` (نفس حزمة WAC-01) |
| `20261231220000_cost_precision` | `…220000_cost_precision.rollback.sql` |
| `20261231233000_mv_revival` | `…233000_mv_revival.rollback.sql` |
| `20270101000000_mvss` | `…01000000_mvss.rollback.sql` |
| `20270101010000_guard_tenant` | `…01010000_guard_tenant.rollback.sql` |
| `20270101020000_doc01_owner` | `…01020000_doc01_owner.rollback.sql` |
| `20270101030000_doc01_full` | ← `…01020000_doc01_owner.rollback.sql` (نفس حزمة DOC-01) |
| `20270101040000_inv_wh` | `…01040000_inv_wh.rollback.sql` |

**١٨ ميجريشن · ١٤ ملف رجوع · الفرق ٤، كلهم مذكورين فوق بتغطيتهم.**

---

## INV-WH — حزمة مستقلة، وقبل DOC-01

**`invoices.warehouse_id` فاضي في ٢٢٨ من ٢٢٨ فاتورة** (مصدر: استرجاع باكاب ٢٨ ديسمبر).
**السبب:** مفيش مسار بيكتبه. المسارين اللي بيكتبوا `invoices` — `save_invoice_with_items` و`convert_order_to_invoice` — الـINSERT في الاتنين مفيهوش `warehouse_id`.

**فخ:** جوه `20261209142300_invoice_paid_amount_single_writer.sql` فيه بلوك `v_wh` بيدوّر مخزن — **بس ده جوه دالة إلغاء إشعار دائن تانية في نفس الملف**، مش جوه `save_invoice_with_items`. اللي يقرا الملف بسرعة هيفتكر الإصلاح موجود.

**الحل trigger، مش استبدال الدالتين:** استبدال دالتين مش ملكي (~٤٠٠ سطر لوحدهم) بيغطي المسارين اللي لقيناهم بس. الـtrigger بيغطي **كل** مسار بيكتب `invoices`.

**وبند عكس المخزون عند الإلغاء** trigger برضه على `AFTER UPDATE`، البضاعة ترجع لمخزن الخروج نفسه، عكس واحد لكل فاتورة، ورفض `INV_WH_VOID_NO_WAREHOUSE` لو المخزن ناقص.

**مفيش تعبئة للفواتير القديمة. صفر صفوف.** التاريخ مش بيتخترع.
