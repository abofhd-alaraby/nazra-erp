# حالة الـCI — الفرع `fix/illness4-install-gaps`

آخر تحديث: 2026-12-29 · الرأس: `e6f890c4b17dec367f68294d2d895205ab16ed9c`
آخر تشغيل: run `52534763879` على نفس الـSHA.

## ١) نتيجة التشغيل الأخير

| الجوب | النتيجة | المخرج |
|---|---|---|
| Type check | **✓ نجح** | — |
| Tests | ✗ فشل | `Failed to resolve import "../../../scripts/audits/output/tenant-isolation-report.json"` — الملف مش متتبّع (اتشال في `c536debc`)، والاختبار لسه بيستورده. `Test Files 1 failed \| 219 passed` · `Tests 1944 passed \| 5 skipped` |
| Lint | ✗ فشل | 51855 مشكلة قبل دمج main. **بعد الدمج لسه أحمر — الرقم الجديد لسه ما اتقاسش** |
| Design tokens | ✗ فشل | `findings=867 budget=867 target=700 by 2027-01-31 → ok` (المخزون عدّى بعد دمج main) · `[check-no-raw-colors] allowlist=0 current=21 unlisted=21` · `[check-design-tokens] 11 file(s) over budget` |
| Deploy runner | ✗ فشل | `APPLIED=285 · FILES=286 · ROWS=286 · EXTRA=0 · PHASE_ROWS=571 (before=286 after=285) · FAILED=20261216151000_invoice_money_rpc_gate.sql` — `ERROR: BASELINE_MISSING: مفيش صف role_section_baseline لـ(accountant, invoices, view)` |
| Tenant write guard | شغال وقت الكتابة | — |
| Fitness (design-guards ضمن Design tokens) | ✗ | 1/4 عدّى |

## ٢) البنود المفتوحة، بالترتيب

1. **`APPLIED=` كامل من الـdeploy runner.** آخر رقم ٢٨٥ من ٢٨٦، والوقف عند `20261216151000_invoice_money_rpc_gate.sql` بسبب `BASELINE_MISSING` — **بيان أساس (`role_section_baseline`) مش في الملفات.** **الصف بيتزرع من جوه الملفات:** `20261204074000_role_section_baseline.sql` بيعمل `insert into public.role_section_baseline ... select distinct ... from pg_policies` — يعني بيستنتج الصفوف من سياسات RLS نفسها. **على بناء نظيف طلع صفر صفوف لـ`(accountant, invoices, view)`**، فالبوابة اللي بعده وقفت البناء. **البناء من الملفات لوحده ما بيقدرش يخلص** — البند تثبيت مش عيب رانر، ولازم يتحل: إما الصفوف تتزرع صريحة، أو البوابة تتعامل مع بناء نظيف.
2. ~~فرق في العدّ لم يتفسّر~~ **اتفسّر، والغلط كان في السكربت مش في الرانر.** `total=${#files[@]}` كان بيعدّ الملفات اللي اللوب وصلها قبل ما يقف، مش اللي على القرص. الملف اللي وقف عنده (`20261216151000_invoice_money_rpc_gate.sql`) هو **رقم ٢٨٦ في الترتيب** من **٣٤٢** — فالرقم كان مطابق للّي حصل ومش قياس للملفات. اتصلح: `total=$(ls "$DIR"/*.sql | wc -l)`. **و`git ls-tree` على نفس الـSHA: ٣٤٢ تحت `supabase/migrations`، و٤٤٧ في الريبو كله (١٠٥ برّه، منها `drizzle/migrations` و`docs/measurement`).**
3. **خطوة توليد المخرجات قبل البوابات + اختبار الضاد.** الأوامر موجودة في `package.json` (`ux1e:build-evidence` = `audit:snapshot-contracts` + `audit:adapter-coverage` + `audit:ux2-readiness` + `audit:evidence-index`). **مش متأكد إنها بتولّد `tenant-isolation-report.json` و`raw-colors-allowlist.json`** — يتأكد بأمر واحد، وبعدها تتضاف الخطوة، وتتختبر بمنع الملف والتأكد إن البوابة بتفشل بصوت عالي.
4. **الـ١١ ملف بتوع `check-design-tokens`** — أسماء وحدود وفرق، مش رقم.

## ٣) اللي اتصلح في مسار الدفع النهاردة

