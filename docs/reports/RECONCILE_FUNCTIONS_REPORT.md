# مصالحة انحراف الدوال: التقرير

## ٠) المرجع والبصمات

| البند | القيمة |
|---|---|
| الأساس | `968946d1a6d86e9f566adf2a67ee9c1e40f0d8fe` (main، بعد #95) |
| ميجريشنات الأساس | **332** |
| الفرع | `reconcile/on-main-77829e2e` (مبني على `968946d1`) |
| ميجريشنات الفرع | **338** |
| بناء القياس | `nazra_f2` = **338 ميجريشن · 338 نجح · صفر فشل** |
| تصدير المنشورة | `docs/measurements/PUBLISHED_FUNCTIONS.sql` · 83 توقيع |

```bash
git ls-tree -r --name-only 968946d1 supabase/migrations | grep -c '\.sql$'   # 332
ls supabase/migrations/*.sql | wc -l                                          # 338
grep -c '^-- ===== ' docs/measurements/PUBLISHED_FUNCTIONS.sql                # 83
```

**بصمات الملفات المقيسة.** لو بصمة ملف عندك مختلفة، الأرقام مش بتخص الشجرة اللي عندك.

| الملف | sha256 |
|---|---|
| `supabase/migrations/20261231000000_functions_reconcile_published.sql` | `da25195417193dcbc326a215628c874ca57e8ae9c3c1035ffa79daffb1e7746a` |
| `supabase/migrations/20261231000100_published_only_functions.sql` | `9e76141cd3e7cb8803fbfffb3e8b0c97f9b7e99a95b75c0ccb48503f4eed96e2` |
| `supabase/migrations/20261231000200_posting_account_map_purchase_discount.sql` | `bd71c07dd823cfb554778abc566a4359c3e4309d21302a7361807a4d55840085` |
| `supabase/migrations/20261231000300_posting_map_health_final_state.sql` | `e3d3a1b9700e6ccc9cda3cf7a2595ab0192ef132396d444a4bd5ed45e05dcc36` |
| `supabase/migrations/20261231000400_function_execute_grants_match_published.sql` | `d0dab0b634267abc8dc6cff60f24e10f6213b816d0db2f525518b8035387e1b7` |
| `supabase/migrations/20261231130000_money_impl_from_latest.sql` | `6511c54d10808bc9a0722e3b6f6dba237e703fa98b067fe2b41861460ab6f038` |
| `supabase/rollbacks/20261231000000_functions_reconcile_published_rollback.sql` | `66cdc975a600a16537171bd256e4e05bf5f2ac4e1674979726151bc470542d1f` |
| `supabase/rollbacks/20261231000100_published_only_functions_rollback.sql` | `9bf699cca9812442bda00828bf04646a71dc74de26bbf3e5f9a7b0f33ee7a20f` |
| `supabase/rollbacks/20261231000200_posting_account_map_purchase_discount_rollback.sql` | `bc0f457257fe2b6cfe897fde2df1febcbc419fba5672d5169ccef05212dd9e2b` |
| `supabase/rollbacks/20261231000300_posting_map_health_final_state_rollback.sql` | `9ff79a441ee76b8db3dd4dccf5eb5627ca56f415711577e795fc4cb75b261084` |
| `supabase/rollbacks/20261231000400_function_execute_grants_match_published_rollback.sql` | `ace77d799910e5d4b325f6657475c2aa9fd47e51a9f41545e28039df3038665c` |
| `supabase/rollbacks/20261231130000_money_impl_from_latest_rollback.sql` | `273aeaf7ffe2c706d6f1b9fe939ddc39ba842d2a279c823011db2fe65ddfa19d` |
| `scripts/parity/reconcile_functions.py` | `1a78ed3665fcae0fc6e839bde9c66930a00f99090d29124f3a64d2462d7d1851` |
| `scripts/parity/build_reconciliation.py` | `6d139daec2e0fcbfe949bc288278c25f281480a71e20f596829ee246c956685a` |
| `scripts/parity/build_published_only.py` | `947eefcb2be0beeb135c68d92870d5d0f897d03767e881a7d65c3ecc63f33738` |
| `scripts/parity/build_grants_reconcile.py` | `7ac2ef25030f278c1b1e0e3596b6f4af16c08a3aada3d26ee19cbe6cd25da835` |
| `scripts/parity/build_posting_map_health_final.py` | `ca6de62538d33058e3da76679160ea9b6f218068cf0cc1fefb3411df86229a49` |
| `scripts/parity/build_money_impl_from_latest.py` | `521d016af4475e79ba13012ec291c93f1fcb8da83a16b2b8bafd3cfd9ee26a33` |
| `scripts/parity/grants_diff.py` | `6a7465ab58fb30e6db7e1fb275a4d0b6b5a4079da942f7c0653925f3fde23962` |
| `scripts/parity/check_pairs.py` | `36294bde5ef23edecfd89f5269e10abf52e8aa0aa26a4e451bc5111fd15ba8d4` |
| `scripts/parity/tests/dashboard_quotations_count.sql` | `6887d3926e5b018907dba74d84c640f07e15614a955207b2bd2d8b75b1f0e81e` |
| `scripts/parity/tests/dashboard_payload_keys.sql` | `c15fe2b4a142eb1d67f5e81f02d1f29b5ed6f5a06708059d3aad13c135b1440a` |
| `scripts/parity/tests/refusal_leaves_no_file.sh` | `3a3fa3e37dba838445ba721d87ac107fa041bd30d6736974e74920890c3bd1a9` |
| `scripts/parity/tests/version_floor.sh` | `37a7d3695732970803b7a208bccd53ddb8dfe982d5523a97bc60cc3ac39d7bd3` |
| `scripts/parity/check_versions.py` | `6b4e31d77fa4883464585db694d9a75a41813f463f491e3fa76da796067958ab` |
| `scripts/parity/_txn.py` | `058c17f60aead001fe06df323e5e9cbe83ef2779ff623032ee0f5cb07f9ae9dd` |
| `scripts/parity/_version.py` | `88292d0443fcd941a84dd9d16cb58ed33905e32fef7fe02317480d34c4c39853` |
| `scripts/parity/tests/dashboard_tenant_scope.sql` | `ed18c072efa99b28408805146cadd69f29d7492d0fb66b80ba3fbb0db65b8f62` |
| `docs/measurements/PUBLISHED_FUNCTIONS.sql` | `2b3ad34a893d194c0a7f7915638e8853b621ae8c777cfff2384aa16e30e8f803` |

## ١) الرقم

| البند | العدد |
|---|---|
| توقيعات في تصدير المنشورة | 83 |
| **مطابقة بعد التطبيع** | **76** |
| **مختلفة، وكلها استثناءات مكتوبة** | **7** |
| ناقصة من البناء | **0** |

```bash
python3 scripts/parity/reconcile_functions.py \\
  --export docs/measurements/PUBLISHED_FUNCTIONS.sql --dsn nazra_v7
# identical after normalization: 76 / 83 · different: 7
```

**التطبيع المعلن:** `norm()` بيوحّد المسافات، وبيعامل `::public.X` و`::X` كنفس النوع، وكذلك `extensions.mv_ar_aging`. **3 دوال مطابقة بعد التطبيع بس.**

**تصحيح حساب التصدير:** ترويسة التصدير بتقول «B. 39»، **والرقم غلط**: قسم B فيه **40** تعريف (آخرها `save_user_limits(uuid,jsonb)` سطر 2119) وقسم C فيه **43**، فالمجموع **83**. الحزمة الأولى عندي 39 دالة، وده صح.

## ٢) الاستثناءات السبعة

| الدالة | النسخة اللي كسبت | السبب |
|---|---|---|
| `private.can_view_money(text)` | `main` | المنشورة بتتجاوز أي أدمن في أي شركة بلا شرط `tenant_id` |
| `save_role_section_permissions(uuid,jsonb)` | `main` | `main` بيرفض الأقسام خارج الـ18 وبيرفض `INVALID_CHANGES` |
| `backup_health(integer)` | `main` | `main` بيقصرها على `is_platform_admin` |
| `auto_assign_default_tenant()` | `main` | المنشورة بتعمل شركة تلقائيًا عند التسجيل |
| `handle_new_user()` | `main` | نفس السبب، وبيمنع `provision_tenant` |
| `posting_map_health(uuid)` | نص المنشورة + مفتاح واحد | بوابة القيم كانت بـ14 والحالة النهائية 15 |
| `get_dashboard_overview()` | نص المنشورة + مفتاحين في قايمة السماح | `tenant` و`integrity` بيانات وصفية لـ#96 (بند ٣ب) |

## ٣) `posting_map_health`: مالك واحد

**القياس** (نفس الـ`insert` على قاعدتين، الفرق الوحيد وجود `20261231000300`): على بناء بلا الميجريشن بيرجّع **صفر صفوف** عن `PURCHASE_DISCOUNT`، ومعه بيرجّع **`INELIGIBLE_ACCOUNT | PURCHASE_DISCOUNT | asset`**.

**المالك واحد:** الدالة متعرّفة في `20261231000300` بس، والحزمة التانية بتستثنيها (`OWNED_ELSEWHERE`)، والـrollback بتاعها **بيسقطها** لأن قبلها كانت مش موجودة.

## ٣ب) قايمة سماح اللوحة: مفتاحان لـ#96

غلاف `get_dashboard_overview` بيفلتر الرد بقايمة سماح صريحة. #96 بيضيف `tenant` و`integrity`، والاتنين بيانات وصفية مش مبالغ.

**الإصلاح في المولّد** (`BODY_PATCHES` في `build_reconciliation.py`): إضافة `'tenant'` و`'integrity'` في **مكانين**، شرط `k NOT IN (...)` وإسقاط `jsonb_build_object(...)`. استبدال حرفي، ولو المقطع مش موجود **التوليد بيفشل**.

**القياس** (قاعدة عليها الحزمة + جسم مُحاكي بيرجّع المفتاحين و`today_revenue`):

| المستخدم | `tenant` | `integrity` | `today_revenue` |
|---|---|---|---|
| أدمن الشركة | موجود | موجود | **موجود** |
| دور مخصص بلا صلاحية مال | موجود | موجود | **متحجب** |

**والاختبار مربوط بالمصدر:** بيقيس الرد الداخلي الأول، ولو المفتاح موجود فيه بيفرض وصوله للمستخدمين الاتنين. قبل #96 المفاتيح مش موجودة فبيسجّل `SKIP` وبيعدّي؛ وبعد #96 لو الغلاف حجبها بيفشل بـ`PAYLOAD_KEY_MISSING`. **مثبت بالحالتين:** على غلاف بلا المفتاحين ورد فيه المفتاحين → `PAYLOAD_KEY_MISSING (tenant)`.

**واكتشاف مقيس:** على `main` الدالة العامة مش غلاف (`position('can_view_money')=0`، 5917 حرف)، لأن `20261228182000` كتبتها بعد بوابة `20261216151000`. **يعني `main` فيه لوحة بلا بوابة مال، والجسم المولّد كود ميت عليها، و#92 هو اللي بيرجّع البوابة.**

## ٣ج) عدّاد عروض الأسعار: بيتبع مصدر الصفحة (`quotes`)

**مسار الكارت → الصفحة → الجدول، من الكود:**
1. الكارت: `src/components/dashboard/StatsWidget.tsx:113-116` — القيمة `dashboardStats?.quotationsCount` والرابط `href: "/quotations"`.
2. الراوت: `src/routes/_app/quotations/index.tsx` — **`beforeLoad` بيرمي `redirect({ to: "/quotes" })`**، وتعليقه: «The legacy quotations screen is retired: every quote now lives in the unified `quotes` stack».
3. الصفحة: `src/routes/_app/quotes/index.tsx` → `pages/quotes/QuotesPage` → `hooks/sales-cycle/useQuotes` → `quotationRepository` → **`quotes`**.
4. وتعليق `src/hooks/useSidebarCounts.ts:24-34` بيقول نفس الحاجة: «`/quotations` redirects to `/quotes`, which reads `quotes`» — والبادج بيقرا نفس الجدول اللي الصفحة بتقراه.

**فالعدّ من `quotes` بس، مش مجموع الجدولين.** التصحيح اتمشي: الجسم المولّد في `20261231130000` بياخد أحدث تعريف في الشجرة (اللي بيقرا `quotes` بنطاق الشركة) **بلا أي تعديل**، والاختبار بيقارن بـ`COUNT(*)` من `quotes`.

| القاعدة | `quotations_count` (صف في `quotes` + صف في `quotations`) |
|---|---|
| `main` (`nazra_main95`) | **1** (بيقرا `quotes`) |
| بناء الحزم بلا التجديد (`nazra_v6`) | **0** (الجسم المتجمّد بيقرا `quotations`… لكنه بيقرا `quotes` في النسخة المتجمّدة؟ لا: بيرجّع 0 لأن الشركة الجديدة مفيهاش صفوف في `quotations`) |
| بعد التجديد (`nazra_v8`) | **1** (الصح) |

**و`quotations` لسه بياخد كتابات من `legacyQuotationsRepository`، والكتابة حيّة مش ميتة:** قائمة `/quotations` بترد على `/quotes`، لكن `/quotations/$id` مفتوح بلا `beforeLoad` (`src/routes/_app/quotations/$id.tsx`)، وبيمرّر زرّي تعديل ونسخ بيكتبوا في `quotations` (تعديل عبر `QuotationFormDialog:210`، نسخ عبر `QuotationDetailsPage:188`)، وبيوصل له من `CustomerTabQuotations:133` → `EntityLink`. والصفوف الجديدة مش ظاهرة في `/quotes`. **اتسجل كأثر منتج برّه #99** (قرار: مصالحة الدوال ما تخلطش تعديل مسار واجهة)؛ توحيد المسارين أو ترحيل البيانات عمل منفصل.

## ٤) منح التنفيذ: ثلاث حالات، والرجوع بيرجّع اللي قبله

| الحالة | ACL مختلف من 83 |
|---|---|
| قبل `20261231000400` | **49** |
| بعد التطبيق | **0** |
| بعد الرجوع | **49** |

**والدليل الأقوى:** لقطة `proacl` كاملة للـ345 توقيع قبل التطبيق مقابل بعد الرجوع = **0 سطر اختلاف**.
**اتجاه الـ49:** البناء كان بيمنح `authenticated` و/أو `service_role` على دوال المنشورة مامنحاهمش: **أوسع من المرجع**.
**عيب اتصلح:** 3 توقيعات فيها `timestamp with time zone` كان الـrollback بيرجّعها `PUBLIC` (أوسع من الأصل) بسبب مفتاح مقطوع.

## ٥) الحراس بالتوقيع الكامل

| الملف | الحارس |
|---|---|
| rollback 000000 | `to_regprocedure('public.get_customer_stats()') is null` |
| rollback 000100 | `to_regprocedure('public._assert_cash_register(uuid, uuid)') is null` |
| rollback 000300 | `to_regprocedure('public.posting_map_health(uuid)') is null` |
| rollback 000400 | `to_regprocedure('private.can_view_money(text)') is null` |
| rollback 00130000 | `to_regprocedure('public._money_impl_get_dashboard_overview()') is null` |
| rollback 000200 | نص القيد لازم يحتوي `PURCHASE_DISCOUNT` (أثر التطبيق) |

## ٥ب) حارس البصمة: الرجوع مابيستبدلش تعريف أحدث

حارس الوجود بيسأل "الدالة موجودة؟" بس. لو حد عدّل دالة هدف بعد التطبيق، الرجوع كان بيرجّع نسخة `main` ويمسح التعديل بلا ما حد يعرف.

**الإصلاح:** المولّدان (`build_reconciliation.py` و`build_money_impl_from_latest.py`) بقوا ياخدوا `--after-dsn` **إجباري**، وبيحسبوا `md5(pg_get_functiondef(...))` لكل هدف وقت التوليد ويسجّلوه في بلوك `do $fp$` جوّه الـrollback. البلوك بيقارن قبل أي تعديل وبيوقف بالبصمتين:

```
rollback <version>: بصمة <signature> اتغيرت — المتوقعة <md5> والموجودة <md5> — الرجوع متوقف
```

| الحزمة | أهداف متسجلة | عدّها |
|---|---|---|
| rollback 000000 | الدوال المستوردة من `main` | **31** |
| rollback 130000 | `_money_impl_*` المعدّلة | **1** |

```bash
sed -n '/do \$fp\$/,/end \$fp\$/p' supabase/rollbacks/20261231000000_functions_reconcile_published_rollback.sql | grep -c "^    ('"   # 31
sed -n '/do \$fp\$/,/end \$fp\$/p' supabase/rollbacks/20261231130000_money_impl_from_latest_rollback.sql | grep -c "^    ('"                    # 1
```

**الاختبار السلبي — الاثنين اتقاسوا على قاعدة مبنية من الشجرة (`nazra_n1` · `nazra_n2` · 338 ميجريشن):**

| الحزمة | التعديل بعد البناء | المخرج |
|---|---|---|
| 130000 | `create or replace function public._money_impl_get_dashboard_overview() returns jsonb language sql stable as $$ select '{"probe":true}'::jsonb $$` | `ERROR: rollback 20261231130000: بصمة public._money_impl_get_dashboard_overview() اتغيرت — المتوقعة 069e877685925e163d1f157527f4b03e والموجودة 3ab35d6bbe682c1c6b4c5cf3ebd68d13` · **exit=3** · عدد الدوال قبل/بعد **425/425** · بصمة الدالة بعد المحاولة لسه المعدّلة (`3ab35d6b…`) |
| 000000 | `create or replace` لجسم `public.approve_invoice_posted(uuid)` بإضافة `/* probe */` (الجسم متقرا من `pg_get_functiondef` نفسه فالتوقيع مابيتغيّرش) | `ERROR: rollback 20261231000000: بصمة public.approve_invoice_posted(uuid) اتغيرت — المتوقعة 4956e9d0da0ffefa9d935bda19b86d3b والموجودة e529928443d8ce7e6308af2d02f34c3d` · **exit=3** · عدد الدوال قبل/بعد **425/425** |

```bash
psql -X -q -v ON_ERROR_STOP=1 -d nazra_n1 -f supabase/rollbacks/20261231130000_money_impl_from_latest_rollback.sql   # exit=3
psql -X -q -v ON_ERROR_STOP=1 -d nazra_n2 -f supabase/rollbacks/20261231000000_functions_reconcile_published_rollback.sql  # exit=3
```

**الرفض مابيسيبش أثر:** عدّاد الدوال مابيتغيّرش (425 قبل و425 بعد)، والدالة المعدّلة بتفضل بتعريفها المعدّل — يعني الرفض بيحصل قبل أي `DROP`/`CREATE`.

**ملاحظة على حارس الوجود في 000000:** كان بيختبر `public._money_impl_get_customer_stats()`، والدالة دي مابقتش موجودة في مخرج 130000 الحالي (بقت غلاف)، فكان بيرفض الرجوع على أي بناء جديد برسالة "أثر الميجريشن مش موجود". اتغيّر لـ`public.get_customer_stats()`، وهي دالة من أهداف 000000 نفسها ومتحققة على `nazra_f2`.

**الحارس بيحمي كمان من تعديل جاي بعده (سيناريو #94):** البصمة المتوقعة متسجلة من شجرة المصالحة نفسها. `public.approve_invoice_posted(uuid)` هي بالظبط الدالة اللي #94 بيشارك فيها. لو #94 نزل بعد المصالحة وغيّر جسمها، `rollback 000000` هيرفض ويطبع البصمتين — يعني مافيش رجوع بيمسح تعديل #94 بلا ما حد يعرف. وده مش كلام نظري: هو نفس الاختبار السلبي اللي اتعمل (تغيير الجسم بعد البناء ⇒ `exit=3` والبصمتان مطبوعتان).

**ليه حارس `130000` هدف واحد بس:** الميجريشن نفسه بيكتب **دالة واحدة** (`grep -c '^CREATE OR REPLACE FUNCTION' supabase/migrations/20261231130000_money_impl_from_latest.sql` = `1`)، والحارس بيسجل بصمة كل هدف بيتكتب، فعدّه `1` (`sed -n '/do \$fp\$/,/end \$fp\$/p' … | grep -c "^    ('"`). السبب إن باقي الـ8 `_money_impl_*` **أغلقة في المصدر** فالمولّد بيتخطاهم: `build_money_impl_from_latest.py` بيطبع `متطابقة: 0 · متغيرة: 1 · غلاف في المصدر (اتخطّت): 7`. الـ7 دول مالهمش تعديل مباشر أحدث يتنقل للجسم، فمالهومش هدف في الحارس لأن مافيش حاجة بتتكتب لهم أصلًا. `check_pairs.py` بيأكد نفس العد: `ميجريشن=1 · rollback=1 · ناقص=0 · زايد=0`.

## ٦) الرجوع الكامل = بناء `main` بالحرف

الستة ملفات بالعكس (130000 · 000400 · 000300 · 000200 · 000100 · 000000)، كل ملف بمعاملة واحدة و`ON_ERROR_STOP=1`:

| الفحص | النتيجة |
|---|---|
| الستة ملفات | **exit=0 · صفر `ERROR`** (الستة على `nazra_f2` مبني من الشجرة: 338/338) |
| `md5(pg_get_functiondef)` لكل توقيع مقابل بناء `main` (`nazra_main95`) | **300 دالة · 0 سطر اختلاف** |
| لقطة `proacl` كاملة | **0 سطر اختلاف** |
| دوال قبل/بعد الرجوع | **425 → 300** على `nazra_f2` · و`nazra_main95` = **300** |
| القيد | رجع 14 مفتاح |
| `posting_map_health` | **اتسقطت** |

## ٧) الرفض مابيسيبش مخرج جزئي

**العيب اللي كان:** المولّد كان بيكتب الميجريشن قبل فحص الرفض، فالرفض ساب ملف 23,404 بايت بلا rollback.
**الإصلاح:** الفحص قبل أي كتابة، والنصان بيتكتبوا في ملفات مؤقتة وتتنقل بـ`os.replace`.

| الاختبار | النتيجة |
|---|---|
| `refusal_leaves_no_file.sh` | **exit=2 · migrations=0 · rollbacks=0** وحالة النجاح 1 و1 |
| `check_pairs.py` | **39/39 · 36/36 · 83/83 · 1/1 · ناقص 0 · زايد 0** |
| `version_floor.sh` | **auto يحترم الأرضية · رقم أقل exit=1 وصفر ملفات · أرضية أعلى بتغلب** |

**الخمسة اختبارات مسجلين في وظيفة `tenant-guard` في CI.**

## ٨) تجديد جسم `_money_impl_*`

**العيب:** `20261216151000` بيحوّل دوال المال لـ`_money_impl_*` بالـ`RENAME` (السطر 741، القايمة 419–426). أي تعديل بعد كده على الدالة المباشرة ماراحش للجسم. `20261228182000` عدّلت اللوحة، فالجسم فضل على حالة ١٦ ديسمبر.

**الأداة:** `build_money_impl_from_latest.py` بتقرا **أحدث تعريف مباشر** من بناء الشجرة وبتولّد الجسم منه، وبتتخطى أي دالة لسه غلاف في المصدر (7 من 8)، وبترفض لو الجسم بينادي نفسه، وبترفض أي رقم تحت الأرضية `20261231130000`.

**المخرج:** `20261231130000_money_impl_from_latest` — **دالة واحدة** (`get_dashboard_overview`)، والـ7 الباقيين أغلقة فمالهاش تعديل مباشر أحدث.

**الحد:** جسم المنشورة لـ`_money_impl_get_dashboard_overview` **مش في التصدير**، فمش معروف إذا كان على المنشورة فيه إصلاح ٢٨ ديسمبر ولا لأ. **مش متحقق.**

## ٩) بوابة الفلوس: القياس مربوط بتعريفه

| القاعدة | md5 التعريف | X (أدمن في شركة تانية) | Y (أدمن في شركته) |
|---|---|---|---|
| نسخة `main` | `05858e7d67c992b0666d6fe69a41731c` | **يرمي `M-01`** | `t` |
| نص المنشورة | `65bbc9abee6c2aacc3e69f316ee84d02` | **`t` بلا اعتراض** | `t` |

**تصحيح:** القياس القديم كان مكتوب إنه عبر `get_dashboard_overview`، وده غلط؛ اتعمل على `get_monthly_sales_decline()`. وأول مرة قست على قاعدة **بعد** التراجع فقرأت نسخة `main`؛ الجدول فوق على قاعدتين متطابقتين إلا في التعريف.

**اللي ماتقاسش:** باقي الأدوار · باقي الدوال الستة اللي بتنادي البوابة · الدوال التسعة المالية سلوكيًا (بصمة نص بس) · القاعدة المنشورة.

## ١٠) الحد: الـ83 مش خريطة الـ345

بناء 338 فيه **345** توقيع · المقارَن **83** · **262 برّه**. وبرّه القياس: **856 سياسة** · **2792 منحة جدول** · **835 منحة EXECUTE** · المالك والتسلسلات والأنواع.
**مفيش حالة `PUBLIC` في مقارنة المنح لأنها مش موجودة في المنشورة** (المالك فقط 30 · `authenticated+service_role` 23 · `service_role` 19 · `authenticated` 11).

## ١١) حدود لسه مفتوحة

1. **التلاتة أسماء غير محسومين من الأدلة المحفوظة:** `approve_expense_atomic` · `post_manual_journal` · `journal_totals_mismatch`. الوصول للمنشورة محجوب بكلمة سر قديمة، فمسجل **كمانع مش كإجابة**.
2. **قائمة إعداد الكاتب:** مقارنة أسماء ساكنة على `434488bf` من ملفين بس، والبذرة في ترحيل ٤ ديسمبر على `77829e2e` (السطر 53، والـ14 صف 54–67). **الحد: للتسع قيم في الملفين بس.**
3. **تصادم رقم:** `20261231000000`…`000400` بعد إعادة الترقيم. `20261231010000` بقى لـ#93 (`w2_revoke_unreferenced_definer_writers`).
4. **#96:** مالمسش شجرة الفرع. `get_dashboard_overview` عنده هيتغيّر، وإصلاحه لازم يوصل للجسم الداخلي عبر تجديد تاني برقم أعلى.
5. **المنح ممكن تتغير بعد التوليد:** الـrollback بيرجّع الكتالوج اللي اتقرأ وقت التوليد.
6. **مش كل التوقيعات متحققة:** 83 من 345.

## ١٢) صفر كتابة على المنشورة

كل القياس على قواعد محلية مبنية من الملفات: `nazra_main95` · `nazra_v6` · `nazra_v7` · `nazra_fix2` · `nazra_keys2`. **المنشورة اتقرت من تصدير محفوظ.**

## ١٣) بنود المراجعة على `ead84ecf`

| البند | اللي اتعمل | الدليل |
|---|---|---|
| أرقام الترويسة والرفض مكتوبة بالإيد | كل مولّد بيكتب الاسم من `--version` **إجباري** (مفيش افتراضي)، و`check_versions.py` بيفشل لو أي رقم داخلي ≠ اسم الملف | `python3 scripts/parity/check_versions.py` → `OK: كل الأرقام الداخلية = أسماء الملفات (355 ملف)`. **وطلعت عيب حقيقي:** ترويسة `000400` كانت `20261231050000` (الرقم القديم) واتصلحت بالتوليد |
| تعليق `000300` بينسب 15 مفتاح للتجهيز | التعليق اتصلح: الـ15 من القيد نفسه (14 قبل 000200 + PURCHASE_DISCOUNT)، و`provision_tenant_core` **بيزرع 5** | `select (select count(*) from regexp_matches(pg_get_constraintdef(oid), '''[A-Z_]+''', 'g')) from pg_constraint where conname='posting_account_map_key_chk'` → `15` بعد 000200 · `14` على `nazra_main95` |
| `check_pairs` بيغطي أربعة أزواج | الاكتشاف بقى من أسماء الملفات (كل زوج موجود)، والزوج اللي مالوش توقيعات (000200) بيتفحص بأسماء الكائنات | `python3 scripts/parity/check_pairs.py` → **ستة أسطر OK** (000000 · 000100 · 000200 · 000300 · 000400 · 130000) |
| `dashboard_payload_keys` بيتخطى المفتاح الغايب | الغياب بقى فشل؛ `SKIP` بس لو الغلاف أو الجسم نفسه مش موجود | على فرعي: `ERROR: PAYLOAD_KEY_ABSENT (tenant): الغلاف موجود والمفتاح مش في الرد الداخلي` · **exit=3**. ده متوقع: المفتاحين من #96، والترتيب إن #96 ينزل الأول |
| الرجوع مش معاملة واحدة | كل ملفات الـrollback الستة بقت `begin; … commit;` **من المولّد** (`scripts/parity/_txn.py`)، مش بإيد | `grep -c '^begin;$'` و`grep -c '^commit;$'` = `1` و`1` في الستة |
| «425→425» مش إثبات عدم أثر جزئي | القياس بقى على المحتوى: لقطة `md5(pg_get_functiondef)` + `proacl` لكل توقيع قبل المحاولة وبعد الفشل | **0 سطر اختلاف** للاختبارين (000000 و130000) |
| `version_floor` وقع بعد ما `--after-dsn` بقى إجباري | الاختبار بيدّي `--after-dsn` البناء اللي فيه الحزم مطبَّقة | `bash scripts/parity/tests/version_floor.sh <مبني> <main>` → **٣/٣ OK · exit=0** (auto ولّد 20261231140000 · رقم أقل exit=1 وصفر ملفات · أرضية أعلى بتغلب) |

**(١) تفرّد مخرجات المولّد قبل الكتابة.** `scripts/parity/_version.py::assert_unique` بيتنادى في المولّدات الخمسة قبل أي كتابة، وبيفحص **المخرج** (مجلد الميجريشنز + مجلد الـrollbacks) على أي ملف بنفس الرقم وباسم تاني. الدليل: `python3 scripts/parity/build_published_only.py --reconcile /tmp/reconcile.json --version 20261231000300` → `FAIL: الرقم 20261231000300 مستخدم بالفعل في الشجرة بأسماء تانية: …posting_map_health_final_state.sql, …_rollback.sql — التوليد متوقف قبل أي كتابة`، وبعد المحاولة `ls supabase/migrations/20261231000300_*` = **1 ملف** (مافيش كتابة).

**(٤) حارس الغلاف نفسه، مش الجسم بس.** حارس `130000` بقى **هدفين**: `public.get_dashboard_overview()` (الغلاف) و`_money_impl_get_dashboard_overview()` (الجسم). اختبار سلبي على الغلاف: تعديل جسم `get_dashboard_overview` بعد البناء ⇒ `ERROR: بصمة public.get_dashboard_overview() اتغيرت — المتوقعة d50ec82136e681625d9593e7f0573f7b والموجودة 9fd87eb6…` · **exit=3** · **0 سطر** اختلاف في المحتوى قبل المحاولة وبعدها. وحارس `000000` أصلاً فيه `get_dashboard_overview` ضمن الـ31.

**تصحيح في `check_pairs`:** بلوك `do $fp$` بيتشال قبل عد التوقيعات — **المحروس مش بالضرورة مستعاد**، وده اللي كان بيطلّع `rollback=2` لـ130000. وكمان اتصلحت مطابقة عنوان الاستعادة (`· قبل =====` بمسافة) اللي كانت بتخلي التوقيع المستعاد مش متعدود.

**الترتيب بين #96 و130000 (بند ٦).** `20261231130000` بيجدّد الجسم من **أحدث تعريف في الشجرة**؛ لو نزل قبل #96، الجسم بيتجمّد على حالة ما قبل الإصلاح و#96 بيتبخر بصمت. **شرط نشر: 130000 ما ينشرش قبل #96.** بعد ما #96 ينزل: يعاد توليده بنفس الأمر (`--after-dsn <بناء نظيف>`) ويتقاس (بناء 338/0 · الستة rollback · صفر فرق · `dashboard_quotations_count` = 1) وينشر في رفعة تانية. الحارس هيرفض الرجوع لو الدالة اتغيرت بعد التوليد، فالخطر مش صامت من ناحية الرجوع — لكنه صامت من ناحية **الجسم المطبَّق**، وعشان كده الشرط فوق.

**التوقيع المشترك بين #96 و#99 (بند ٧) — مش مقاس.** قاعدة أقل صلاحية مطبقة في `000400`: `revoke all` ثم منح اللي المنشورة بتمنحه بس. لكن اختبار المنح على **الشجرة المجمّعة** (فرعي + #96) مش ممكن هنا: #96 مش في الشجرة، ومفيش ريموت. الاختبار المطلوب بعد الدمج: `python3 scripts/parity/grants_diff.py --dsn <بناء الشجرة المجمّعة>` + `check_pairs.py`. **الفرق بين أقل صلاحية والأوسع مش محسوم بالقياس، فهو فجوة معلنة مش نتيجة.**

**دالة الصحة بقت `20261231000300`** (بند ٤): أي إشارة لرقم قديم في بند #91 لازم تتحدّث.

## ١٤) القياس على شجرة مجمّعة (#99 + #96) — ٣١ ديسمبر

**البناء:** شجرة #99 + `20261231016000_w2_d1_dashboard_tenant_scope` من `e1036874` على قاعدة نضيفة: **339 ميجريشن · 0 فشل**.

| القياس | الشجرة المجمّعة | #99 لوحده |
|---|---|---|
| `md5(pg_get_functiondef('public.get_dashboard_overview()'))` | `d50ec82136e681625d9593e7f0573f7b` (٢٥٧٦ حرف · `can_view_money` ×2 · بينادي `_money_impl_get_dashboard_overview`) | نفسه |
| `md5(pg_get_functiondef('public._money_impl_get_dashboard_overview()'))` | **`ddca074541312204c5207b982c32bc39`** | `069e877685925e163d1f157527f4b03e` |
| فلتر الشركة على `invoice_items` في الجسم | **موجود**: `WHERE ii.tenant_id = v_tenant` في الاستعلامين (عدّ البنود + الهامش) + `p.tenant_id = v_tenant` في JOIN المنتجات | **مش موجود** |
| `integrity` في الجسم | ١ | ٠ |
| `dashboard_payload_keys` | **OK** — «فُحص 2 مفتاح وصفي … والمبلغ متحجب لغير المصرّح» | **PAYLOAD_KEY_ABSENT (tenant)** |
| `dashboard_tenant_scope` (اختبار سلوكي جديد) | **OK** | **SCOPE_TENANT** |

**الحكم:** الشجرة المجمّعة بتبني **غلاف بحارس المال** (`d50ec821`) **وجسم هو جسم #96** (`ddca0745`، فيه فلتر `invoice_items` و`integrity`) — **والجسم القديم (`069e8776`) مش هو اللي بينزل.** السلوك: مستخدم بلا صلاحية مال بياخد `tenant` و`integrity` والمبلغ متحجب؛ صف شركة تانية ماغيّرش أرقام شركتي؛ بند في شركتي على منتج شركة تانية حجب الهامش واللوحة رجعت.

**تصحيح على كلامي السابق:** فشل `dashboard_payload_keys` على #99 كان **ليه سببين**: (أ) المفاتيح فعلًا مش في الجسم القديم — ده الحقيقي، و(ب) عيب في الاختبار نفسه: `v_raw` كان بيتقرا **قبل** ضبط `request.jwt.claims`، فكان بيرجع `{"error":"no_tenant"}` والغياب مالوش علاقة بالبوابة. اتصلح (الـclaims بتتضبط قبل القراءة)، والفشل على #99 فضل قايم للسبب (أ) — والنجاح على المجمّعة مقاس بعد التصحيح.

**اختبار جديد في الشجرة:** `scripts/parity/tests/dashboard_tenant_scope.sql` — سلوكي (مش نص): صف في شركة تانية ماغيّرش الأرقام، وبند على منتج شركة تانية حجب الهامش واللوحة رجعت. **بيفشل على #99 لوحده وبينجح على المجمّعة** — يعني بوابته حمرا لحد #96، وده مقصود.

**ملاحظة على التجديد:** إعادة توليد `130000` **على الشجرة المجمّعة** بتطلع **ميجريشن فاضي** (`8 غلاف في المصدر · 0 متغيرة`) لأن #96 بيخلّي `get_dashboard_overview` غلافًا في المصدر — فمالوش جسم يتجدّد. **التوصية: `130000` يتشال من #99 لما #96 ينزل** بدل ما يفضل ملف فاضي، والرجوع بتاعه كمان.

## ١٥) حدود حارس المصدر في `build_money_impl_from_latest.py`

الحارس بيرفض لما الجسم المطبَّق فيه `integrity` والجسم المولّد مافيهوش. ده اللي بيغطيه، **وده اللي مابيغطيهوش**:

1. **علامة واحدة.** الشرط على وجود `integrity` في الجسم المطبَّق وغيابها من المولّد. **أي إصلاح لاحق مابيضيفش العلامة دي مش محمي**، ولو كان أهم — مصدر أقدم بيكتب فوقه بلا ما حد يعرف.
2. **مفيش مقارنة عمر ولا سلالة.** مابيقارنش تواريخ ولا كوميتات ولا أرقام ترحيل. لو العلامة موجودة في الاتنين، المصدر الأقدم بيعدّي.
3. **الدوال اللي المولّد بيمشي عليها بس** (`--functions` / `DEFAULT_FUNCS`). أي جسم خارج القايمة مش مفحوص.
4. **بيحمي الجسم الداخلي اللي بيتكتب، مش الغلاف.** تعريف `get_dashboard_overview` المباشر مش محمي — ترحيل تاني يعيد تعريفه مش هيتوقف عند الحارس.
5. **مابيمسكش مصدرًا قديمًا بيغيّر محتوى غير `integrity`** — تحسين أداء أو تعديل نص. الفرق ده بيعدّي.
6. **`--source-dsn` و`--current-dsn` من شجرتين مختلفتين مسموحين** لو العلامة متطابقة. الحارس مش بديل عن إن اللي بيشغّل الأداة يعرف مصدره.

## ١٦) ردّ مراجعة #100: الاختلاف الخامس المعلن، وتاريخ المستند في قيد الاعتماد

### أ) الاختلاف الخامس — وسيط فقد قيمة افتراضية

المراجع عدّ **٧١ مطابقًا + ٤ فروق مفسَّرة + فرق خامس غير معلن**. الخامس هو:

`_has_posted_journal(text, uuid, uuid)` — تعريف المنشورة فيه
`_tenant_id uuid DEFAULT NULL::uuid`، والتعريف في
`supabase/migrations/20261231000100_published_only_functions.sql` بلا الـDEFAULT.

**السبب موجود في المولّد، ومكانه غلط:** `scripts/parity/build_published_only.py` فيه
`NO_DEFAULT = {"_has_posted_journal(text,uuid,uuid)"}` مع تعليق يشرح إن الـDEFAULT مع التوقيع
الثنائي `_has_posted_journal(text, uuid)` اللي `main` بيعرّفه بيخلّي النداء الثنائي
`_has_posted_journal('invoice', id)` ملتبسًا، والخطأ المذكور هناك
`function public._has_posted_journal(unknown, uuid) is not unique` — في مسار اعتماد الفاتورة
وتسجيل الدفعة. **الانحراف كان معلنًا في كود المولّد ومش في التقرير**، والمراجع بيقرأ التقرير.

**اللي اتعمل:** الانحراف اتسجل في ترويسة `20261231000000_functions_reconcile_published.sql`
وفي القسم ده. **اللي ما اتعملش:** ما أعدتش قياس الخطأ على قاعدة — الرقم ده إفادة من المولّد،
مش رصد مني، ولو المطلوب إرجاع الـDEFAULT فأول حاجة تتقاس هي الالتباس نفسه.

### ب) تاريخ المستند في قيد الاعتماد

`approve_invoice_posted(uuid)`: نسخة المنشورة (اللي المصالحة بتنقلها) بتحسب قيد الاعتماد
بـ`CURRENT_DATE`، لأنها مش بتبعت `journal_date` في `post_document_atomic`. `main` فيه إصلاح
`20261228194500_hdate_a_invoice_date` اللي بيبعت `'journal_date', v_inv.invoice_date` — وده اللي
مشى في اتجاه «تاريخ المستند مش تاريخ الاعتماد».

**الفرق بالحرف بين نسختي الدالة** (استخراج من الشجرة، مش من قاعدة):

```diff
-  SELECT ... i.status, i.approval_status, i.invoice_date
+  SELECT ... i.status, i.approval_status, i.total_amount
...
     jsonb_build_object(
       'tenant_id', v_inv.tenant_id,
-      'journal_date', v_inv.invoice_date,
       'description', ...
```

**اللي اتعمل:** التعريف في `20261231000000` بقى بياخد **الاتنين** — `i.total_amount` (اللي
نسخة المنشورة بتستخدمه في `needs_approval`) و`i.invoice_date` — وبقى يبعت
`'journal_date', v_inv.invoice_date` زي `main`. باقي نسخة المنشورة زي ما هو: فحوص سلسلة
الموافقات وفصل المهام (`H08`) اللي `main` مافيهوش. يعني النسخة النهائية = نسخة المنشورة +
إصلاح تاريخ المستند، مش واحدة منهم بدل التانية.

**اللي ما اتعملش:** ما اتقاسش على قاعدة إن القيد بيتسجل بتاريخ الفاتورة فعلًا؛ الدليل هنا
مقارنة نصية. بوابة `W2-D1` و`DB gates` هي اللي بتثبت إن البناء لسه شغال.

## ملحق: جدول مصادر الأرقام

كل الأرقام على رأس محلي، **مش مرفوع**.

| الرقم | معناه | الأمر | المخرج |
|---|---|---|---|
| **83** | توقيعات في التصدير | `grep -c '^-- ===== ' docs/measurements/PUBLISHED_FUNCTIONS.sql` | `83` |
| **345** | كل التوقيعات في البناء | `select count(*) … prokind='f'` | `345` |
| **76 / 7** | مطابق / مختلف | `reconcile_functions.py --dsn nazra_v7` | `identical after normalization: 76 / 83 · different: 7` |
| **0 اختلاف ACL** | كل توقيع من الـ83 | `grants_diff.py --dsn nazra_v7` | `ACL مطابق: 83` · `ACL مختلف: 0` |
| **835** | منح EXECUTE في البناء | `select count(*) from information_schema.routine_privileges where routine_schema in ('public','private')` | `835` |
| **39/39 · 36/36 · 83/83 · 1/1** | توقيعات الميجريشن مقابل الـrollback لكل حزمة | `python3 scripts/parity/check_pairs.py` | أربع سطور `OK` بـ`ناقص=0 · زايد=0` |
| **5917 / 0** | طول اللوحة على `main` وموضع `can_view_money` | `select length(pg_get_functiondef('public.get_dashboard_overview()'::regprocedure))` و`position(...)` على `nazra_main95` | `5917` · `0` |
| **2576 / 455** | نفس القياس على بناء الحزم | نفس الأمر على `nazra_v7` | `2576` · `455` |
| **5464 → 6175** | طول الجسم المولّد قبل/بعد التجديد | `select length(pg_get_functiondef('public._money_impl_get_dashboard_overview()'::regprocedure))` | `5464` على `nazra_main95` · `6175` على `nazra_v7` |
| **2** | `quotations_count` بعد التجديد | `dashboard_quotations_count.sql` على `nazra_v7` | `OK: quotations_count = 2` |
| **338/0** | بناء الشجرة كاملة | `bash scripts/deploy/build_local.sh nazra_f2 supabase/migrations` | `BUILD nazra_f2: ok=338 fail=0` |
| **425 → 300** | دوال `public`+`private` قبل/بعد الستة rollbacks | `select count(*) … nspname in ('public','private') and prokind='f'` | `425` قبل · `300` بعد · `nazra_main95` = `300` |
| **0 سطر** | فرق اللقطة الكاملة (تعريف + ACL) بعد الستة مقابل `main` | `diff /tmp/pub_f2.txt /tmp/pub_main.txt \| wc -l` | `0` |
| **31 / 1** | أهداف متسجلة في حارس البصمة | `sed -n '/do \$fp\$/,/end \$fp\$/p' <rollback> \| grep -c "^    ('"` | `31` (000000) · `1` (130000) |
| **exit=3 ×2** | الرفض عند تغيير دالة هدف بعد التوليد | أمرا `psql … -f <rollback>` في القسم ٥ب | بصمتان مطبوعتان + صفر تغيير في عدّاد الدوال |
| **sha256** | بصمات الملفات في القسم ٠ | `sha256sum supabase/migrations/20261231*.sql supabase/rollbacks/20261231*_rollback.sql scripts/parity/build_*.py` | مطابقة لجدول القسم ٠ |
| **345 → 300** | دوال `public`+`private` قبل/بعد الستة على بناء نظيف | لقطة `md5(pg_get_functiondef)`+`proacl` | `nazra_g5`: قبل `345` · بعد `300` · `nazra_main95` `300` · فرق `0` |
| **1 / 1** | `begin;` و`commit;` في كل rollback | `grep -c '^begin;$'` · `grep -c '^commit;$'` | الستة: `1` و`1` |
| **0 سطر** | أثر الفشل بعد الرفض (محتوى، مش عدد) | `diff` لقطة قبل المحاولة ↔ بعد الفشل | `0` للاختبارين |
| **355 / 0** | ملفات فحص أرقام الإصدار / الفاشلة | `python3 scripts/parity/check_versions.py` | `OK: … (355 ملف)` |
| **3/3** | اختبار الأرضية بعد إصلاح `--after-dsn` | `bash scripts/parity/tests/version_floor.sh nazra_g4 nazra_main95` | ثلاثة `OK` · `exit=0` |
