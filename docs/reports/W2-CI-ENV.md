# بيئة الـCI — إصدار Postgres ومصدره

## الإصدار المستخدم
`supabase/postgres:17.12.0.013` — Postgres **١٧**.

## المصدر
`PROJECT_MAP.md:22` — «Backend | Supabase: Postgres 17, RLS on every tenant table, PostgREST, RPC functions».

## حدود الدليل
- ده **وصف في مستند المستودع**، مش إعداد مقروء من المشروع المنشور. **مفيش وصول للمنشورة** (قراءة الكتالوج محجوبة على وصول)، فالإصدار **متحقق من المستند، غير متحقق من المشروع نفسه**.
- `supabase/config.toml` **مفيهوش** `major_version` ولا أي تثبيت إصدار (مقيس بالبحث في الملف).
- رسالة الفشل السابقة ذكرت `/usr/share/postgresql/16/...` — ده كان **إصدار صورة الـrunner** (`postgres:16`) اللي كانت مستخدمة قبل التعديل، **مش** إصدار المنشور.

## لو طلع الإصدار مختلف
تغيير سطر واحد في الملفين: `.github/workflows/w2-schema-fingerprint.yml:13` و`.github/workflows/w2-behaviour.yml:13`.
