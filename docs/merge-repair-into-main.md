# فرع `merge/repair-into-main`

## إيه ده

دمج فرع الإصلاح `fix/illness4-install-gaps` (`b47f3aeb2d3d26ad9e44114e1fcfce378c901f89`) في `main` (`8dad1f3c6f3b6eb946933541d18e6adc11c79daa`).

**صفر تعارضات نصية** — git دمج تلقائيًا، ومفيش `-X ours` ولا `-X theirs` ولا قرار ترتيب ميجريشنات اتاخد باليد.

## ⚠️ قبل أي تطبيق على قاعدة مستضافة

**الفرع فيه 370 ميجريشن، و`main` عليه 331. يعني 39 ميجريشن جديد هيتطبقوا مرة واحدة.**

- `migration_log` هيكسب **39 صف في يوم واحد**.
- **لازم حد يقيس على القاعدة بعد التطبيق**، مش يفترض إن الدمج ناجح لأنه اندمج.
- الفرق المتوقع بعد التطبيق: **صفر ناقص** بعد استثناء `docs/expected-divergences.md`.

## اللي الفرع بيصلحه

| البند | الملف |
|---|---|
| مسح سياسات h01a على `tenants`/`user_tenants` (كان بيكسر 5 مسارات كتابة من العميل) | `20261230021000` — الـDO block اتشال وبقى تعليق |
| `chart_of_accounts_code_key` + `invoices.idx_invoices_warehouse` | `20261230101000` |
| 4 أعمدة ناقصة في `private.truncate_revoke_before` | `20261230102000` |
| RLS على `money_gate_baseline` + `security_invoker` على `v_invoice_totals_exceptions` | `20261230103000` |
| pkey `truncate_revoke_before` + `backup_runs_status_chk` | `20261230104000` |

## حادثة ٣٠ ديسمبر

`20261230021000_h01a_provisioning_foundation.sql` اتنفذ على الشغّالة **٠٠:٠٧Z** ومسح خمس سياسات كتابة على `tenants` و`user_tenants`، فاتقفلت خمس مسارات كتابة من العميل (إنشاء شركة، حفظ إعدادات الشركة، إنشاء/تعديل شركة من لوحة الإدارة، إضافة مستخدم لشركة).

**الرجوع:** `revert_h01a_tenant_policies.sql` اتنفذ على الشغّالة **٠٧:٤٢Z** (`migration_log` صف ٥٩)، والسياسات رجعت بنصها الحرفي. **الملف مش في الريبو** لأنه إصلاح تشغيلي على قاعدة شغّالة، مش ميجريشن.

**السبب الجذري في الريبو اتصلح** (الـDO block اتشال)، فبناء نضيف مش هيمسحهم تاني.

## بند منفصل: `Edge functions check`

الفرع ده كان بيضيف وظيفة `Edge functions check` في `.github/workflows/ci.yml` (تشغيل `deno check` و`deno lint` على كل دالة). **اتشالت من الفرع بقرار ٣٠ ديسمبر**، والملف رجع نسخة `main` بالحرف، لسببين:

1. **فصل مسؤوليات:** شغل الفرع إن الريبو يطابق الشغالة (ميجريشنات وكود)، والفحص الجديد حاجة تانية.
2. **صلاحية:** التوكن المتاح للدفع **ماعندهوش صلاحية `workflow`**، وجيتهاب بيرفض أي تعديل على `.github/workflows/`.

**لما يتضاف تاني، يتضاف في فرع لوحده، ومحتاج واحد من الاتنين:** توكن بصلاحية `workflow`، أو إضافته من واجهة جيتهاب.

**والفحص نفسه لسه محتاج خطوة تثبيت قبل `deno check`:** الدالة `supabase/functions/mcp/index.ts` بتستورد `npm:@lovable.dev/mcp-js@0.20.1`، وDeno بيدوّر في `node_modules` لما يلاقي `package.json`. من غير تثبيت بيفشل بـ:

```
Could not find "@lovable.dev/mcp-js" in a node_modules folder.
Deno expects the node_modules/ directory to be up to date. Did you forget to run deno install?
```

**الإصلاح المقترح في الفرع المنفصل:** `actions/setup-node@v4` بـ`node-version: 26` و`cache: npm`، وبعدها `npm ci`، قبل `deno check`. (الريبو فيه `package-lock.json` ومفيهوش `deno.json`، فـ`npm ci` هو المسار المتسق مع باقي الوظايف.)
