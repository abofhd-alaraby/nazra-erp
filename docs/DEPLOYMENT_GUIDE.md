# دليل النشر (Deployment Guide)

## نظرة عامة

النشر هنا مش زر. المسار اللي بيعيد بناء النظام من الريبو:

1. **قاعدة البيانات** بتتبني من ملفات الريبو بترتيب إجباري: `supabase/migrations` ثم `supabase/repairs` ثم `supabase/pending` (المعلّقة بكلمة صاحب القرار).
2. **الدوال** (`supabase/functions`) بتنشر من نفس الكوميت.
3. **الواجهة** بتتبني من نفس الكوميت.

كل خطوة بتتسجل في [`docs/deployment/DEPLOYMENT-LOG.md`](./deployment/DEPLOYMENT-LOG.md). **اللي مش مسجّل، مش حاصل.**

---

## ١) قبل ما تبدأ

```bash
npm run test && npm run typecheck
bash scripts/deploy/self-check.sh          # فحص ثابت، بلا قاعدة
```

- **`self-check.sh` لازم يخرج بصفر.** بيفشل على: تعريف دالة مقفول بـ`$function$` من غير `;` · أي `NOT VALID` · بادئة ترحيل مكرّرة · أي مرجع مشروع أو هوست أو connection string في ملف بيتشحن.
- **نسخة احتياطية قبل أي كتابة** — البند ٦.
- **`DB_URL` في متغير بيئة، مش في ملف ولا في أمر متسجّل في الريبو.**

---

## ٢) قاعدة البيانات — الترتيب إجباري

### ٢.١ الترحيلات

```bash
for f in $(ls supabase/migrations/*.sql | sort); do
  psql "$DB_URL" --single-transaction -v ON_ERROR_STOP=1 -f "$f" || { echo "STOPPED at $f"; break; }
done
```

- **الترتيب بالاسم.** الأسماء `YYYYMMDDHHMMSS_…` فترتيبها الأبجدي هو الزمني.
- **كل ملف في معاملة واحدة.** `psql --single-transaction` (`-1`) هو مالك المعاملة لكل ملف: أي خطأ بيرجّع الملف ده كله، والملفات السابقة تفضل مطبّقة.
- **`-v ON_ERROR_STOP=1` مش اختياري.** من غيره `psql` بيكمّل بعد الخطأ وانت فاكر إن النشر نجح.
- **ما تشغّلاش `psql -f` من غير `--single-transaction` للترحيلات.** ده مسار غير ذري وممكن يسيب أول الملف مطبّق لو جملة بعده فشلت.
- ملفات `*_live_baseline.sql` هي جسم دالة كان شغّال على القاعدة الحقيقية واتنسخ كترحيل. **مش تصميم** — خدها كما هي.

### ٢.٢ الإصلاحات — بعد الترحيلات، مش قبلها

```bash
cat supabase/repairs/README.md     # الترتيب: ١٤ بند، واحد ورا التاني
```

الترحيلات لوحدها **مش** بتعيد بناء قاعدة شغّالة. راجع [`docs/deployment/DRIFT-MAP.md`](./deployment/DRIFT-MAP.md): فيه بند واحد على الأقل (`supplier_payments.payment_number`) لسه **مفيش له ملف** في الريبو، فأي إعادة بناء لازم تتعامل معاه صراحة.

### ٢.٣ المعلّقة

`supabase/pending/` **ممنوع تتشغّل** غير بكلمة صاحب القرار، ملف باسمه. مش جزء من المسار.

### ٢.٤ الصلاحيات بعد أي ترحيل

```bash
DB_URL="$DB_URL" npm run check:grants
```

بيفشل لو أي دالة غير تريجر في `public` بقت قابلة للنداء بمفتاح `anon`. أي دالة جديدة محتاجة `revoke execute … from public, anon` و`grant execute` للدور الصح في نفس الترحيل.

### ٢.٥ ليه مفيش `db push`

