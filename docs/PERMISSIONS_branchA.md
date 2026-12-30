# الصلاحيات الفعلية — مُولَّد

**مُولَّد بـ`scripts/parity/effective_permissions.py`** من لقطة الشغّالة الملتزمة (مأخوذة 2026-12-30T10:00:10.420382Z) + كتالوج بناء محلي.

**النطاق المعلن: المخططين `public` و`private` فقط.** المخططات `storage` · `graphql` · `graphql_public` · `auth` · `cron` · `realtime` **مش مقيسة هنا**، ومنحها مش داخلة في أي رقم تحت.

## ١) المنح الصريحة على `public` و`private` (من اللقطة)

| الامتياز | `authenticated` | `anon` |
|---|---|---|
| SELECT | 132 | 0 |
| INSERT | 109 | 0 |
| UPDATE | 108 | 0 |
| DELETE | 108 | 0 |
| MAINTAIN | 119 | 9 |
| REFERENCES | 118 | 9 |
| TRIGGER | 118 | 9 |
| TRUNCATE | 0 | 0 |
| USAGE | 9 | 0 |

**`anon` عنده صفر DML** (SELECT/INSERT/UPDATE/DELETE كلهم صفر). اللي عنده: MAINTAIN 9 · REFERENCES 9 · TRIGGER 9.

**`TRUNCATE` لـ`authenticated` = صفر.**

## ٢) الملكية (من البناء)

| المالك | جداول/ڤيوهات/sequences | دوال |
|---|---|---|
| `postgres` | 165 | 300 |

| المخطط | جداول/أقسام | بدون RLS | force RLS |
|---|---|---|---|
| `private` | 14 | 14 | 0 |
| `public` | 125 | 0 | 0 |

**الأسماء اللي بدون RLS:** `private.doc_guard_config` · `private.doc_transition_rules` · `private.fiscal_period_guard` · `private.fiscal_period_run` · `private.fiscal_period_run_tenant` · `private.fiscal_period_seed_log` · `private.fiscal_rollback_target` · `private.migration_log` · `private.security_events` · `private.state_log` · `private.tenant_guard_exempt` · `private.truncate_default_before` · `private.truncate_revoke_before` · `private.writer_allowlist`.

**`public` كله عليه RLS.** اللي بدون RLS كله في `private`، وهو مش مكشوف للـAPI.

## ٣) الوراثة

**`authenticated` عضو في الأدوار دي:** (صفر).

## ٤) الافتراضيات — `pg_default_acl`

| الدور | المخطط | النوع | ACL |
|---|---|---|---|
| `postgres` | `-` | `f` | `postgres=X/postgres` |
| `postgres` | `public` | `S` | `authenticated=rwU/postgres | service_role=rwU/postgres` |
| `postgres` | `public` | `f` | `authenticated=X/postgres | service_role=X/postgres` |
| `postgres` | `public` | `r` | `authenticated=arwdxtm/postgres | service_role=arwdDxtm/postgres` |

**الحد:** `pg_default_acl` بيحكم الجداول اللي بتتعمل بعد كده. صف `supabase_admin` فيه `TRUNCATE` — وصفر جداول عندنا ملكه، لكنه عنده `CREATE` على `public`، فالباب مفتوح على مستوى الصلاحية وإن مفيش جدول كده دلوقتي.

## ٦ب) حدود القياس — جدول المنح مش بيقول مين يقدر يوصل

**المخرج الكامل بالأرقام واستعلاماتها:** `docs/measurements/PERMISSIONS_LIMITS_MEASURED.md` (sha256 `cd0e7adb0973bbcd96d18d310c62a8e4270f7a15f32184df420f1647cd032e3f`) — **قياس خارجي على القاعدة المنشورة، مش من المولّد.**

| الحاجة | الرقم | الأثر |
|---|---|---|
| دوال في `public` | 310 | منها **264 `SECURITY DEFINER`** |
| `authenticated` عنده `EXECUTE` صراحة على دوال definer | **123** (121 في `public` + 2 في `private`) | دي مسارات وصول مش موصوفة بمنح الجداول |
| منها دوال بتقرا جداول `authenticated` **مش عنده `SELECT`** عليها | **8 على الأقل** | **حد أدنى** — العدّ على `prosrc` ومش شايف الـSQL الديناميكي |
| منح أعمدة | 6 أعمدة، كلها على `user_2fa_settings` | الجدول نفسه عليه grant جدولي، فمش قيد فعلي |
| `service_role` و`postgres` | `rolbypassrls = t` | الـ831 سياسة مش بتقيّدهم |

**الخلاصة اللي مينفعش تتعدى:** `SECURITY DEFINER` بيتجاوز المنح والـRLS مع بعض. **الحماية الحقيقية = جسم الدالة نفسها، مش المنحة.**

## ٥) الحد اللي لازم يتقال

## ٦) قاعدة فيها بيانات — البند ٦

**المخرج الكامل بالحرف:** `docs/measurements/ITEM6_DATA_DB_EVIDENCE.md` (sha256 `8647cb27d4b808af066d0cc6eb973d8adc5b09268216932d23944290868926f4`).

**القاعدة:** `nazra_measure` = **نسخة من الشغّالة ٢٨ ديسمبر ٠٧:٥٨** + dry runs — **مش بناء من شجرة الفرع.** عشان كده مفيش ادعاء شكلي منها؛ الشكل المقيس في المستند ده من بناء الشجرة (`nazra_repro`).

**النتائج (سلوك، مش شكل):** صفر تكرار في `(obj_oid, role_name)` · صفر NULL بعد الـbackfill · صفر صفوف بلا جدول مطابق · صفر صفوف `backup_runs.status` خارج القايمة · `set not null` نجح · القفل الحصري مثبت بتعارض فعلي (`lock timeout`) · التوقف الآمن مثبت بفشل مزروع رجع القاعدة كاملة.

**الحد على الأقفال:** المدد المقيسة أقل من ثانية (`102000`: 90.6/93.8/89.3/92.0ms · `104000`: 90.3/88.8ms) على `truncate_revoke_before` 80kB/126 صف و`backup_runs` 64kB/11 صف. **ده مش دليل على جدول كبير:** نافذة `ACCESS EXCLUSIVE` بتكبر مع بناء الفهرس ومسح التحقق، والقفل بيمنع الكتابة طول المدة.

**التوقف الآمن مصدره الرانر مش الملف:** `scripts/run_package.sh` سطر ١٠٦ (`psql --single-transaction -v ON_ERROR_STOP=1`)، وسطور ٣٦–٣٨ بترفض أي ملف فيه `begin/commit/rollback`.

**فرق بين قياسين لازم يتقال:** تقرير الأمن والتشغيل على `nazra_measure` قال «٣٤٠ دالة ملك postgres» و«صفر جدول بدون RLS». على بناء الشجرة: **٣٠٠ دالة** ملك postgres، و**`public` ١٢٥ جدول كلهم بـRLS، و`private` ١٤ جدول كلهم بدون RLS**. الرقمان مش متعارضين — قاعدتين مختلفتين — **والصح إن «صفر بدون RLS» تتقال على `public` بس.**

**ممنوع تتكتب جملة «كل جداولنا آمنة».** الصح: **الجداول الجديدة بتاخد كتابة لـ`authenticated` افتراضيًا؛ الحماية الفعلية هي RLS + سياسة، مش المنحة.**
