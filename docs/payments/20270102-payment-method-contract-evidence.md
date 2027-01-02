# دليل حزمة عقد طريقة الدفع

**كل رقم في الملف ده مقيس على البناء اللي بصمته في `docs/payments/20270102-measurement-manifest.md`** — نسخة القاعدة، وبصمة كل ميجريشن بترتيب التطبيق، وبصمة سكربتات القياس والفيكستشر.

**الرأس: الكوميت اللي الملف ده جزء منه** (البصمات كاملة في رسالة التسليم). كل رقم تحت اتحسب على شجرة الفرع دي، مش على `main`، ومكتوب جنبه الأمر أو الاستعلام اللي أنتجه.
**الملف مابيشاورش على sha مكتوب جواه** — sha جوه الملف بيبقى قديم بمجرد ما الملف نفسه يتكومّت.

**خمسة أنواع دليل، مفصولين — كل واحد بيثبت حاجة واحدة بس.**

---

## ١) الترتيب: الترحيل بياخد الآخر فعلاً

**المشكلة:** `20270102080000_payment_posting_functions` على `main` بيعيد تعريف نفس الدالتين بالسلوك القديم. الملف القديم كان `20261230160000` — أقدم، فبيتمسح.
**الحل:** الملف بقى `20270102200000_payment_posting_by_money_destination.sql` (+ تراجع بنفس الرقم).

**القياس على بناء (`nazra_m83`):** طبّقنا `20270102080000` أولًا ثم ملفنا:
```
create_payment_posted.rejects_credit = true     ← ملفنا هو اللي أخد الآخر
```

## ٢) الصلاحيات صريحة

```
revoke all on function public.create_payment_posted(jsonb) from public, anon, authenticated;
revoke all on function public._payment_row_and_journal(uuid,uuid,numeric,text,date,text,text,uuid) from public, anon, authenticated;
grant  execute on function public.create_payment_posted(jsonb) to authenticated;
```
**بعد التطبيق:** `_payment_row_and_journal` ACL = `{postgres=X/postgres,service_role=X/postgres}` — مفيش `authenticated` ولا `anon`. ونفس الكتلة في ملف التراجع.

## ٣) الوجهة = مكان الاستلام: ٨ صفوف

**القاعدة:** صندوق ممرَّر ⇒ `CASH (1110)` · بلا صندوق ⇒ `BANK (1120)`. الطريقة نفسها مابتقررش الوجهة.

**القياس:** `create_payment_posted` على بناء فيه ملفنا + كاتب حركة الخزنة المنشور (`sync_payment_cash_movement` + تريجره + فهرس `uq_cash_tx_payment_ref`، كـfixture قياس عشان الأرقام تعكس المنشورة). فاتورة ١٠٠٠، دفعة ١٠٠، معاملة بترجع.

| # | الطريقة | صندوق | النتيجة | القيد (مدين/دائن) | حركة خزنة (`cash_transactions`) | رصيد الخزنة |
|---|---|---|---|---|---|---|
| ١ | `cash` | نعم | **مقبولة** | `1110` مدين ١٠٠ / `1130` دائن ١٠٠ | **١** | **٠ → ١٠٠.٠٠** |
| ٢ | `cash` | لا | **مرفوضة** `REGISTER_REQUIRED` | — | — | — |
| ٣ | `bank_transfer` | نعم | **مرفوضة** `REGISTER_NOT_ALLOWED` | — | — | — |
| ٤ | `bank_transfer` | لا | **مقبولة** | `1120` مدين ١٠٠ / `1130` دائن ١٠٠ | ٠ | ١٠٠ → ١٠٠ |
| ٥ | `advance_payment` | نعم | **مرفوضة** `REGISTER_NOT_ALLOWED` | — | — | — |
| ٦ | `advance_payment` | لا | **مقبولة** | `1120` مدين ١٠٠ / `1130` دائن ١٠٠ | ٠ | ثابت |
| ٧ | `installment` | نعم | **مرفوضة** `REGISTER_NOT_ALLOWED` | — | — | — |
| ٨ | `installment` | لا | **مقبولة** | `1120` مدين ١٠٠ / `1130` دائن ١٠٠ | ٠ | ثابت |

**ليه صندوق + غير نقدي مرفوض، مش مقبول على `CASH`:** كاتب حركة الخزنة على المنشورة (`sync_payment_cash_movement`) بيرجع فورًا لو `payment_method <> 'cash'`، **حتى لو الصندوق متملّي**. فقبول الحالة دي كان هيكتب قيد `CASH` بلا حركة خزنة: قيد بيقول الدرج زاد والدرج ما اتلمسش. **الرفض الصريح بدل الصمت**، لحد ما الكاتب ده يتسجّل في المستودع ويتوسّع.
**وحد مقيس:** الحالة دي مالهاش أي أثر تاريخي — على المنشورة صفر دفعة `advance_payment` وصفر `installment`، و١٣٣ دفعة نقدية و١٣ تحويل بنكي.

