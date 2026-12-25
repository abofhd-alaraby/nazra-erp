# MANIFEST — حزمة v14 (طبقة قاعدة البيانات + كود الدفعة)

**عدد الملفات:** 23  
**الفرع:** `fix/db-posted-functions-v14`  
**قاعدة القياس:** قاعدة اختبار محلية مبنية من ملفات المستودع  
**تاريخ القياس:** ٢٦ ديسمبر ٢٠٢٦

> كل بصمة تحت محسوبة بـ`sha256sum` على الملف اللي جوه الأرشيف نفسه. أرقام التحقق كلها متعلّمة بالمرحلة اللي أنتجتها.

## جدول الملفات

| # | المسار | بايت | sha256 | الدور في الحزمة | مرحلة التنفيذ |
|---|---|---|---|---|---|
| 1 | `supabase/migrations/20261225230000_post_document_atomic_period_lock_idempotency_tenant.sql` | 22976 | `0da7ae476047cbd3d79a4792643ec95093b1cb1a10dfab981cafbcff8aad3ced` | قفل الفترة المالية + منع التكرار + تحقق المستأجر داخل post_document_atomic | ١ |
| 2 | `supabase/migrations/20261225231000_approve_expense_and_payment_posted.sql` | 9268 | `adffb0d2070ba90365985d8383376f6bfa23491fff41f1dcd54f1558f0149f19` | approve_expense_posted + record_payment_posted (ترحيل ذري) | ٢ |
| 3 | `supabase/migrations/20261225232000_create_payment_posted.sql` | 6509 | `1a4683895962c3a65ec570227d56b9a81f02913d8a68641c714906582a143fc2` | create_payment_posted — إنشاء الدفعة + قيدها في ترانساكشن واحدة | ٣ |
| 4 | `supabase/migrations/20261225233000_settle_invoices_atomic.sql` | 24825 | `3f9e513cd2d86fbf4cbdd38d4a3845bec5384920e97aa0e91884d10c8e061463` | settle_invoices_atomic + تريجر حركة كاش الدفعة (نسخة 233000) | ٤ |
| 5 | `supabase/migrations/20261225234000_db_layer_guards.sql` | 8188 | `3bcb9a21b1f3e1f3b825a1384ab64676dd2894ad583735368e93af8cbcaf8792` | حراس الطبقة: سياسات منع الإدخال المباشر + تريجرات المصروف + _has_posted_journal(text,uuid,uuid) — **بدون** الفهرس وتريجر الدفعة (اتنقلوا لـ236000) | ٥ |
| 6 | `supabase/migrations/20261225236000_cash_single_writer.sql` | 19611 | `f523051ad18cb7d646e5b46a86c4fb2db019fef4933a55cdd12760ab2a454a55` | إزالة الكاتب اليدوي لحركة الخزنة من save_invoice_with_items على جسم main + إنشاء الفهرس الجزئي + تريجر الدفعة بنسخة ON CONFLICT + توكيد ربط التريجرات — كلهم في ترانساكشن واحدة | ٦ |
| 7 | `supabase/rollbacks/20261225230000_post_document_atomic_period_lock_idempotency_tenant.rollback.sql` | 7622 | `0cb3f67de63aa53f311d78c9fd00e28728daa5212ae4e66bed5cb29bb73500e1` | رجوع 230000 | رجوع |
| 8 | `supabase/rollbacks/20261225231000_approve_expense_and_payment_posted.rollback.sql` | 1252 | `c50e5ed3d4b3d27059782d3eade79b020933e25e93e08b53e2cfc23bdbbad4eb` | رجوع 231000 | رجوع |
| 9 | `supabase/rollbacks/20261225232000_create_payment_posted.rollback.sql` | 451 | `c1bffd0c3548523c244a3b6b286c75044509072610465ab84de396612035f3c1` | رجوع 232000 | رجوع |
| 10 | `supabase/rollbacks/20261225233000_settle_invoices_atomic.rollback.sql` | 8841 | `0055b2bb197133879f1853f5774b9bcd0a51de86748c48cb6b782752101a4dc7` | رجوع 233000 | رجوع |
| 11 | `supabase/rollbacks/20261225236000_cash_single_writer.rollback.sql` | 18662 | `9b3ecf05f92340e01209f827af0cebcddc81237fadaa22d18dac933feee25da8` | رجوع 236000 + 234000 مع بعض (الملف الوحيد المعتمد للرجوع) | رجوع |
| 12 | `supabase/verifications/20261225230000_post_document_atomic.verify.sql` | 10862 | `7255f7824929b0a81c1702016fe6fabb5720ae782d9e0d849a1cf87551a559ba` | تحقق 230000 | تحقق |
| 13 | `supabase/verifications/20261225233000_settle_invoices_atomic.verify.sql` | 12857 | `75dda2a45b00dea48f5b664af6096582920085858e9ddaf44f62d9ee782e856c` | تحقق 233000 | تحقق |
| 14 | `supabase/verifications/verify_stage.sql` | 14004 | `de75ef4e2445f86bc9ce2979a55e77ad5113739eb61608f13800de67ea4ff180` | تحقق المرحلة المجمّع | تحقق |
| 15 | `supabase/verifications/20261225236000_cash_single_writer.verify.catalog.sql` | 6118 | `14cd81cd23de0abfe77e4f8148c776c1423a9bdbf11aec0c8b696c6080590a97` | فحص كتالوج فقط (قراءة، بلا كتابة) — 11 فحص | تحقق |
| 16 | `supabase/verifications/20261225236000_cash_single_writer.verify.behaviour.sql` | 4820 | `84f691813b073cc93db11d0d92f70c522199ed9570375b11113b7bf8abd998ed` | اختبار سلوكي معزول داخل ترانساكشن + ROLLBACK — 6 فحوص، صفر أثر | تحقق |
| 17 | `supabase/verifications/20261225236000_DEPLOY_ORDER_v14.md` | 8862 | `0f32761d82a84d8bc5db1c8268b55a89d6daa61335f849fbcd924a9eb53c7ab2` | ترتيب النشر + البصمات + أرقام التحقق متعلّمة بالإصدار | توثيق |
| 18 | `supabase/functions/process-payment/index.ts` | 12310 | `78d24873d5ccb6c76c6216171d2a95eb2c6be1be4284d6dda1e1fa3f0df8e819` | Edge: cash_register_id في PaymentData + قيم payment_method مطابقة للـenum | كود |
| 19 | `src/components/payments/PaymentFormDialog.tsx` | 11283 | `e0a2f71981ec9ac147a8b4410dc7267bddf32f49b1a6c274078340909fc7a3cf` | منتقي الخزنة في شاشة الدفعة (يظهر للكاش) | كود |
| 20 | `src/hooks/usePayments.ts` | 2352 | `0cca24722b39191204c481524842a9e3da01a9e3fa6d80ca597160303281463b` | useCashRegisters hook | كود |
| 21 | `src/lib/repositories/paymentRepository.ts` | 4435 | `a8c7f189434a4d9d6fe47c39a683210a064e696ba19134d6d18c78ef0f515552` | listActiveCashRegisters عبر الـrepository | كود |
| 22 | `src/lib/api/secureOperations.ts` | 13620 | `488b2b3643ca7256174e7dbd54ac2fda1ce131aac6d37862d4560941d9b730cd` | PaymentData + cash_register_id وقيم الطرق الصحيحة | كود |
| 23 | `src/lib/validations.ts` | 13669 | `c80af6e2f41e00e364fc965e6300543dc7dd3b4b32b6d509059ec15ad370efab` | paymentSchema: cash_register_id إلزامي للكاش | كود |

