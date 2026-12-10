# ملفات ميجريشن متجاوزة

## 20261209142300_invoice_paid_amount_single_writer.sql

`20261209142300_invoice_paid_amount_single_writer.sql` (commit `05a70ff3d`, 3 files) is superseded and must not be pushed to any branch on origin — it raises `ONETIME_TARGET_ROWS_MISSING` on a database built from main.

- **البديل:** `20261210135000_restore_invoice_paid_amount_writers.sql` — نفس تعريفات الدوال والـ triggers الموجودة على القاعدة المنشورة، منقولة بالحرف ومتحقَّق منها بـ `md5(prosrc)`، ومش معتمدة على أي صفوف موجودة مسبقًا.
- **الرجوع:** `supabase/rollbacks/20261209142300_invoice_paid_amount_single_writer.rollback.sql` — بيرجّع كتاب `paid_amount` من تلات دوال ويشيل trigger الحماية. لاحظ إن `guard_payment_customer_matches_invoice` مش بيتشال بالملف ده.
- الكوميت `05a70ff3d` موجود على ٤ فروع محلية ومش على `origin`؛ دفعه لأي فرع بيدخّل ملف بيكسر أي تثبيت جديد من `main`.
