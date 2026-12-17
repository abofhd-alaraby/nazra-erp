# ops/rollback — ملفات رجوع تنفيذية (خارج سلسلة الترحيلات)

المجلد ده **مش** مجلد ترحيلات. أي أداة بتنفّذ الملفات المعلّقة بالترتيب (زي `supabase db push`
أو أي runner بيقرا `supabase/migrations/`) **ما بتشوفش** الملفات اللي هنا: مفيش رقم وقت في
الاسم، ومفيش ترتيب ضمني، والمكان نفسه بره `supabase/`.

**الحزمة دي خط التصنيف والرجوع بس.** بوابة الحقول `20261217009000_money_field_level_gate.sql`
ملف منفصل ومش جزء منها.

## الملفات

| الملف | الغرض |
|---|---|
| `role_base_rollback.sql` | رجوع تصنيف الأدوار (`20261210590000_fill_default_custom_role_base_role`) |

## إزاي تشغّله

```sql
SET nazra.rollback_run_id     = '<run_id>';
SET nazra.rollback_authorized = 'YES';
SET nazra.rollback_actor      = '<who>';
\i ops/rollback/role_base_rollback.sql
```

**المشغّل لازم يكون `psql -v ON_ERROR_STOP=1`** (أو `ops/preflight.sh` اللي بيفرضه).
من غير كده psql بيكمّل بعد الخطأ ويرجّع 0، ووعد كود الخروج مش مضمون.

## الإذن والبصمة

- `nazra.rollback_authorized` **شرط جوه السكربت، مش إثبات إذن بشري.** أي حد يقدر يشغّل
  الملف يقدر يضبطه؛ الإذن قرار خارج القاعدة ومسؤوليته على المشغّل.
- `nazra.rollback_actor` **بيان** بمن نفّذ، مش تحقق هوية.
- **ربط البصمة:** ملف التصنيف بيتحقق من **شكل** `nazra.pkg_sha256` بس (٦٤ hex). الربط
  ببايتات الملف بيحصل في `ops/preflight.sh` فقط. **التشغيل المباشر بـ`psql` بيفقد الربط
  ده** — البصمة ساعتها بيان مش إثبات.

## الحالة

`state` في `private.role_base_snapshot`، بنفس قاموس الجدول: `OPEN` · `PARTIAL` · `COMPLETE`.
و`state` بيدوّر **دورة الرجوع** مش دورة التصنيف: `OPEN` بعد تصنيف ناجح معناها
«مفيش رجوع اتعمل»، مش «التصنيف ناقص». كل محاولة بتزوّد `rollback_attempts` وبتسجّل
`rollback_actor`، والسبب بيتسجل في `rollback_note` (`reason=RESTORED` أو `reason=NOTHING_PENDING`).

## النتيجة — سطر واحد لكل تشغيل

| الحالة | المعنى | كتابة | exit |
|---|---|---|---|
| `RESULT=ROLLBACK_NO_CHANGE` | `state` كانت `COMPLETE` قبل التشغيل | **صفر** | 0 |
| `RESULT=ROLLBACK_COMPLETE` | رجوع كامل، أو إقفال بسبب مسجّل | آه، مسجّلة | 0 |
| `RESULT=ROLLBACK_PARTIAL` | رجوع ناقص **اتثبت** | آه، مسجّلة | ≠ 0 |

- `SQLSTATE 23514` (`ROLLBACK_PRECONDITION_FAILED / …`) = **صفر تغيير**.
- `SQLSTATE P0001` (`ROLLBACK_PARTIAL_COMMITTED`) = **فيه تغيير متسجل**؛ متعيدش تلقائيًا.

## الصفوف اللي مش هترجع (مصيرها، مش حالة معلّقة)

`PARTIAL` **حالة نهائية تحتاج تدخّل بشري**، مش حالة مستنية الأبد. الأداة ما بتعيدش
المحاولة تلقائيًا، و`ROLLBACK_MANUAL` بيطبع الأعداد بالسبب. الصفوف دي بتتسرد بالاستعلام:

```sql
SELECT s.role_id, s.role_name, s.tenant_id,
       s.base_role_before, c.base_role AS current_value,
       CASE WHEN c.id IS NULL THEN 'DELETED' ELSE 'MODIFIED_AFTER_FILL' END AS reason
  FROM private.role_base_snapshot s
  LEFT JOIN public.custom_roles c ON c.id = s.role_id
 WHERE s.run_id = '<run_id>'
   AND (c.id IS NULL OR c.base_role IS DISTINCT FROM s.base_role_before);
```

- **`DELETED`**: الدور نفسه اتشال. مفيش صف يترجع؛ القرار إداري (إعادة إنشاء الدور أو تركه).
- **`MODIFIED_AFTER_FILL`**: القيمة اتغيّرت بعد التعبئة فـ`xmin` اختلف. الأداة ما بتلمسوش
  (اتجاه آمن) — التصحيح يدوي وبمراجعة، مش إعادة تشغيل عمياء.

## ربط كل محاولة

كل صف في `rollback_note` بيحمل: `version` و`sha` و`captured_at` بتاعة **التشغيل الأصلي**،
و`attempt_at` و`actor` بتاعة **المحاولة**. `actor` **بيان ممرّر من المشغّل، مش تحقق هوية** —
مفيش في القاعدة حاجة تثبت إن اللي نفّذ هو اللي كتب الاسم.

## التزامن

الملف بياخد `pg_try_advisory_xact_lock` على `(rollback, run_id)` في أول المعاملة. محاولة
متوازية لنفس التشغيل بترجع `ROLLBACK_IN_PROGRESS` (SQLSTATE 55P03) قبل أي قراءة أو كتابة.

## حدود معروفة

- الصف اللي اتعدّل بعد التشغيل ما بيترجعش (`xmin` اتغيّر) وبيتسجل `not_restored`.
- `VACUUM FREEZE` أو استرجاع بيغيّر `xmin` → الصف بيتخطى. الاتجاه آمن.
- رجوع قيمة `NULL` **نجاح** مش فشل: الدور بيرجع «غير مصنّف»، والبوابة بتعامله كغير مدير
  لحد ما يتصنّف تاني.