| الملف | اللي اتغيّر |
|---|---|
| `scripts/deploy/apply_files.sh` | اتصال القاعدة من البيئة بس (`PGHOST`/`PGPORT`/`PGUSER`/`PGDATABASE`) ويرفض بـ4 لو واحد ناقص · `--help` · سطر «مش idempotent» · `EXTRA` بيطبع الأسماء (كان شرطه دايمًا false، والاستعلام بقى `not in (...)` لأن `psql` مش بيعوّض `:'var'` جوه `-c`) · صلاحية `755` |
| `scripts/deploy/bootstrap_log.sql` | بينشئ `migration_log` و`migration_apply_phase` قبل أول ملف، وبيسحب منح `env` الافتراضي |
| `supabase/migrations/20261229160000_migration_apply_phase.sql` | جدول الأطوار، append-only بتريجر على update/delete/truncate، `service_role` عليه `SELECT` بس |
| `supabase/migrations/20261229161000_money_impl_from_live.sql` · `20261229162000_activity_audit_family_from_live.sql` · `20261229163000_activity_audit_triggers_from_live.sql` · `20261229164000_activity_retention_trio_from_live.sql` | منقولة من الكتالوج الحيّ |
| `scripts/deploy/local_supabase_env.sql` | الـ`revoke` على `pgcrypto` بقى محروس بـ`to_regprocedure`: على صورة سوبابيز `pgcrypto` في `extensions` مش في `public`، والسطر كان بيوقف البناء |
| `package.json` | `"packageManager": "npm@10.9.9"` · سكربت `deploy` = `apply_files.sh` |
| `.github/workflows/ci.yml` | جوب `deploy-runner`: `services: postgres` بصورة `supabase/postgres:17.12.0.013` · تفريغ `public` → `local_supabase_env.sql` → `apply_files.sh` → تأكيد `FAILED=none` و`before=after` وعدد الأطوار = عدد الملفات · وفحص إن السكربت بيرفض من غير اتصال |

## ٤) حاجات اتكتشفت بالطريق، ومكتوبة عشان محدش يعيد اكتشافها

- **`supabase start` في الـCI مش مضمون:** `public.ecr.aws` بيرجّع `Data limit exceeded`، والجوب بيموت قبل ما يشغّل حاجة. الحل: صورة من Docker Hub.
- **صورة سوبابيز بتتعامل مع `supabase_admin` كسوبر يوزر، مش `postgres`:** `FATAL: role "supabase_admin" does not exist` لو السيرفس اتعمل بـ`postgres`.
- **الصورة بتدّي الأدوار والامتدادات و`auth.uid()`، مش `storage.buckets` ولا جداول `auth`:** دول من `local_supabase_env.sql`.
- **الـCI بيثبت بناء الملفات، مش تنفيذ الوظائف المجدولة.** `pg_cron` موجود في الصورة، بس محدش بيشغّل ساعة الجدولة. إثبات التنفيذ محتاج مرة واحدة على قاعدة حقيقية بدورة كاملة.
- **`bun.lock` اتشال:** القفل الوحيد `package-lock.json`، والـCI بيثبت بـ`npm ci` في ٤ مواضع، وصفر `bun install --frozen-lockfile`.

## ٥) هشاشة تصميم البذرة

**`role_section_baseline` بتتستنتج من نص السياسات، مش من بيانات.** الشرط: سياسة في `public` نصّها فيه `check_section_permission` و`has_role`، وبصيغة `has_role(auth.uid(), '<role>'` و`'<section>'::text, '<action>'` بالحرف.

**يعني أي تغيير في صياغة سياسة بيسقّط صفوف البذرة بهدوء** — من غير خطأ، ومن غير تنبيه، ولحد ما بوابة لاحقة توقف. **«الحالة المعروفة الصح» بتتغيّر لما حد يعدّل نص سياسة، وده عكس اللي البوابة موجودة عشانه.**

## ٦) فرق البيئة: مقاس، ومؤكد

**نفس الملفات، ونفس `local_supabase_env.sql`، ونتيجتين مختلفتين. الفرق إصدار القاعدة.**

| | PostgreSQL 16.2 (بيئة وكيل التثبيت) | PostgreSQL 17.12 (بيئة الـCI) |
|---|---|---|
| `role_section_baseline` صفوف | **٤٦** (accountant=6 · admin=22 · hr=2 · sales=9 · warehouse=7) | **٠** |
| `APPLIED` | **342/342 · FAILED=none** | **285/342** — وقف عند `20261216151000_invoice_money_rpc_gate.sql` |

مخرج تشخيص الـCI (run `52535610033`، خطوة `if: always()`):
```
server: PostgreSQL 17.12 on x86_64-pc-linux-gnu
role_section_baseline rows: 0
distinct roles: (فاضي)
policies in public: 838
section policies: approval_records_section_delete on approval_records … (موجودة)
ledger rows: 286 · phase rows: 571 (before=286 after=285)
```
**السياسات موجودة (٨٣٨ سياسة، وفيها سياسات `*_section_*`)، والبذرة طلعت صفر صفوف.** يعني السياسات مش ناقصة — **نص `qual`/`with_check` اللي الـregexp بيدوّر فيه هو اللي اتغيّر مع الإصدار.**

