# ملاحظات تنفيذ الميجريشنز

## سجل التنفيذ `public.migration_log`

- كل ملف ميجريشن جديد لازم **آخر عبارة فيه** تكون `insert into public.migration_log (...)` بتسجّل نفسها: `filename` · `file_sha256` · `file_lines` · `environment` · `touched_objects`.
- `applied_by` و `applied_at` بيتكتبوا تلقائيًا من الجلسة (تريجر `public.migration_log_stamp`). الملف مايكتبهمش، ولو كتبهم بيتقالبوا.
- `environment` لازم تتعلن قبل التشغيل: `set nazra.env = 'published'` أو `'copy'`. الملف بيرفض ينفّذ من غيرها.
- الجدول append-only: `UPDATE` و `DELETE` و `TRUNCATE` مرفوضين بتريجر. التصحيح بيتم بالإضافة مش بالتعديل.
- أي DDL يدوي بدون ملف يتسجّل بنفس الطريقة بـ `filename = 'manual'`، و `file_sha256` = بصمة نص الصف نفسه.
- `touched_objects` بصيغة قابلة للدوران بالكائن: `table:` · `function:` · `constraint:` · `trigger:` · `index:` · `view:` · `policy:`.

## عن الصفوف التاريخية في `20261210132000_migration_log.sql`

`applied_at` بيتختم وقت الإدخال، فالصفوف التلاتة التاريخية في الملف ده بتحمل وقت الإدخال (`10:28:09` EET) مش وقت تنفيذها الأصلي. الأوقات الأصلية (EET): `10:10:29` · `10:19:57` · `10:21:03`، ومكتوبة كاملة في صف التصحيح (`filename = 'manual'`) في نفس الجدول.

**الملفين في المجلد ده هما بالحرف اللي اتنفّذ على القاعدة المنشورة**، والهاش اللي في أول سطر كل ملف بيطابق بايتاته.
