# MANIFEST — حزمة v15

**عدد الملفات:** 23  
**الفرع:** `fix/db-posted-functions-v15`  
**قاعدة القياس:** قاعدة اختبار محلية مبنية من ملفات المستودع  
**تاريخ القياس:** ٢٦ ديسمبر ٢٠٢٦

> كل بصمة تحت محسوبة بـ`sha256sum` على الملف اللي جوه الأرشيف نفسه. أرقام التحقق كلها متعلّمة بالمرحلة اللي أنتجتها.

## جدول الملفات

| # | المسار | بايت | sha256 | الدور في الحزمة | مرحلة التنفيذ |
|---|---|---|---|---|---|
| 1 | `supabase/migrations/20261225230000_post_document_atomic_period_lock_idempotency_tenant.sql` | 22976 | `0da7ae476047cbd3d79a4792643ec95093b1cb1a10dfab981cafbcff8aad3ced` | قفل الفترة المالية + منع التكرار + تحقق المستأجر داخل post_document_atomic | ١ |
| 2 | `supabase/migrations/20261225231000_approve_expense_and_payment_posted.sql` | 9268 | `adffb0d2070ba90365985d8383376f6bfa23491fff41f1dcd54f1558f0149f19` | approve_expense_posted + record_payment_posted | ٢ |
| 3 | `supabase/migrations/20261225232000_create_payment_posted.sql` | 6509 | `1a4683895962c3a65ec570227d56b9a81f02913d8a68641c714906582a143fc2` | create_payment_posted — إنشاء الدفعة + قيدها في ترانساكشن واحدة | ٣ |
| 4 | `supabase/migrations/20261225233000_settle_invoices_atomic.sql` | 24825 | `3f9e513cd2d86fbf4cbdd38d4a3845bec5384920e97aa0e91884d10c8e061463` | settle_invoices_atomic + تريجر حركة كاش الدفعة (نسخة 233000) | ٤ |
| 5 | `supabase/migrations/20261225234000_db_layer_guards.sql` | 9864 | `a4947509632c6dfaa7c01d6ff77e7ba58f06ec07eb2978ee83140e7f0de1d0c3` | حراس الطبقة + تجميد كتابة النقدية طول النافذة (بلا فهرس وبلا تريجر دفعة) | ٥ |
| 6 | `supabase/migrations/20261225236000_cash_single_writer.sql` | 20574 | `95b68d7953ee9c054ed8b969cd2b0caed69803e1a12054ce15a5866d46f51aa9` | توكيد التريجر الأصلي + فحص التكرار + إزالة الكاتب اليدوي + الفهرس + تريجر ON CONFLICT + التوكيد + شيل التجميد — ترانساكشن واحدة | ٦ |
| 7 | `supabase/rollbacks/20261225230000_post_document_atomic_period_lock_idempotency_tenant.rollback.sql` | 7622 | `0cb3f67de63aa53f311d78c9fd00e28728daa5212ae4e66bed5cb29bb73500e1` | رجوع 230000 | رجوع |
| 8 | `supabase/rollbacks/20261225231000_approve_expense_and_payment_posted.rollback.sql` | 1252 | `c50e5ed3d4b3d27059782d3eade79b020933e25e93e08b53e2cfc23bdbbad4eb` | رجوع 231000 | رجوع |
| 9 | `supabase/rollbacks/20261225232000_create_payment_posted.rollback.sql` | 451 | `c1bffd0c3548523c244a3b6b286c75044509072610465ab84de396612035f3c1` | رجوع 232000 | رجوع |
| 10 | `supabase/rollbacks/20261225233000_settle_invoices_atomic.rollback.sql` | 8841 | `0055b2bb197133879f1853f5774b9bcd0a51de86748c48cb6b782752101a4dc7` | رجوع 233000 | رجوع |
| 11 | `supabase/rollbacks/20261225236000_cash_single_writer.rollback.sql` | 19331 | `997da9ba64e3fe8acddddf1c6b055d5356f2e45c0eb9b46df4a5b5b8c27a761a` | رجوع 236000 + 234000 (الوحيد المعتمد) — بيرجّع التعريفات، مش بيمسح بيانات | رجوع |
| 12 | `supabase/verifications/20261225230000_post_document_atomic.verify.sql` | 10862 | `7255f7824929b0a81c1702016fe6fabb5720ae782d9e0d849a1cf87551a559ba` | تحقق 230000 | تحقق |
| 13 | `supabase/verifications/20261225233000_settle_invoices_atomic.verify.sql` | 12857 | `75dda2a45b00dea48f5b664af6096582920085858e9ddaf44f62d9ee782e856c` | تحقق 233000 | تحقق |
| 14 | `supabase/verifications/verify_stage.sql` | 14004 | `de75ef4e2445f86bc9ce2979a55e77ad5113739eb61608f13800de67ea4ff180` | تحقق المرحلة المجمّع | تحقق |
| 15 | `supabase/verifications/20261225236000_cash_single_writer.verify.catalog.sql` | 7103 | `dd51b303cc191b2e23b4ed34350a453f4fe54c3e3f72a03f4a9791629543470a` | فحص كتالوج فقط — ١٤ فحص، بلا كتابة | تحقق |
| 16 | `supabase/verifications/20261225236000_cash_single_writer.verify.behaviour.sql` | 10324 | `e170b8a5a2f09e5e110efcd630cd4a81cf13ac9b08a9d4d7bcbaa45bfb5473ce` | اختبار سلوكي معزول داخل ترانساكشن + ROLLBACK — ١٤ فحص، صفر أثر | تحقق |
| 17 | `supabase/verifications/20261225236000_DEPLOY_ORDER_v15.md` | 9974 | `b929aae8aac10a6c06e7f04e781c71acbda125d84eb67e6e675f13acf76e5dbc` | ترتيب النشر + النافذة + الجرد المصحّح + أرقام متعلّمة بالإصدار | توثيق |
| 18 | `supabase/functions/process-payment/index.ts` | 13157 | `df5603806990c9d25fb07bbcd00ff67c9e618f7cb017b3abae3872ddcd2399cc` | Edge: نوع الطريقة = enum + تحقق وقت تشغيل 400 قبل الـRPC + cash_register_id | كود |
| 19 | `src/components/payments/PaymentFormDialog.tsx` | 11283 | `e0a2f71981ec9ac147a8b4410dc7267bddf32f49b1a6c274078340909fc7a3cf` | منتقي الخزنة في شاشة الدفعة (يظهر للكاش) | كود |
| 20 | `src/hooks/usePayments.ts` | 2352 | `0cca24722b39191204c481524842a9e3da01a9e3fa6d80ca597160303281463b` | useCashRegisters hook | كود |
| 21 | `src/lib/repositories/paymentRepository.ts` | 4435 | `a8c7f189434a4d9d6fe47c39a683210a064e696ba19134d6d18c78ef0f515552` | listActiveCashRegisters عبر الـrepository | كود |
| 22 | `src/lib/api/secureOperations.ts` | 13309 | `f9fb7756b7a9e73a82a0ef36411db06494e998aa1df3a4f161333013d8abe695` | PaymentData: نوع الطريقة = enum بالظبط | كود |
| 23 | `src/lib/validations.ts` | 13669 | `c80af6e2f41e00e364fc965e6300543dc7dd3b4b32b6d509059ec15ad370efab` | paymentSchema: cash_register_id إلزامي للكاش | كود |