**الخلاصة: البناء بيتغيّر مع إصدار القاعدة. مش عيب في الرانر، ومش فرق بيئة شريمي — الاتنين بيستخدموا `local_supabase_env.sql` نفسه.** والقرار (القايمة تتكتب صريحة) مسجّل في `docs/install-completion.md`، مش منفّذ.

**وأول رقم في التشغيل ده كان `FILES=342` بدل `286`** بعد إصلاح العدّ — فالرقم بقى بيقيس الملفات على القرص.

## ٧) مسار الدفع أخضر على 17.12 (2026-12-29)

run `52536911540` · الرأس `e41bffff` · جوب **Deploy runner: ✓ نجح**.

```
APPLIED=343 · FILES=343 · ROWS=347 · EXTRA=4 (20261228180000_h08_doc_guard, 20261228181000_33_stock_guard, 20261228183000_h15_quote_single_path, 20261228205000_hdate_b_fix_journal_dates) · PHASE_ROWS=686 (before=343 after=343) · FAILED=none
role_section_baseline rows: 46
distinct roles: accountant,admin,hr,sales,warehouse
policies in public: 845
ledger rows: 347 · phase rows: 686
```

**`EXTRA=4` بأسماء الملفات، مش برقم:** أربع صفوف في الليدجر مالهاش ملف في `supabase/migrations` — دول مدخلين من مسار تاني (حزمة `20261228180000` وما بعدها) ومش موجودين في الشجرة.

**تصحيح لسطر سابق في الملف:** قلنا «الـCI بيثبت بناء الملفات، مش تنفيذ الوظائف المجدولة». **اللوج بيقول أكتر من كده:** `cron job 1 starting: SELECT public.refresh_mv_dashboard_counts();` ثم `cron job 1 completed: 1 row` — الجدولة اشتغلت مرة واحدة أثناء التشغيل. **يعني الـCI بيثبت جدولة واحدة اشتغلت، مش إن كل وظيفة هتشتغل في وقتها.** الحد الأدق: دورة واحدة اتشغلت، والباقي لأ.

## ٨) الـ`EXTRA=4` — مفسّر، وفيه تلات مشاكل

الأربع صفوف مش ملفات ضايعة. **كل واحد منهم بيكتبه ملف `*_meta_command_removed.sql` شقيق** (لأن الملف الأصلي كان فيه `\set ON_ERROR_STOP on`، وهو أمر عميل psql مش SQL، فـ`supabase db reset` سقط عليه بـ42601).

**الملفوف: `20261228260000` · `20261228261000` · `20261228262000` · `20261228265000`.** والأربع صفوف:

| المشكلة | التفصيل |
|---|---|
| **١. اسم الملف بنسختين** | الصفوف دي بتكتب `filename` **من غير `.sql`** (`'20261228180000_h08_doc_guard'`)، والرانر بيكتب بالامتداد (`'20261228180000_h08_doc_guard.sql'`). فالليدجر فيه نفس الملف باسمين — وأي مقارنة بين الليدجر والشجرة بالاسم هتغلط. |
| **٢. البيئة غلط** | الصفوف دي بتتكتب بـ`environment='published'` **جوّه بناء `copy`**. يعني الليدجر بيدّعي إن ملف اتطبّق على المنشورة، وهو اتطبّق على نسخة. |
| **٣. الـsha مطابق للملف الحالي** | الأربعة اتأكدت: الـsha في الصف = `sha256` الملف الموجود في الشجرة دلوقتي (MATCH للأربعة). فالصف مش «نسخة قديمة» — هو نفس الملف باسم مختلف. |

**النتيجة: `ROWS=347` لـ٣٤٣ ملف — مش ٤ ملفات زيادة، ده ٤ ملفات مسجّلة مرتين بصيغتين مختلفتين.**

**والتطبيع اتعمل في الرانر:** المقارنة بقت على `regexp_replace(filename, '\.sql$', '')`، فالاسم بالامتداد ومن غير الامتداد بيتقارنوا كحاجة واحدة. الفروق الوهمية بتتاكل وقت، والمقارنة النصية الخام بتطلّعها.

**وسؤال «فيه ملفين بيعملوا نفس الحاجة؟» — لأ:** كل حارس موجود **مرة واحدة** في `supabase/migrations` (`20261228180000_h08_doc_guard.sql` مثلًا)، والشقيق `*_meta_command_removed.sql` ملف تاني شغله الوحيد إنه يكتب صف في الليدجر. **مش تكرار للحارس، ده تكرار للسجل.**

## ٩) تصحيح الليدجر: بيتضاف، مش بيتكتب فوقه

