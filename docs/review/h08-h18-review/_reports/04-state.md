# حالة الحزم — آخر تحديث ٢٨ ديسمبر ١٠:٢٨م

## منفذ على المنشورة ومتحقق (من جلسات سابقة)
H08 `fd71bf69…` · 3.3 `c6cf1d72…` · H13 `b3c9ea0f…` · H15 counters `64ff9691…` (بلا بصمة في `migration_log` — صف ٢٢) · H15 single_path `7851f13d…` · H16 `ffa2d894…` · (أ) التواريخ `c18210a8…` · (ب) تصحيح تواريخ القيود `41f4a494…` (مستني وكيل العمليات).

## H08b — void_invoice
**v3 هي السارية. v1 وv2 ملغيين.**
```
/workspace/h08b/20261228210000_h08b_void_invoice_idempotent.sql
  sha256 037429ac79e0ef9386349bc6d7eeb60370642ab1489626b30eab0491034ffe49
/workspace/h08b/h08b-rollback-v3.sql
  sha256 9c8188d5f3aa9a403b225e5ffae4631529e7448f346a13913d85d5906a023e58
```
- `SELECT * INTO _inv … FOR UPDATE` (نفس جملة القراءة).
- فهرس فريد جزئي `uq_journals_invoice_void_once` على `journals (tenant_id, source_id) where source_type='invoice_void'`.
- إعادة محاولة على ملغاة + عندها عكس ⇒ `{success:true, already_voided:true, reason_code:'ALREADY_VOIDED', reversing_journal_id}`.
- ملغاة بلا عكس ⇒ `ALREADY_CANCELLED_NO_REVERSAL` (`P0001`).
- `md5(prosrc)`: `c5b9491f…` → رجوع `b7be48295f26723e5df3dd081d1600ba` = المنشورة.
- **شرط تنفيذ:** الواجهة تقرا `already_voided` قبل ما الحزمة تنزل.
- أربع تجارب متقاسة: تزامن (عكس واحد + نفس الـjournal id) · إعادة تتابع · ذرّية بعد rollback (صفر أثر) · الفهرس بيرفض إدخال عكس تاني.

## H08c — أقفال الدوال اللي بتعدّل مبالغ
**v3 هي السارية (FOR NO KEY UPDATE). v2 (FOR UPDATE) ملغية — كانت بتعمل ٣١ جمود.**
```
/workspace/h08c/20261228220000_h08c_amount_locks_nokey.sql
  sha256 0db84cd380d724992fbbfd38c39796efee110678becd82f4e80e27c8f75dacb7
/workspace/h08c/h08c-rollback.sql
  sha256 757828d9b1eddb614c38a60187dbb7116b9d00ea779f104e306befeae632e40f
```
- `sync_credit_note_amount`: `SELECT status … FOR NO KEY UPDATE` قبل `SUM`.
- `recompute_invoice_paid_amount`: `… for no key update` أول الدالة.
- بصمات: recompute `4cdbd7fd…` → `e3ff56bf…` → `4cdbd7fd…` · sync `d3d16b12…` → `c79417b8…` → `d3d16b12…`.
- **عيب متقاس:** ٣٠ مقابل ٢٠ (lost update على `credit_notes.amount`).
- **تحصين مش عيب:** `recompute_invoice_paid_amount` — `nz_payment_requires_approved_invoice` بيسلسل أصلًا.
- **الجمود:** `FOR UPDATE` = ٣١ جمود · `FOR NO KEY UPDATE` = صفر · الأصل = صفر.
- قايمة الكتّاب في `/workspace/h08c/writers.md`.
- ترتيب الأقفال العام: `invoice_items → credit_notes → payments → invoices → product_stock → journals → journal_entries`.

## خط أساس D-436 (H11)
- ١٧٥ فاتورة معتمدة · ١٦ بإشعار تسليم (٩٪) · **١٥٩ بلا تكلفة وبلا تصنيف**.
- ٥١٠٠: ١٦ سطر مدين ١٩١,٣٥٠ (delivery_note) · ٢١ سطر دائن ٢٢٧,٣٨٨ (credit_note_inventory) · صافي −٣٦,٠٣٨.
- `document_posting_log`: ٣٠٤ صف كلهم `posted`، صفر `failed` ⇒ `COST_BASIS_UNCONFIRMED` عمره ما اشتغل.
- المواصفة: `/workspace/h11/spec-for-money-agent.md` (اتبعتت للوالد).

## H18
`/workspace/h18/close-6.8-10.10.md` — اتقفل بحدود (D-437). القياس اللي هيفتحه مش متاح.

## بيئة محلية
PG16 على `/tmp/pgdata` منفذ 5434 — بتموت مع كل restart:
`pg_ctl -D /tmp/pgdata -o "-p 5434 -k /tmp -c listen_addresses=127.0.0.1" -l /tmp/pg.log start`
`postgres` = المنشورة + حزم مطبّقة · `nazra_clean` = استرجاع نضيف للاختبار · سكربت الاسترجاع `/workspace/restore.sh`.
**دائمًا رجّع الحزم على `nazra_clean` قبل أي قياس** — الحزم بتفضل مطبقة من الجلسة اللي فاتت.