## ملفات مش جزء من الحزمة (وسبب استبعادها)

| المسار | السبب |
|---|---|
| `supabase/rollbacks/20261225234000_db_layer_guards.rollback.sql` | ملغي — ناقصه DROP INDEX وإعادة sync_payment_cash_movement. اتمسح من الفرع ومش جزء من الحزمة. |
| `supabase/migrations/20261225235000_cash_single_writer.sql (وكل نسخه)` | ملغي — كان مبنيًا على جسم قديم لـsave_invoice_with_items فيه كتابة paid_amount/payment_status. اتحل محله 236000 المبني على جسم main. |
| `supabase/verifications/20261225234000_db_layer_guards.verify.sql` | بيخص النسخة القديمة من 234000 (كانت فيها الفهرس وتريجر الدفعة). فحوصه انتقلت إلى verify.catalog لـ236000. |
| `supabase/verifications/20261225235000_*` | كل ملفات 235000 الملغاة — اتحل محلها 236000 (كتالوج + سلوك + رجوع + DEPLOY_ORDER). |

## ترتيب التنفيذ

`230000` → `231000` → `232000` → `233000` → `234000` → `236000` — ثم الكود.

الخطوات ٥ و٦ آمنة في أي ترتيب بينهم من ناحية حركة الخزنة: 234000 مبقتش تنشئ الفهرس ولا تريجر الدفعة، و236000 بتعمل الاتنين مع إزالة الكاتب اليدوي في ترانساكشن واحدة.

## الرجوع

`20261225236000_cash_single_writer.rollback.sql` بيغطي 236000 + 234000. الرجوع بيغيّر تعريفات فقط — **مش بيرجّع بيانات ولا حركات** اتعملت بعد التطبيق، وبعد الرجوع حفظ الفاتورة النقدية بيرجع يكتب حركتين كاش والرصيد يتزوّد مرتين.
