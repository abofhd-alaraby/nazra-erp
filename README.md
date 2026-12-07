# نظرة (Nazra) — نظام إدارة الأعمال الذكي

نظام ERP عربي متكامل لإدارة العملاء والمبيعات والمخزون والمحاسبة، مع دعم العمل بدون إنترنت وتعدد الشركات (Multi-tenant).

## المنصة

- **الواجهة**: React 18 + Vite 5 + TypeScript + Tailwind CSS + shadcn-ui
- **الباك إند**: Lovable Cloud (PostgreSQL + Auth + Edge Functions + Storage)
- **PWA**: يعمل بدون إنترنت مع مزامنة تلقائية عند عودة الاتصال
- **اللغة**: عربية (RTL) كاملة + خط Cairo

## بنية المشروع

```
src/
├── components/      # مكونات الواجهة المعاد استخدامها
├── pages/           # صفحات النظام (مرتبطة بالـ routes)
├── hooks/           # React hooks مخصصة
├── lib/             # خدمات، utilities، مولدات PDF/Excel
├── integrations/    # عميل Supabase (مولَّد تلقائياً)
└── __tests__/       # اختبارات وحدات + تكامل + أمان

supabase/
├── functions/       # Edge Functions (Deno)
└── migrations/      # ترحيلات قاعدة البيانات

docs/                # توثيق فني وتقارير المراجعة
e2e/                 # اختبارات Playwright شاملة
```

## التشغيل المحلي

```sh
npm install
npm run dev
```

ثم افتح `http://localhost:5173`.

## التحرير

- **Lovable**: عبر [محرر المشروع](https://lovable.dev) — التغييرات تُرفع تلقائياً.
- **محلياً**: استنسخ المستودع، عدّل، ثم ادفع.
- **GitHub Codespaces**: اضغط Code → Codespaces → New codespace.

## النشر

عبر Lovable: Share → Publish. لربط دومين مخصص: Project → Settings → Domains.

## التوثيق الفني

- `docs/SYSTEM_AUDIT_2026_05.md` — أحدث مراجعة أمنية وأدائية.
- `docs/DATABASE_SCHEMA.md` — مخطط قاعدة البيانات.
- `docs/API_DOCUMENTATION.md` — مرجع Edge Functions.
- `docs/DEPLOYMENT_GUIDE.md` — دليل النشر للإنتاج.

## الأمان

- جميع الجداول محمية بـ Row Level Security (RLS) مع عزل `tenant_id`.
- العمليات الحساسة (المدفوعات، الترحيل المحاسبي) تمر عبر Edge Functions أو RPCs ذرية.
- مفتاح `VITE_SUPABASE_PUBLISHABLE_KEY` في الواجهة هو **publishable** بالتصميم — الحماية تأتي من RLS وليس من إخفاء المفتاح.

## Function grants (FIX-051)

The real protection is the default privileges set by `20261204270000_default_privileges_functions.sql`: a function
created by postgres gets EXECUTE for `authenticated` and `service_role` only, never for anon or PUBLIC. Do not
replace it with `ALTER DEFAULT PRIVILEGES ... IN SCHEMA public REVOKE ...`: measured, that form leaves PUBLIC's
built-in EXECUTE in place. A function that must be service-role only still needs its own `revoke ... from authenticated`.

## قاعدة البيانات: ممنوع `supabase db push` (إجباري)

- الـmigrations بتتطبق بالـrunner الموجود في `supabase/runner/` مع `psql`. **مفيش `supabase db push` من الريبو**، ومفيش `supabase link`.
- `supabase/config.toml` مثبَّت على مشروع واحد بس (المنشور). أي ref مختلف = وقف.
- `supabase/.temp/` **مش متتبَّع**. الملفات دي بتتكتب محليًا بأمر `supabase link`، ووجودها في الريبو بيخلّي الـCLI يقصد مشروع من غير ما حد يقصد.
- الفحص: `bash scripts/guard-project-ref.sh` — بيرجع 1 لو الـref مش المتوقع، أو `.temp` متتبَّع، أو `SUPABASE_PROJECT_ID` في البيئة بيشاور على مشروع تاني.

## After every migration (mandatory)

Second net, not the primary protection. Run `DB_URL="postgres://..." npm run check:grants`. It fails if any non-trigger function in `public`
is callable with the anon key. New functions get PUBLIC execute by default, so every migration that
creates one needs `revoke execute ... from public, anon; grant execute ... to authenticated` (or
`service_role` when only edge functions call it). It is not wired into the Vercel build because the
build has no database credentials; this is a manual step.