## ٤) تكافؤ الـEdge والقاعدة — أربع فروق، كل واحد مقيس لوحده

| الفرق | القاعدة (مقيس) | الـEdge (بعد التوحيد) |
|---|---|---|
| `trim` | `' cash '` **بتتقبل** (`btrim` قبل التحقق) | `resolveReceiptMethod` بتعمل `trim` الأول — اختبارات وحدة |
| **مسافات فقط / سلسلة فاضية** | `''` و`' '` ⇒ `PAYMENT_METHOD_REQUIRED` · `'\t\n'` ⇒ `PAYMENT_METHOD_INVALID` | **نفس التلاتة بنفس الأكواد** بعد تضييق الـtrim لمسافات `0x20` زي `btrim` بالظبط |
| مبلغ موجب | `0` و`-5` ⇒ `INVALID_AMOUNT` | نفس الفحص قبل أي نداء، نفس الكود |
| سماحية السنت | `due+0.01` **مقبولة** · `due+0.02` ⇒ `AMOUNT_EXCEEDS_DUE` | `amount > remaining + 0.01` |
| فاتورة إلزامية | بلا `invoice_id` ⇒ `INVOICE_REQUIRED` | نفس الرفض بنفس الكود قبل النداء |

**جدول المسافات — مقيس على الجانبين بنفس المدخلات. وجانب الـEdge أُعيد تشغيله على الرأس ده** بـ`node --experimental-strip-types docs/payments/measurement/edge_probe.mts` (Node 22.24) وطلع نفس الخمسة حرفيًا:

| المدخل | القاعدة (`create_payment_posted`) | الـEdge (`resolveReceiptMethod`) |
|---|---|---|
| `''` | `PAYMENT_METHOD_REQUIRED` | `PAYMENT_METHOD_REQUIRED` |
| `' '` | `PAYMENT_METHOD_REQUIRED` | `PAYMENT_METHOD_REQUIRED` |
| `'\t\n'` | **`PAYMENT_METHOD_INVALID`** | **`PAYMENT_METHOD_INVALID`** |
| `'\u00A0'` (NBSP) | **`PAYMENT_METHOD_INVALID`** | **`PAYMENT_METHOD_INVALID`** |
| `' cash '` | **مقبولة** | **مقبولة** |

**والرسالة بقت مطابقة للكود على الجانبين:** `PAYMENT_METHOD_REQUIRED` ⇒ «**طريقة الدفع مطلوبة**» · `PAYMENT_METHOD_INVALID` ⇒ «**طريقة الدفع غير معروفة**». القاعدة بتحط القيمة المقبولة في `DETAIL` مش في الرسالة.

**تصحيح دقة: اللي متطابق هو جسم الرسالة، مش النص الكامل.** القاعدة بترفع الرسالة بالشكل `CODE: جسم الرسالة` — فنص `PAYMENT_METHOD_REQUIRED` على القاعدة هو `PAYMENT_METHOD_REQUIRED: طريقة الدفع مطلوبة` (`20270102200000_payment_posting_by_money_destination.sql` سطور ٩٢ · ٩٧ · ١٠١)، والـEdge بيرجّع الجسم لوحده في `error` ومعاه `code` في حقل منفصل (`process-payment/index.ts` سطور ١٩٥–٢٠١). فالجسم متطابق حرفيًا لكل كود، والنص الكامل مش متطابق: الكود على القاعدة جوّه النص، وعلى الـEdge برّاه.

**وقبل التصحيح كان `'\t\n'` بيرجّع `REQUIRED` في الـEdge و`INVALID` في القاعدة** — لأن `trim()` في JS بيشيل tab وnewline و`btrim` في Postgres بيشيل المسافة `0x20` بس (مقاس: `btrim(E'\t\n') = ''` ⇒ **false**).
**والاتجاه المختار: تضييق الـEdge ليطابق القاعدة، مش توسيع القاعدة** — المدخل غير الصالح بيترفض على الجانبين، ومفيش تغيير في سلوك القاعدة المنشورة.