## ترتيب التنفيذ — ثابت ومُلزِم

`230000` → `231000` → `232000` → `233000` → `234000` → `236000` — ثم الكود.

**مفيش «أي ترتيب».** من لحظة تطبيق `234000` لحد نجاح `236000`، حفظ الدفعات والفواتير النقدية **متوقف** بتريجر `zz_cash_write_freeze` (رسالة `CASH_WRITE_FREEZE`). غير النقدي شغال طول النافذة. `236000` بتشيل التجميد في نهاية ترانساكشنها.

**ليه:** بين 233000 و236000 الكاتب اليدوي والتريجر ممكن يكتبوا حركتين كاش لنفس الدفعة (مقاس: حركتين والرصيد +1000 لفاتورة 500). التجميد بيمنع الحفظ النقدي بدل حركة مزدوجة.

## ملفات مش جزء من الحزمة (وسبب استبعادها)

| المسار | السبب |
|---|---|
| `supabase/rollbacks/20261225234000_db_layer_guards.rollback.sql` | ملغي — ناقصه DROP INDEX وإعادة sync_payment_cash_movement. مش جزء من الحزمة. |
| `20261225235000_* (كل الملفات)` | ملغي — كان مبنيًا على جسم قديم لـsave_invoice_with_items فيه كتابة paid_amount/payment_status. اتحل محله 236000. |
| `supabase/verifications/20261225234000_db_layer_guards.verify.sql` | بيخص النسخة القديمة من 234000 (كانت فيها الفهرس وتريجر الدفعة). فحوصه في verify.catalog لـ236000. |
| `supabase/verifications/20261225236000_DEPLOY_ORDER_v14.md` | ملغي — v15 بتصحّح ترتيب المراحل والنافذة وجرد المستدعين. |

## الرجوع

`20261225236000_cash_single_writer.rollback.sql` بيغطي 236000 + 234000. بيرجّع التعريفات ويشيل الفهرس والتجميد — **مش بيمسح** أي حركة كاش أو دفعة أو قيد اتنفّذ بعد الحزمة. وبعد الرجوع حفظ الفاتورة النقدية بيرجع يكتب حركتين والرصيد يتزوّد مرتين.