`migration_log` append-only بتريجر (`migration_log_no_update` بيرمي استثناء)، فالـ`update` مرفوض بالتصميم. التصحيح بقى **صف جديد** في `migration_log_corrections` (`20261229170000`)، بنفس منطق القيد العكسي: الصف الأصلي بيفضل، والتصحيح بيتضاف جنبه بالقيمتين والسبب.

- الرانر بيكتب صف تصحيح لكل صف بيئته غلط، وبيطبع `ENV_CORRECTIONS=<عدد>`.
- البوابة: صف بيئته غلط ومالوش صف تصحيح → `ENV_UNCORRECTED` وفشل بالاسم.
- و`ENV_UNEXPECTED` بيفضل: أي ميجريشن جديد بيكتب عمود البيئة بنفسه يوقف البناء بالاسم.

### نتيجة التشغيل بعد التصحيح

run `52538063132` · الرأس `2710d833` · **Deploy runner: ✓ نجح**

```
APPLIED=344 · FILES=344 · ROWS=348 · EXTRA=0 · PHASE_ROWS=688 (before=344 after=344) · ENV_WRONG=4 (20261228180000_h08_doc_guard, 20261228181000_33_stock_guard, 20261228183000_h15_quote_single_path, 20261228205000_hdate_b_fix_journal_dates) · ENV_CORRECTIONS=4 · FAILED=none
role_section_baseline rows: 46
distinct roles: accountant,admin,hr,sales,warehouse
```

**`EXTRA=0` بعد التطبيع** — الأربعة مبقوش يتعدّوا كملفات ناقصة. **`ENV_WRONG=4` و`ENV_CORRECTIONS=4`:** أربع صفوف بيئتها غلط، وأربع صفوف تصحيح مسجّلة بأسمائها. **الغلط مكشوف ومصحّح، ومفيش صف اتشال.**

**وعيب ظهر وأنا بضيف الجدول:** `migration_log_corrections_id_seq` أخد منح `anon` الافتراضي، فبوابة `20261210400000` وقفت البناء بـ`EXTRA_SEQ_WITH_ANON`. **البوابة شغالة** — السطر الناقص كان في الـbootstrap (الجدول اتسحب منه، التسلسل لأ). اتصلح.

## ١٠) حاجتان تعرفان قبل أي شغل على الفرع

**١. `apply_files.sh` بيرفض المجلد الفاضي (`exit 5`).** قبل كده `apply_files.sh ci1 supabase/migrations copy` — ترتيب الوسائط القديم — طلع `APPLIED=0 · FILES=0 · FAILED=none`: «نجح» وهو ما عملش حاجة. دلوقتي:
```
REFUSED: no .sql files found in ci1 — nothing to apply. Check the argument order: apply_files.sh <migrations_dir> [env]
exit=5
```
والترتيب الصحيح: `apply_files.sh <migrations_dir> [published|copy]`، والاتصال من `PGHOST`/`PGPORT`/`PGUSER`/`PGDATABASE` (ناقص واحد = `exit 4`).

**٢. refspec عند النسخ:** بعض النسخ بتجيب `+refs/heads/main:refs/remotes/origin/main` بس، فـ`git branch -r` بيوريك `origin/main` وبس و`git fetch --all --prune` مبيجيبش الفروع التانية. الحل:
```
git fetch origin '+refs/heads/*:refs/remotes/origin/*'
```
أو bundle كامل (`git bundle create x.bundle <branch>` من غير `--not`) — بيتطبق على أي شجرة من غير prerequisites.

## ١١) البوابات الحمرا: أربعة، مش تلاتة

| الجوب | الحالة | المخرج |
|---|---|---|
| Tests | ✗ | `tenant-isolation-negative.test.ts` بيستورد `scripts/audits/output/tenant-isolation-report.json` المش متتبّع (اتشال في `c536debc`) |
| Lint | ✗ | ٥١٨٥٥ مشكلة قبل دمج main؛ بعد الدمج لسه أحمر |
| Design tokens | ✗ | `[check-design-tokens] 11 file(s) over budget` · `[check-no-raw-colors] allowlist=0 current=21` |
| **Edge functions check** | **جديد** | `deno check` + `deno lint` على `supabase/functions`. **`supabase/functions` مش في أي `tsconfig`، فالـtypecheck والاختبارات مش شايفينه.** |

**الدليل إن الجوب الجديد بيمسك حاجة:** على `082b7450` (main) `denialContext` مستخدم في السطر ٨٧ ومعرّف في السطر ٢٠٧ — `ReferenceError` على كل طلب بتوكن صحيح. على الرأس الحالي التعريف في ٩٠ والاستخدام في ٩٣. **`tsc` بيمسك النمط ده (TS2448)، فالـ`deno check` لازم يبقى أحمر على `082b7450` وأخضر بعده.**

**وقاعدة:** البوابة اللي ما اتجرّبتش على حالة مخالفة مش بوابة.