**أرقام القاعدة (نفس المعاملة، `nazra_m83`):**
```
PARITY trim: ACCEPTED (' cash ' => cash)
PARITY amount=0: REFUSED 23514 — INVALID_AMOUNT
PARITY amount=-5: REFUSED 23514 — INVALID_AMOUNT
PARITY due+0.01 fresh invoice: ACCEPTED
PARITY due+0.02 fresh invoice: REFUSED 23514 — AMOUNT_EXCEEDS_DUE (المتبقي 1000.00)
PARITY no-invoice: REFUSED 23514 — INVOICE_REQUIRED
```

## ٥) اختبار الوحدة

```
$ ./node_modules/.bin/vitest run src/__tests__/unit/payments/payment-methods.test.ts
✓ 37 tests passed (37)
```

**والتفريق مهم:** **الحالات المقروءة من المصدر على الرأس ده ٣٨** (١٧ `it` ثابتة + حلقات: ٥ على `INVOICE_PAYMENT_METHODS` · ٥ على الأسماء القديمة · ١١ على `unknowns` · ٤ على `PAYMENT_RECEIPT_METHODS` = ٣٨). **والـ٣٧ دي نتيجة تشغيل أقدم، مش من الرأس الحالي** — الرقم اللي بيوصف حاجة تانية اتسمى حاجة تانية. **والسويت مأتشغّلتش على الرأس ده** (`node_modules` مش مثبتة)، فـ٣٨ قراءة مصدر مش نتيجة تشغيل.
**بيغطي وحدة العقد المشتركة بس** (القوائم · `resolvePaymentMethod` · `resolveReceiptMethod` · `trim` · رفض `credit` والأسماء القديمة). **مش بيثبت SQL ولا الـEdge ولا أثر أي طريقة على القيد أو الخزنة** — دول في ٣ و٤ فوق.

## ٦) الرجوع — تعريفات، مش بيانات

`supabase/rollbacks/20270102200000_...rollback.sql` بيرجّع تعريفَي الدالتين + نفس كتلة الصلاحيات.
**مابيرجّعش بيانات:** لا صف دفعة، ولا قيد، ولا حركة خزنة. الميجريشن نفسها مابتلمسش صفوف.
**بلا تحكم في المعاملة:** `scripts/deploy/run_package.sh` سطر ٣٦ بيرفض أي سطر `begin|commit|rollback;`، والملف بيتنفّذ بـ`psql --single-transaction -v ON_ERROR_STOP=1`. **اتجرّب:** بيتطبق نضيف على بناء بعد الميجريشن.

## ٧) اللي لسه محتاج CI

- **`deno check` لم يُشغَّل.** `deno` مش مثبت على الصندوق اللي بشتغل عليه، **والرأس ده مش مثبت عليه فحص أنواع للـEdge**. مطلوب على CI.
- **البناء الكامل من الصفر مش ناجح بالكامل:** بنى **٣٢٩ من ٣٤٩** ملف اتطبق (٣٤٨ من `main` + ملف واحد مش في المستودع، `20261230201000_cancel_credit_note_stock_guard.sql`، وُجد في الشيك أوت كملف غير متعقَّب وطُبِّق بنجاح — التفصيل في البيان §٣)، و**٢٠ فشلوا** (١٨ فشل محرّك بسبب سكيما Supabase ومصدّرات مش موجودة على سيرفر عادي · ٢ بوابة قبول). **فالجملة الصح: الحزمة اتركبت على بناء وصل لـ٣٢٩ ميجريشن، مش على بناء ناجح ١٠٠٪.**

## ٨) النوع في الـEdge توثيق، مش تحقق

`PaymentData.payment_method: PaymentReceiptMethod | string` — النوع بيوثّق العقد، والحارس الحقيقي وقت التشغيل هو `resolveReceiptMethod` قبل أي كتابة. **مش مقدَّم كتحقق نوع.**

## ٩) حد معروف، مرفوع من قبل ومش متصلّح هنا

**الدفعة النقدية على المنشورة بتكتب حركة خزنة** عبر `trg_sync_payment_cash_movement` → `sync_payment_cash_movement()` (١٣٣ صف `payment` في `cash_transactions` · ٦,٠٢١,٠٦٣.٢٦ لـ١٣٣ دفعة نقدية). **الدالة والتريجر مش في المستودع** — صفر ملف في `supabase/migrations/`. فبناء من المستودع بيفقد الحركة. **تسجيلهما تغيير منفصل.**

## ١٠) بند مسجَّل، مش متصلّح

**مهلة القفل `SET lock_timeout = '5s'` في الميجريشن والتراجع:** لو المشغّل بيفتح الجلسة ويستخدمها لأكتر من ملف، الـ`SET` بيفضل على الجلسة بعد الملف. **مسجَّل بندًا؛ مش متغيّر هنا** (المراجع قبل الغلاف الحالي، والملاحظة على استمرار الجلسة فقط).

