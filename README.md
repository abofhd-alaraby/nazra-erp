# نظرة (Nazra) — نظام إدارة الأعمال الذكي

نظام ERP عربي متكامل لإدارة العملاء والمبيعات والمخزون والمحاسبة، مع دعم العمل بدون إنترنت وتعدد الشركات (Multi-tenant).

## المنصة

- **الواجهة**: React 18 + Vite 5 + TypeScript + Tailwind CSS + shadcn-ui
- **الباك إند**: Lovable Cloud (PostgreSQL + Auth + Edge Functions + Storage)
- **PWA**: يعمل بدون إنترنت مع مزامنة تلقائية عند عودة الاتصال
- **اللغة**: عربية (RTL) كاملة + خط Cairo

## تعريف واحد للأرقام (H14)

كل رقم في التقارير يُعرَّف في مكان واحد: `src/lib/reports/inclusion.ts`.
هناك تُحدَّد حالات المستند التي تُحتسب، وحقل التاريخ الذي تُقاس عليه الفترة،
وطريقة قراءة الرصيد (`total_amount - paid_amount`)، والجملة التي تُطبع تحت
الرقم كسطر أساس. أي شاشة تعرض رقمًا تقرأ تعريفه من هذا الملف.

### المشتريات: من أمر الشراء إلى فاتورة المشتريات

`purchase_orders` فارغ في قاعدة البيانات الحالية (صفر صف)، فكان «إجمالي
المشتريات» يُحسب من جدول فارغ ويظهر صفرًا. بعد تحويل المصدر إلى
`purchase_invoices` (الحالات `posted` و`paid` فقط) أصبح الرقم 1,500,114.60.
هذا تصحيح لا تراجع: كل رقم أرباح حُسب قبل التحويل كان يحتسب المشتريات بصفر.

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
- `docs/MIGRATION_BUILD_TRAPS.md` — مصايد بناء الميجريشنز: اقراه قبل ما تصلّح بناءً واقع.

## الأمان

- جميع الجداول محمية بـ Row Level Security (RLS) مع عزل `tenant_id`.
- العمليات الحساسة (المدفوعات، الترحيل المحاسبي) تمر عبر Edge Functions أو RPCs ذرية.
- مفتاح `VITE_SUPABASE_PUBLISHABLE_KEY` في الواجهة هو **publishable** بالتصميم — الحماية تأتي من RLS وليس من إخفاء المفتاح.

## Function grants (FIX-051)

The real protection is the default privileges set by `20261204270000_default_privileges_functions.sql`: a function
created by postgres gets EXECUTE for `authenticated` and `service_role` only, never for anon or PUBLIC. Do not
replace it with `ALTER DEFAULT PRIVILEGES ... IN SCHEMA public REVOKE ...`: measured, that form leaves PUBLIC's
built-in EXECUTE in place. A function that must be service-role only still needs its own `revoke ... from authenticated`.

## After every migration (mandatory)

Second net, not the primary protection. Run `DB_URL="postgres://..." npm run check:grants`. It fails if any non-trigger function in `public`
is callable with the anon key. New functions get PUBLIC execute by default, so every migration that
creates one needs `revoke execute ... from public, anon; grant execute ... to authenticated` (or
`service_role` when only edge functions call it). It is not wired into the Vercel build because the
build has no database credentials; this is a manual step.

## قراءة الأرقام: الصفر رقم، والشرطة اعتراف

Two rules every screen, report and widget follows. They exist because a failed
read used to look exactly like an empty result, and a number that reads as fact
is worse than a number that is missing.

1. **A zero is a number, a dash is an admission.** When a read that feeds a
   figure fails, the screen shows `—` or a named "could not read" state, never
   `0`. "0 مبيعات" and "مش قادر أقرا المبيعات" are different sentences, and only
   one of them is about the business.
2. **"مفيش" and "مش قادر أقرا" never share a sentence.** Every queryFn captures
   its error and the hook returns it (`errors`), so the screen can tell the two
   apart. `if (error) return []` and `data || []` on a read are the same bug:
   they turn a failure into an empty result.

Corollary: an "all clear" message is only valid after a successful read. A
warning screen that cannot read must warn, not reassure.

Money display: `formatMoney` joins the amount and the currency with U+00A0 so a
total never wraps mid-amount. That joiner is display-only. Any path that reads,
exports (CSV/Excel) or copies a number passes `plain: true`.
