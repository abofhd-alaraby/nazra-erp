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
| `supabase/migrations/20261231000300_posting_map_health_final_state.sql` | `0f66a38f80b722586729e30de260e6fad1f092886f3ab6a47d45411d25490fa1` |
| `supabase/migrations/20261231000400_function_execute_grants_match_published.sql` | `d0dab0b634267abc8dc6cff60f24e10f6213b816d0db2f525518b8035387e1b7` |
| `supabase/migrations/20261231130000_money_impl_from_latest.sql` | `6511c54d10808bc9a0722e3b6f6dba237e703fa98b067fe2b41861460ab6f038` |
| `supabase/rollbacks/20261231000000_functions_reconcile_published_rollback.sql` | `c5889e89f810c76408c556894291bc6e076a8a9409ecd1c10f73222a44dc65eb` |
| `supabase/rollbacks/20261231000100_published_only_functions_rollback.sql` | `c5b6eb8686a18b9ff331d272d6668fbbe373fabb075897dd7690e1fa3dc44439` |
| `supabase/rollbacks/20261231000200_posting_account_map_purchase_discount_rollback.sql` | `fc4a0f9446735fb456a370ec39e62a38cd3e8322c32bf6d4748b73ef8d06ddff` |
| `supabase/rollbacks/20261231000300_posting_map_health_final_state_rollback.sql` | `52f8b7ff06b50a9d752227c9c11d431b44f0fac8eaed635cf6f188f06bdf3900` |
| `supabase/rollbacks/20261231000400_function_execute_grants_match_published_rollback.sql` | `d7e2fcc56fcc2423c5025b798f941292319f3b88de8a4587cc5c96a18a50cff5` |
| `supabase/rollbacks/20261231130000_money_impl_from_latest_rollback.sql` | `e78296fd259a9c8a4a7e8f5ad414811d00ca8575a04de13f9deab3d59c2d1369` |
| `scripts/parity/reconcile_functions.py` | `1a78ed3665fcae0fc6e839bde9c66930a00f99090d29124f3a64d2462d7d1851` |
| `scripts/parity/build_reconciliation.py` | `6e434639b42f82afa52ec3e60c7e728c0b178470d521a264058810ab40e62581` |
| `scripts/parity/build_published_only.py` | `f88eed4afa7a664d8c0f7f703d0841073978503b0ffc231841598cf45019250a` |
| `scripts/parity/build_grants_reconcile.py` | `06a95deb894935ff42fbc478a4bd3bf1401241903895f62dc91afc86e9bcb1b0` |
| `scripts/parity/build_posting_map_health_final.py` | `815e73a93a4ac462c04d33436d3dd2462677e25ef9b2846f03bb5b905ac76981` |
| `scripts/parity/build_money_impl_from_latest.py` | `576bea4b4f8edcabd298b97207e3e5e68a2883c8399825cfdb484707d6076e46` |
| `scripts/parity/grants_diff.py` | `6a7465ab58fb30e6db7e1fb275a4d0b6b5a4079da942f7c0653925f3fde23962` |
| `scripts/parity/check_pairs.py` | `580274a0becf762efddec1ef1d25d9852b86cbd275db9f9c5456f73e2bc909b0` |
| `scripts/parity/tests/dashboard_quotations_count.sql` | `6887d3926e5b018907dba74d84c640f07e15614a955207b2bd2d8b75b1f0e81e` |
| `scripts/parity/tests/dashboard_payload_keys.sql` | `f57898407de019a56a0a3398c1113ab5b434e633fbabcbf6144affe6e0b17e6d` |
| `scripts/parity/tests/refusal_leaves_no_file.sh` | `3a3fa3e37dba838445ba721d87ac107fa041bd30d6736974e74920890c3bd1a9` |
| `scripts/parity/tests/version_floor.sh` | `3e120e9669462bddf9b93641f6307f066fab3af82c1a4ea9493bd2d57b4bfb82` |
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