جدول تاريخ الترحيلات مش متطابق مع الملفات، فالأمر بيحاول يعيد تطبيق اللي اتطبّق أو يتخطى اللي لسه. وكمان الترحيلات مش standalone: أول دفعة منها بتفترض `auth.users` ودوال مساعدة موجودة، فقاعدة Postgres فاضية عادية مش هتشتغل. المسار هو `psql` بالترتيب.

### ٢.٦ `supabase/config.toml`

فيه `project_id`، وده **مش بالضرورة** نفس القاعدة اللي بتنشر عليها. **متعتمدش عليه كوجهة** — مرّر الوجهة بنفسك واتأكد منها قبل أي كتابة.

---

## ٣) الدوال (`supabase/functions`)

```bash
npx supabase functions deploy <name> --project-ref "$PROJECT_REF"
```

- **كل دالة معلنة في `supabase/config.toml` لازم يكون لها مجلد في `supabase/functions/`.** دالة معلنة بلا مجلد بتفشّل النشر كله.
- `SUPABASE_SERVICE_ROLE_KEY` بيتظبط كسر للدالة على البيئة، **مبيتحطش في الكود ولا في الريبو**.

---

## ٤) الواجهة

```bash
npm run build      # من نفس الكوميت اللي في السجل
```

- المتغيرات `VITE_SUPABASE_URL` و`VITE_SUPABASE_PUBLISHABLE_KEY` بتتقرا من بيئة النشر، **مش من الريبو**.
- المفتاح اللي في الواجهة publishable بالتصميم. الحماية من RLS مش من إخفاء المفتاح.

---

## ٥) بعد النشر

- **صف في `docs/deployment/DEPLOYMENT-LOG.md`** قبل ما تقفل التذكرة.
- تحقق سريع: الدوال اللي المفروض تكون متاحة، `check:grants` نضيف، RLS موجود على أي جدول جديد.

---

## ٦) النسخ الاحتياطي والاسترداد

```bash
pg_dump "$DB_URL" -Fc -f "backup-$(date +%Y%m%d-%H%M).dump"
pg_restore --clean --if-exists -d "$DB_URL" backup-YYYYMMDD-HHMM.dump
```

- **نسخة قبل أي ترحيل، دايماً.**
- الاسترداد بيمسح اللي بعده. متشغّلوش وانت مش متأكد من النسخة.
- العميل لازم يكون بنفس النسخة الرئيسية للسيرفر أو أحدث؛ عميل أقدم بيرمي أخطاء على أوامر الفحص.

---

## ٧) استكشاف الأخطاء

| الأعراض | السبب | الحل |
|---|---|---|
| `syntax error at or near "DROP"` بعد تعريف دالة | `$function$` القافل مش متبوع بـ`;` | ضيف `;` — و`self-check.sh` بيلقطه |
| `cannot use "NOT VALID"` أو تحذير قيد | محاولة تمرير قيد غير متحقق | ممنوع في الريبو. القيد يتصلح في الترحيل نفسه |
| `new row violates row-level security policy` | RLS أو `tenant_id` ناقص | راجع السياسة والصف |
| `Function not found` | المجلد ناقص أو الدالة مش منشورة | راجع `config.toml` × `functions/` |
| `permission denied for function` | drift في الصلاحيات | `npm run check:grants` |
| `relation "auth.users" does not exist` | بتشغّل على Postgres فاضي | المسار بيفترض قاعدة فيها مخطط `auth` |

---

## ٨) الموارد

- [`docs/deployment/DEPLOYMENT-LOG.md`](./deployment/DEPLOYMENT-LOG.md) — سجل النشر
- [`docs/deployment/DRIFT-MAP.md`](./deployment/DRIFT-MAP.md) — الفرق بين الوثيقة والريبو
- [`supabase/repairs/README.md`](../supabase/repairs/README.md) — ترتيب الإصلاحات
- [`PROJECT_MAP.md`](../PROJECT_MAP.md) §6 و§7
- [`docs/API_DOCUMENTATION.md`](./API_DOCUMENTATION.md) · [`docs/DATABASE_SCHEMA.md`](./DATABASE_SCHEMA.md)
