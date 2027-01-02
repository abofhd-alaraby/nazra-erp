# دليل حزمة عقد طريقة الدفع

**الرأس: `c30edd7f` + الكوميت اللي فيه الملف ده.** كل رقم تحت اتحسب على شجرة الفرع دي، مش على `main`، ومكتوب جنبه الأمر أو الاستعلام اللي أنتجه.

**خمسة أنواع دليل، مفصولين — كل واحد بيثبت حاجة واحدة بس.**

---

## ١) الترتيب: الترحيل بياخد الآخر فعلاً

**المشكلة:** `20270102080000_payment_posting_functions` على `main` بيعيد تعريف نفس الدالتين بالسلوك القديم. الملف القديم كان `20261230160000` — أقدم، فبيتمسح.
**الحل:** الملف بقى `20270102270000_payment_posting_by_money_destination.sql` (+ تراجع بنفس الرقم).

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
| `trim` | `' cash '` **بتتقبل** (`btrim` قبل التحقق) | `resolveReceiptMethod` بتعمل `trim` الأول — ٣ اختبارات وحدة |
| مبلغ موجب | `0` و`-5` ⇒ `INVALID_AMOUNT` | نفس الفحص قبل أي نداء، نفس الكود |
| سماحية السنت | `due+0.01` **مقبولة** · `due+0.02` ⇒ `AMOUNT_EXCEEDS_DUE` | `amount > remaining + 0.01` |
| فاتورة إلزامية | بلا `invoice_id` ⇒ `INVOICE_REQUIRED` | نفس الرفض بنفس الكود قبل النداء |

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
**بيغطي وحدة العقد المشتركة بس** (القوائم · `resolvePaymentMethod` · `resolveReceiptMethod` · `trim` · رفض `credit` والأسماء القديمة). **مش بيثبت SQL ولا الـEdge ولا أثر أي طريقة على القيد أو الخزنة** — دول في ٣ و٤ فوق.

## ٦) الرجوع — تعريفات، مش بيانات

`supabase/rollbacks/20270102270000_...rollback.sql` بيرجّع تعريفَي الدالتين + نفس كتلة الصلاحيات.
**مابيرجّعش بيانات:** لا صف دفعة، ولا قيد، ولا حركة خزنة. الميجريشن نفسها مابتلمسش صفوف.
**بلا تحكم في المعاملة:** `scripts/deploy/run_package.sh` سطر ٣٦ بيرفض أي سطر `begin|commit|rollback;`، والملف بيتنفّذ بـ`psql --single-transaction -v ON_ERROR_STOP=1`. **اتجرّب:** بيتطبق نضيف على بناء بعد الميجريشن.

## ٧) اللي لسه محتاج CI

- **`deno check`** على `supabase/functions/process-payment/index.ts` — `deno` مش متاح على الصندوق اللي بشتغل عليه، فمشغّلتهوش.
- **بناء كامل من الصفر على `main` + الحزمة** — محتاج سيرفر Postgres محلي مش متاح هنا؛ الاتصال الوحيد المتاح هو pooler المنشورة.

## ٨) النوع في الـEdge توثيق، مش تحقق

`PaymentData.payment_method: PaymentReceiptMethod | string` — النوع بيوثّق العقد، والحارس الحقيقي وقت التشغيل هو `resolveReceiptMethod` قبل أي كتابة. **مش مقدَّم كتحقق نوع.**

## ٩) حد معروف، مرفوع من قبل ومش متصلّح هنا

**الدفعة النقدية على المنشورة بتكتب حركة خزنة** عبر `trg_sync_payment_cash_movement` → `sync_payment_cash_movement()` (١٣٣ صف `payment` في `cash_transactions` · ٦,٠٢١,٠٦٣.٢٦ لـ١٣٣ دفعة نقدية). **الدالة والتريجر مش في المستودع** — صفر ملف في `supabase/migrations/`. فبناء من المستودع بيفقد الحركة. **تسجيلهما تغيير منفصل.**