## ١١) بنود مفتوحة — مسجّلة، مش متقررة

البنود دي اتسجّلت زي ما هي. **مفيش واحد فيها اتقرر أو اتقفل في الحزمة دي، ومفيش سلوك اتغيّر عشانها.** (والبند في ١٠ فوق — `SET` — جزء من نفس القايمة.)

**أ) قيمة `INVALID` مش بتوصل للعميل على مسار ٤٢٢.**
`create_payment_posted` بقت بتحط القيمة المرسلة في `DETAIL` (`format('القيمة المرسلة: %s · المقبول: cash · bank_transfer · advance_payment · installment', v_method)`، سطر ١٠٣)، مش في نص الرسالة. ومسار ٤٢٢ في `process-payment/index.ts` (سطور ٤٠٨–٤١٥) بيرجّع `error` = `postError.message` و`code` = `postError.code` بس، مفيش `details` — فـ`DETAIL` مابيوصلش للعميل على المسار ده. المقترح المطروح: حقل منظم ومنقّى، أو عقد خطأ موثّق. **مش رجوع للقيمة الخام، ومش قرار هنا.**

**ب) فرق التطبيع مع دالة دومين الفاتورة.**
`create_payment_posted` بتعمل `NULLIF(btrim(p_payload->>'payment_method'), '')` قبل التحقق (سطر ٩٠). مسار الفاتورة بيعمل cast خام للـenum من غير أي تطبيع: `COALESCE((p_header->>'payment_method')::payment_method, 'cash'::payment_method)` (`20261205230000_cash_invoice_register_link.sql` سطر ١٠٧)، و`(p_header->>'payment_method')::payment_method IS DISTINCT FROM v_stored_method` (سطر ٧٨). يعني `' cash '` بتتقبل في الدفعة وفي الفاتورة ترمي `22P02`، و`''` في الفاتورة ترمي خطأ enum مش كود مفهوم. **الحزمة دي مابتلمسش دومين الفاتورة.**

**ج) الحارس مش مربوط في الـworkflows اللي على الفرع.**
`scripts/db/check-migration-versions.mjs` مربوط فعلًا في `.github/workflows/db-gates.yml` سطر ٤١ — **بس على `main`**. و`db-gates.yml` نفسه مش على الفرع (والفرع ناقص ١٧ ملف `.sql` من `main` — القايمة في البيان §٣)، فالمفحوص على الـPR هو `ci.yml` · `ux2a-exit-gate.yml` · `ux3a-wave1-gate.yml` بس، ومفيش فيهم الحارس.
`npm run check:grants` (`scripts/check-function-grants.sh`) — مفيش أي workflow بينده عليه، لا على `main` ولا على الفرع.
ومفيش job بيشغّل سكربتات قياس الحزمة (`docs/payments/measurement/`) ولا بيقارن جسم رسالة القاعدة بجسم رسالة الـEdge.
**الربط محتاج كوميت على الـworkflows + دمج `main`، مش كوميت مستندات.**

**د) الذرية.**
مسجّلة زي ما المراجع سجّلها، مش متقررة هنا. اللي بيتأكد منه: الصف والقيد وحركة الخزنة كلهم في نفس النداء والمعاملة. اللي برّاه: `process-payment` بيقرا رصيد العميل بعد النداء كقراءة منفصلة (سطر ٤١٩)، وفشلها بيرجّع `customer_balance_known: false` — مش صفر.

**هـ) التقسيط المحصل نقدًا مش قابل للتعبير.**
`installment` مع صندوق مرفوض `REGISTER_NOT_ALLOWED` (الصف ٧ في جدول ٣ فوق). فدفعة تقسيط استلمها الكاشير نقدًا مالهاش مسار في العقد الحالي. **مسجّل، مش متغيّر.**

**و) الدالة المساعدة `_payment_row_and_journal` قابلة للنداء من `service_role`.**
الـACL بعد التطبيق `{postgres=X/postgres,service_role=X/postgres}` — يعني أي كود شغال بـ`service_role` يقدر يناديها مباشرة ويكتب دفعة وقيد من غير ما يعدّي على فحوص `create_payment_posted`. **مسجّل، مش متغيّر.**

**ز) تعليق في الكود لسه بيقول «حرفيًا».**
`process-payment/index.ts` سطر ١٩٤: «النص بيطابق نص القاعدة حرفيًا لكل كود». التصحيح في المستندات بس؛ التعليق نفسه محتاج كوميت كود، وده مش في الكوميت ده.
