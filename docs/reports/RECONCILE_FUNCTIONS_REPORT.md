# مصالحة انحراف الدوال: التقرير

## ٠) المرجع والبصمات

| البند | القيمة |
|---|---|
| الأساس | `77829e2e` (main) |
| ميجريشنات الأساس | **332** |
| الفرع | `reconcile/on-main-77829e2e` |
| ميجريشنات الفرع | **337** |
| تصدير المنشورة | `docs/measurements/PUBLISHED_FUNCTIONS.sql` · 83 مفتاح |

```bash
git ls-tree -r --name-only 77829e2e supabase/migrations | grep -c '\.sql$'   # 332
ls supabase/migrations/*.sql | wc -l                                          # 337
grep -c '^-- ===== ' docs/measurements/PUBLISHED_FUNCTIONS.sql                # 83
```

**بصمات الملفات المقيسة.** لو بصمة ملف عندك مختلفة عن اللي هنا، الأرقام مش بتخص الشجرة اللي عندك.

| الملف | sha256 |
|---|---|
| `supabase/migrations/20261231010000_functions_reconcile_published.sql` | `2a8886aafce122258cbfea9ebbeae7a45a51c16d658ac90ba4322cc9b3e13c1a` |
| `supabase/migrations/20261231020000_published_only_functions.sql` | `1d89d8c330dc2fe664b55eced2c12c08e2928dfadd94d90fa089bb4fd5e0e02e` |
| `supabase/migrations/20261231030000_posting_account_map_purchase_discount.sql` | `f61fca1cf237fa1a02967406d92b8d9b726d8920ae27a92271eb962bce932c63` |
| `supabase/migrations/20261231040000_posting_map_health_final_state.sql` | `9038b6fa92d57f19f85528ba85bfdae98f5b0f17478fba68444ba2f68065c8b6` |
| `supabase/migrations/20261231050000_function_execute_grants_match_published.sql` | `f122311003e0c0b798480d9abd4b4dc090e9d5e2309d0eb854296bead05541c2` |
| `supabase/rollbacks/20261231010000_functions_reconcile_published_rollback.sql` | `76f13f9d1b60579edd2e1924c71345ef6f7a2e3ac5f20c9fb07e3038109adce3` |
| `supabase/rollbacks/20261231020000_published_only_functions_rollback.sql` | `28425c668a1e5e09614d5f55d94f6e6908a1633c6476a145a479320c7ba3c7b7` |
| `supabase/rollbacks/20261231030000_posting_account_map_purchase_discount_rollback.sql` | `309780333f583b33bd78bf29a2ee53cd72a41ba9afaf4a42d3be1cbd8b1d0daa` |
| `supabase/rollbacks/20261231040000_posting_map_health_final_state_rollback.sql` | `2449419db147867c3ecfe3f510e88e65b7d130f1a9be9ff967f0f7196e54979b` |
| `supabase/rollbacks/20261231050000_function_execute_grants_match_published_rollback.sql` | `7a311148a1cff6d08924a190913ed33aabd8eaa060ff04998c3759d4cfaf813c` |
| `scripts/parity/reconcile_functions.py` | `1a78ed3665fcae0fc6e839bde9c66930a00f99090d29124f3a64d2462d7d1851` |
| `scripts/parity/build_reconciliation.py` | `40e520cd1dd62656df7175ee6a8277d3aaf2f31a6ad0dc923ede5f43cdb894d0` |
| `scripts/parity/build_published_only.py` | `e87ceb90f8653d620c93b6e96e619d5905c149ae0b1fb7d6b36c965cba14ffc9` |
| `scripts/parity/build_grants_reconcile.py` | `f9e64443329161c7c2571c863cf856e2ed7b47d501ec8b6f5e5691a1af7782ae` |
| `scripts/parity/build_posting_map_health_final.py` | `50fcce07540eb8a9437847d3d7de42272895de8d8145a187ed5e56cf96d9fdd9` |
| `scripts/parity/build_money_impl_from_latest.py` | `999f261b27cc2c16010a38b45c4bd63314f0905534d81fd1b7e8a0327e6248bf` |
| `scripts/parity/grants_diff.py` | `6a7465ab58fb30e6db7e1fb275a4d0b6b5a4079da942f7c0653925f3fde23962` |
| `scripts/parity/check_pairs.py` | `620661906d5a05b0706056e2727703cd4afe11d4f0f3c8706df9bea0530ead26` |
| `scripts/parity/tests/dashboard_quotations_count.sql` | `c91e95f139bec371fac16d56420c0e31999d778e17c8401741e811824f8118a1` |
| `scripts/parity/tests/refusal_leaves_no_file.sh` | `3a3fa3e37dba838445ba721d87ac107fa041bd30d6736974e74920890c3bd1a9` |
| `scripts/parity/tests/dashboard_payload_keys.sql` | `57e6a22403518703d7f9f0d50c55fd15e7f31fc0ca29697bd865b24b2371a4fa` |
| `scripts/parity/tests/version_floor.sh` | `3e120e9669462bddf9b93641f6307f066fab3af82c1a4ea9493bd2d57b4bfb82` |
| `docs/measurements/PUBLISHED_FUNCTIONS.sql` | `2b3ad34a893d194c0a7f7915638e8853b621ae8c777cfff2384aa16e30e8f803` |

## ١) الرقم

**القياس على:** بناء `nazra_v3` = الأساس + الحزم الخمسة = **337 ميجريشن · 337 نجح · صفر فشل**.

| البند | العدد |
|---|---|
| دوال في تصدير المنشورة | 83 |
| **مطابقة للمنشورة بعد التطبيع** | **76** |
| **مختلفة، وكلها استثناءات مكتوبة** | **7** |
| ناقصة من البناء | **0** |

```bash
python3 scripts/parity/reconcile_functions.py \
  --export docs/measurements/PUBLISHED_FUNCTIONS.sql --dsn nazra_v3
# identical after normalization: 76 / 83 · different: 7
```

**تصحيح في حساب التصدير نفسه:** ترويسة `PUBLISHED_FUNCTIONS.sql` بتقول «B. 39» وعلامة القسم بتقول «(39 keys)»، **والرقم غلط**. قسم B فيه **40** تعريف (آخرها `save_user_limits(uuid,jsonb)` عند السطر 2119)، وقسم C فيه **43**. **40 + 43 = 83**، وهو نفس عدد المفاتيح المقيس. مجموع الترويسة 82 لأنها ناقصة واحد.
**الحزمة الأولى عندي 39 دالة، وده صح ومش بيتغيّر:** الـ40 بتاعة التصدير، مش بتاعة الترحيل.

**التفكيك:** 2 متطابقة أصلًا في `main` · 31 في الحزمة الأولى · 8 دوال `_money_impl_*` · **36** في الحزمة التانية · **1** في `20261231040000` · 5 استثناءات `main`.
**2 + 31 + 8 + 36 + 1 = 78 إدخال · 76 مطابق + 2 مختلفين (`posting_map_health` · `get_dashboard_overview`) · و5 استثناءات = 83.**

**التطبيع المعلن:** `norm()` بيوحّد المسافات، وبيعامل `::public.X` و`::X` كنفس النوع، وكذلك `extensions.mv_ar_aging`. **3 دوال مطابقة بعد التطبيع بس** (`_payment_row_and_journal` · `ensure_logistics_posting_accounts` · `save_invoice_with_items`).

## ٢) الاستثناءات الستة

| الدالة | النسخة اللي كسبت | السبب |
|---|---|---|
| `private.can_view_money(text)` | `main` | المنشورة بتتجاوز أي أدمن في أي شركة بلا شرط `tenant_id` |
| `save_role_section_permissions(uuid,jsonb)` | `main` | `main` بيرفض الأقسام خارج الـ18 وبيرفض `INVALID_CHANGES` |
| `backup_health(integer)` | `main` | `main` بيقصرها على `is_platform_admin` |
| `auto_assign_default_tenant()` | `main` | المنشورة بتعمل شركة تلقائيًا عند التسجيل |
| `handle_new_user()` | `main` | نفس السبب، وبيمنع `provision_tenant` |
| `posting_map_health(uuid)` | نص المنشورة + مفتاح واحد | بوابة القيم كانت بـ14 والحالة النهائية 15 |
| `get_dashboard_overview()` | نص المنشورة + مفتاحين في قايمة السماح | `tenant` و`integrity` بيانات وصفية بيضيفها #96، ولازم يوصلوا لكل مستخدم (بند ٣ب) |

## ٣) `posting_map_health`: مالك واحد، وبوابة مربوطة بالحالة النهائية

**العيب:** نص المنشورة بيعرّف 14 مفتاح في `expected`. الميجريشن `20261231030000` بيوسّع القيد لـ15، و`private.provision_tenant_core` بيزرع `PURCHASE_DISCOUNT`. فالمفتاح ده كان بيتزرع وبيبقى برّه أي فحص.

**القياس** (نفس الـ`insert` على قاعدتين، الفرق الوحيد وجود `20261231040000`):

| القاعدة | `posting_map_health` عن `PURCHASE_DISCOUNT` |
|---|---|
| بناء 335 بلا `20261231040000` | **صفر صفوف** |
| بناء 337 معه | **`INELIGIBLE_ACCOUNT | PURCHASE_DISCOUNT | asset`** |

**المالك واحد:** الدالة متعرّفة في `20261231040000` **بس**. الحزمة التانية (`20261231020000`) بتستثنيها صريحًا (`OWNED_ELSEWHERE` في `build_published_only.py`) عشان ميبقاش ليها تعريفين. والـrollback بتاعها **بيسقطها**، لأن قبلها كانت مش موجودة.
**وده كمان اتصلح بسببه ترتيب الأرقام:** `20261231040000` (التعريف) قبل `20261231050000` (المنح)، لأن المنح بتشمل التوقيع ده.

## ٣ب) قايمة سماح اللوحة: مفتاحان لـ#96، وقبلها لوحة بلا بوابة على `main`

**العيب اللي كان هيدخل بالدمج:** غلاف `get_dashboard_overview` بيفلتر الرد بقايمة سماح صريحة. أي مفتاح جديد مش في القايمة ومش معروف كمفتاح مبلغ بيتحجب. **#96 بيضيف `tenant` و`integrity`**، والاتنين بيانات وصفية مش مبالغ. من غير توسيع القايمة، المستخدم اللي بلا صلاحية مال بيخسر **الشركة** و**علامة السلامة** بعد الدمج.

**الإصلاح (في المولّد، مش بإيد):** `BODY_PATCHES` في `build_reconciliation.py` بيضيف `'tenant'` و`'integrity'` في **مكانين**: شرط `k NOT IN (...)`، وإسقاط `jsonb_build_object(...)`. الاستبدال حرفي، ولو المقطع مش موجود **التوليد بيفشل** بدل ما يسكت. القايمة مش مفتوحة: مفتاحان بالاسم.

**القياس** (قاعدة عليها الحزمة + جسم مُحاكي بيرجّع `tenant` و`integrity` و`today_revenue`، زي رد #96):

| المستخدم | `tenant` | `integrity` | `today_revenue` |
|---|---|---|---|
| أدمن الشركة (بصلاحية مال) | موجود | موجود | **موجود** |
| دور مخصص بلا صلاحية مال | موجود | موجود | **متحجب** |

الاختبار: `scripts/parity/tests/dashboard_payload_keys.sql` → `OK: tenant و integrity موجودين للاتنين، والمبلغ مخفي لغير المصرّح`. **وعلى الشجرة الحالية (بلا #96) بيفشل بـ`PAYLOAD_TENANT_MISSING`**، وده مقصود: المفتاح مش موجود لسه.

**والاكتشاف اللي أكده الفحص:** على `main` الدالة العامة **مش غلاف**. `20261228182000` كتبت تعريفها من جديد بعد بوابة المال في `20261216151000`، فالغلاف اتغطّى.
| القاعدة | `get_dashboard_overview` | مين بينادي `_money_impl_get_dashboard_overview` |
|---|---|---|
| `main` (332) | **5917 حرف · بلا بوابة** (`position('can_view_money')=0`) | `private.nazra_money_gate_assert` بس (فحص اتساق) |
| بناء الحزم (337) | **2576** حرف · فيها البوابة (`position=455`) | `nazra_money_gate_assert` + `public.get_dashboard_overview` |

**يعني `main` الحالي فيه لوحة بلا بوابة مال، والجسم المولّد كود ميت عليها، و#92 هو اللي بيرجّع البوابة.** ده كان في الخطة كـ«رجوع الغلاف»، لكن **الأثر ده (لوحة بلا بوابة على main) مكانش مكتوب صريح قبل كده.**

## ٤) منح التنفيذ: ثلاث حالات، والرجوع بيرجّع اللي قبله

| الحالة | ACL مختلف من 83 |
|---|---|
| قبل `20261231050000` | **49** |
| بعد التطبيق | **0** |
| بعد الرجوع | **49** |

**والدليل الأقوى:** لقطة `proacl` كاملة للـ345 توقيع قبل التطبيق مقابل بعد الرجوع = **0 سطر اختلاف**.
**اتجاه الـ49:** البناء كان بيمنح `authenticated` و/أو `service_role` على دوال المنشورة مامنحاهمش: **صلاحية أوسع من المرجع**.
**عيب اتصلح:** 3 توقيعات فيها `timestamp with time zone` كان الـrollback بيرجّعها `PUBLIC` (أوسع من الأصل) بسبب مفتاح مقطوع. المولّد بقى يرفض التوليد بدل ما يفترض `DEFAULT`.

```bash
python3 scripts/parity/grants_diff.py --dsn <بناء-قبل-التطبيق> --list
```

## ٥) الحراس بالتوقيع الكامل

| الملف | الحارس |
|---|---|
| rollback 1 | `to_regprocedure('public._money_impl_get_customer_stats()') is null` |
| rollback 2 | `to_regprocedure('public._assert_cash_register(uuid, uuid)') is null` |
| rollback 4 | `to_regprocedure('public.posting_map_health(uuid)') is null` |
| rollback 5 | `to_regprocedure('private.can_view_money(text)') is null` |
| rollback 3 | نص القيد لازم يحتوي `PURCHASE_DISCOUNT` (أثر التطبيق) |

مفيش حارس بيدوّر على `proname` لوحده، ومفيش واحد بيعتمد على `migration_log`.

## ٦) الرجوع الكامل = بناء `main` بالحرف

بناء `nazra_v3` (337) ثم الـrollbacks بالعكس 5 · 4 · 3 · 2 · 1، كل ملف بمعاملة واحدة و`ON_ERROR_STOP=1`:

| الفحص | النتيجة |
|---|---|
| الخمسة ملفات | **exit=0 · صفر `ERROR`** |
| `md5(pg_get_functiondef)` لكل توقيع مقابل بناء `main` (332) | **300 دالة · 0 سطر اختلاف** |
| لقطة `proacl` كاملة | **0 سطر اختلاف** |
| القيد | رجع 14 مفتاح |
| `posting_map_health` | **اتسقطت** (كانت مش موجودة قبل الحزمة) |

## ٧) الرفض مابيسيبش مخرج جزئي، والاختبارات في CI

**العيب اللي كان:** المولّد كان بيكتب الميجريشن قبل فحص الرفض، فالرفض ساب ملف 23,404 بايت بلا rollback.
**الإصلاح:** الفحص بقى قبل أي كتابة، والنصين بيتكتبوا في ملفات مؤقتة وتتنقل بـ`os.replace` بعد نجاح كل حاجة.

| الاختبار | الأمر | النتيجة |
|---|---|---|
| الرفض ميسيبش أثر | `bash scripts/parity/tests/refusal_leaves_no_file.sh <dsn>` | **OK: exit=2 · migrations=0 · rollbacks=0** وحالة النجاح 1 و1 |
| اكتمال الزوج | `python3 scripts/parity/check_pairs.py` | **39/39 · 36/36 · 83/83 · 1/1 · ناقص 0 · زايد 0** |

**والاتنين مسجّلين في بوابة السلوك في CI** (وظيفة `tenant-guard` في `.github/workflows/ci.yml`)، مع اختبار تالت في البند اللي جاي.

## ٨) 🔴 انحراف حقيقي اتكشف: جسم `_money_impl_*` متجمّد عند ١٦ ديسمبر

`20261216151000` بيحوّل دوال المال لـ`_money_impl_*` بـ`RENAME` (السطر 741، والقايمة في 419–426). بعد كده `20261228182000` كتبت **جسم جديد مباشر** على `get_dashboard_overview`، فالتعديل ده ماراحش للجسم المولّد.

**الفرق في النص:** الجسم المولّد **5464** حرف · md5 `9d3b7a72944ba0460c7bb160c622d731`. المباشر على `main` **5917** حرف · md5 `9d0bc31248d0caee3561adb184769b9f`. الفرق كله في عدّاد عروض الأسعار: المولّد بيقرا من `quotations` (جدول ميت)، والمباشر من `quotes` مع فحص `relispopulated`.

**الأثر السلوكي، على نفس البيانات** (صف واحد في `quotes`، صفر في `quotations`):

| القاعدة | الحالة | `quotations_count` |
|---|---|---|
| `nazra_p332` (main) | 332 | **1** |
| بناء الحزم قبل الإصلاح | 337 | **0** |
| بناء الحزم بعد تجديد الجسم | 337 + تجديد | **1** |

**الاختبار اللي بيمنع الرجوع:** `scripts/parity/tests/dashboard_quotations_count.sql` — بيقيس العدّاد من `get_dashboard_overview` مقابل `COUNT(*)` من `quotes`. **بيفشل على الشجرة الحالية (`DASHBOARD_QUOTATIONS_COUNT: رجّع 0 والمصدر فيه 1`) وبينجح بعد التجديد.** مسجّل في CI.

**الأداة:** `scripts/parity/build_money_impl_from_latest.py` — بتقرا **أحدث تعريف مباشر** من بناء الشجرة (`--source-dsn`) وتولّد `_money_impl_*` منه، وبتتخطى أي دالة لسه غلاف في المصدر. **مفيش جسم مكتوب بإيد.** المدخل والحد:
- **الترتيب مضمون بالرقم:** ترحيل التوليد لازم ياخد أعلى رقم في الشجرة، أعلى من `20261231016000` (#96). **لسه ماتولّدش، مستني دخول #96.**
- جسم المنشورة لـ`_money_impl_get_dashboard_overview` **مش في التصدير** (الاسم بيظهر مرة واحدة جوه الغلاف كنداء، وصفر كتلة تعريف)، فمش معروف إذا كان على المنشورة فيه إصلاح ٢٨ ديسمبر ولا لأ. **مش متحقق.**

## ٩) بوابة الفلوس: القياس مربوط بتعريفه

**قاعدتين، الفرق الوحيد تعريف `private.can_view_money`:**

| القاعدة | md5 التعريف | X (أدمن في شركة تانية) | Y (أدمن في شركته) |
|---|---|---|---|
| نسخة `main` | `05858e7d67c992b0666d6fe69a41731c` | **يرمي `M-01`** | `t` |
| نص المنشورة | `65bbc9abee6c2aacc3e69f316ee84d02` | **`t` بلا اعتراض** | `t` |

**تصحيحان لازم يتقالوا:**
1. القياس القديم كان مكتوب إنه عبر `get_dashboard_overview`. **غلط.** في بناء الحزم اللوحة **بتنادي** `private.can_view_money('dashboard')` (سطر 789 في ملفي)، لكن القياس ده اتعمل على `get_monthly_sales_decline()` لأنه بلا بارامترات.
2. أول مرة قست البوابة على قاعدة **بعد** ما رجّعت كل الحزم، فقرأت نسخة `main`. القياس الصحيح هو الجدول فوق، على قاعدتين متطابقتين إلا في التعريف.

**اللي ماتقاسش:** باقي الأدوار · باقي الدوال الستة اللي بتنادي البوابة · سلوك اللوحة لكل مستخدم · الدوال التسعة المالية سلوكيًا (اتقارنت **بصمة نص** بس) · القاعدة المنشورة.

## ١٠) الحد: الـ83 مش خريطة الـ345

بناء 337 فيه **345** توقيع في `public` و`private` · المقارَن **83** · **262 برّه المقارنة**. وبرّه القياس كمان: **856 سياسة** · **2792 منحة جدول** · المالك والتسلسلات والأنواع. **الرقم 83 مش هيتوسّع.**

**ومفيش حالة `PUBLIC` في مقارنة المنح لأنها مش موجودة في المنشورة** (التوزيع: المالك فقط 30 · `authenticated+service_role` 23 · `service_role` 19 · `authenticated` 11).

## ١١) حدود لسه مفتوحة

1. **التلاتة أسماء غير محسومين من الأدلة المحفوظة:** `approve_expense_atomic` (ظهر في مراسلة ٩ ديسمبر عن حزمة مقترحة في ٨ ديسمبر، والملف نفسه مش محفوظ) · `post_manual_journal` (الوجود والغياب غير متحققين) · `journal_totals_mismatch` (علاقة مش دالة). والوصول للمنشورة محجوب بكلمة سر قديمة، فمسجل **كمانع مش كإجابة**.
2. **قائمة إعداد الكاتب:** مقارنة أسماء ساكنة على `434488bf` من ملفين بس، والبذرة المقابلة في ترحيل ٤ ديسمبر على `77829e2e` (السطر 53، والـ14 صف 54–67). المطابقان `cancel_credit_note` و`confirm_credit_note`. **الحد: للتسع قيم في الملفين بس، مش جرد ولا دليل على السجل الحي.**
3. **تصادم تعريف اللوحة:** في شجرتي 9 ملفات بتعرّف `get_dashboard_overview` وآخرها ملفي. `20261231016000` (#96) **مش في شجرتي** (صفر ذكر في كل المرجعيات)، **ومش متحقق من محتواه**، وبالفرز هو **بعد** ملفي فهيتنفّذ بعده.
4. **تصادم رقم الترحيل مع #91: مؤكد، والحل على #91.** عندي `20261231010000_functions_reconcile_published.sql`، وعند #91 على `17aa0782` ملف `20261231010000_phase1_signup_lockdown.sql`. **نفس الرقم، ملفين مختلفين، فرعين مختلفين. #91 هو اللي بيعيد الترقيم، وملفي مابيتغيّرش.**
   **من قايمة #91 اللي وصلت (مش مقيسة عندي، فرعهم مش عندي):** 340 ملف · مفيش تصادم رقم حقيقي جوه الفرع (التكرار الوحيد `20261228210000` هو `.sql` + `.manifest.md` لنفس الترحيل) · 333 رقم مشترك مع #92، وده متوقع لأن الاتنين متفرعين من `main`.
   **والاعتماد المعلن:** من الـ7 ملفات اللي في #91 بتحيل على ترحيلات مش موجودة فيه، **واحد بس هو اعتماد حقيقي على حزمتي**: `20261231020000_published_only_functions.sql`، وهو موجود عندي بنفس الرقم. **الترتيب المعلن: #92/#93 يتدمجوا قبل أو مع #91 اللي بيحيل عليهم.**
   **و`20261231010200_posting_key_purchase_discount.sql` مش اعتماد: ده إحالة مكسورة في #91.** الملف **مش عندي** (ترحيلي للقيد هو `20261231030000`) و**مش موجود في #91 نفسه**. يعني إحالة على ملف مش موجود في أي مكان، والمسؤول عنها مالك #91 مش أنا.
5. **٣٩ مقابل ٤٠: اتحل، ومش في ترحيلي.** الحزمة الأولى عندي **39** بثلاث عدّات مستقلة (عناوين الكتل · مرات `CREATE OR REPLACE FUNCTION` · المفاتيح الفريدة). الـ**40** في **التصدير**: قسم B فيه 40 تعريف، والزيادة `save_user_limits(uuid,jsonb)` عند السطر 2119، والترويسة بتقول 39 فمجموعها 82 بدل 83. **الرقم الغلط في ترويسة التصدير، مش في الترحيل.**
6. **المنح ممكن تتغير بعد التوليد:** الـrollback بيرجّع الكتالوج اللي اتقرأ وقت التوليد؛ لو البناء اتغير بعده، الـrollback بقى قديم.
7. **مش كل التوقيعات متحققة:** 83 من 345.

## ١١ب) خطة تجديد جسم `_money_impl_*` (جاهزة، مستنية #96)

**الترتيب المعلن:** #96 الأول (إصلاح نطاق الشركة على الجسم المباشر في `main`) · بعده التجديد · بعده #92 يبقى أخضر.
**لو اتولّد قبل #96، الجسم هيرجع من غير إصلاح النطاق، والعيب يرجع بشكل تاني.**

**الرقم: أرضية محجوزة، مش أعلى رقم في شجرتي.**
`--version auto` = أعلى رقم في `supabase/migrations` + ساعة (بالتقويم، مش بالجمع)، **بشرط ألا يقل عن `--min-version`**، والأرضية الافتراضية **`20261231130000`**. الأداة **بترفض** أي رقم أقل من الأرضية، وبترفض لو الرقم المحسوب مش أعلى من أعلى رقم موجود. الملفات المؤقتة مش بتتكتب عند الرفض.

**ليه أرضية مش «أعلى رقم عندي»:** شجرتي مافيهاش الفروع التانية. `20261231060000` كان هيبقى تصادم مع #91 اللي أعاد الترقيم لـ`20261231060000`…`20261231060400`. والأرضية اترفعت لـ**`20261231130000`** فوق wave3 (اللي بيبدأ من `120000`).

**فحص التفرّد على الرقم اللي هيتستخدم فعلًا (`20261231130000`)، مش على الأرضية القديمة:**

| المرجع | أعلى رقم | فيه `20261231130000`؟ | أي ملف بادئته `2026123113`؟ |
|---|---|---|---|
| `origin/main` | `20261230100000` | 0 | 0 |
| `reconcile/on-main-77829e2e` (فرعي) | `20261231050000` | 0 | 0 |
| `parity/catalog-registration` | `20261231030000` | 0 | 0 |
| `fix/illness4-install-gaps` · `origin/…` | `20261229183000` · `20261229213000` | 0 | 0 |
| `merge/repair-into-main` · `origin/…` | `20261230104000` | 0 | 0 |
| `repair/behavior-and-tooling` · `step1/h01a-revert` | `20261230100000` · `20261230105000` | 0 | 0 |
| كل كائنات المستودع (`git rev-list --all --objects`) | — | **0** | **0** |

```bash
# لكل مرجع: عدّ الرقم بالكامل وعدّ البادئة
for ref in $(git for-each-ref --format='%(refname:short)' refs/heads refs/remotes); do
  git ls-tree -r --name-only "$ref" supabase/migrations | grep -c '20261231130000'
  git ls-tree -r --name-only "$ref" supabase/migrations | grep -c '2026123113'
done
git rev-list --all --objects | grep -c '2026123113'    # 0
```

**الأرضية والرقم الناتج حاجتين مختلفتين:** الأرضية حد أدنى، والرقم اللي هيتستخدم هو اللي بيتفحص. الرقم `20261231130000` مفحوص ومش مستخدم في أي مرجع عندي ولا في أي كائن.

**حد لازم يتقال:** الفروع `#91` · `#93` · `#96` · `wave3` **مش في نسختي**، فالتفرّد عليها **مش متحقق عندي**. الأرضية `20261231070000` مبنية على أرقام #91 اللي وصلتني (`060000`–`060400`) وعلى `016000` بتاع #96.
**و`wave3` بيبدأ من `120000`، فالأرضية اترفعت لـ`20261231130000` فوقه.**
**جواب فحص wave3 (من صاحبه، مش متحقق عندي):** ٥٨ ملف في الفرع وكل السطور المضافة في الـdiff ⇒ **صفر تطابق** مع `get_dashboard_overview` · `can_view_money` · `_money_impl_*`. وأعلى رقم عنده `20270101040000`، وهو بعد التجديد ومابيلمسش دوال المال، فالترتيب مش مؤثر. **فالتوليد من شجرة فيها #96 كفاية.**

**اختبار الأرضية ثابت:** `scripts/parity/tests/version_floor.sh` — بيتأكد من تلاتة: `auto` بيحترم الأرضية · رقم أقل منها `exit=1` وصفر ملفات · أرضية أعلى بتغلب. **مسجل في CI.**

**الأمر بالظبط:**
```bash
# 1) بناء الشجرة اللي فيها #96، بلا حزم المصالحة
bash scripts/deploy/build_local.sh nazra_post96 <مجلد ميجريشنات الشجرة بعد #96>

# 2) توليد ترحيل التجديد (الرقم بيتحسب من الشجرة)
python3 scripts/parity/build_money_impl_from_latest.py \
  --source-dsn nazra_post96 --current-dsn <بناء-فيه-حزم-المصالحة> \
  --version auto --outdir supabase/migrations

# 3) الإثبات: الاختبار لازم يبقى أخضر، والمنح صفر فرق
psql <بناء-بعد-التجديد> -v ON_ERROR_STOP=1 -f scripts/parity/tests/dashboard_quotations_count.sql
python3 scripts/parity/grants_diff.py --dsn <بناء-بعد-التجديد>
```

**المصدر:** `--source-dsn` = بناء نضيف من الشجرة **بعد** #96 (مش ملف بعينه). الأداة بتقرا `pg_get_functiondef` لأحدث تعريف مباشر لكل دالة من الـ8، وبتتخطى أي دالة لسه غلاف.
**المتوقع من التجديد:** دالة واحدة بس (`get_dashboard_overview`) — الباقي 7 لسه أغلقة في المصدر فمالهاش تعديل مباشر أحدث.

## ١٢) صفر كتابة على المنشورة

كل القياس على قواعد محلية مبنية من ملفات الميجريشنز: `nazra_p332` · `nazra_acl3` · `nazra_v3` · `nazra_full3` · `nazra_fixprobe`. **المنشورة اتقرت من تصدير محفوظ، مش من جلسة كتابة.**

## ملحق: جدول مصادر الأرقام

**كل الأرقام دي على رأس محلي `7fcbe7ca570a5750819779c6b23fc12f72bb8959`، مش مرفوع.** البناء `nazra_v5` = 337 ميجريشن · صفر فشل. المرجع `nazra_p332` = 332 ميجريشن.

| الرقم | معناه بالظبط | الأمر | المخرج حرفيًا |
|---|---|---|---|
| **83** | عدد **التوقيعات** في التصدير (مفتاح = `schema.name(types)`)، مش «دوال» بالسطح | `grep -c '^-- ===== ' docs/measurements/PUBLISHED_FUNCTIONS.sql` | `83` |
| **345** | كل التوقيعات في `public` و`private` في البناء (المقام الكامل) | `select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private') and p.prokind='f'` | `345` |
| **76 مطابق** | توقيعات في التصدير نصّها يساوي نص البناء بعد التطبيع | `python3 scripts/parity/reconcile_functions.py --export docs/measurements/PUBLISHED_FUNCTIONS.sql --dsn nazra_v5` | `identical after normalization: 76 / 83 · different: 7` |
| **7 استثناءات** | التوقيعات المختلفة، وكلها مكتوبة في بند ٢ | نفس الأمر | `auto_assign_default_tenant()` · `backup_health(integer)` · `get_dashboard_overview()` · `handle_new_user()` · `posting_map_health(uuid)` · `private.can_view_money(text)` · `save_role_section_permissions(uuid,jsonb)` |
| **0 اختلاف في ACL** | كل توقيع من الـ83 مجموعة أدواره اللي عندها EXECUTE تساوي المنشورة | `python3 scripts/parity/grants_diff.py --dsn nazra_v5` | `ACL مطابق: 83` · `ACL مختلف: 0` · `ناقصة من البناء: 0` |
| **835** | إجمالي منح EXECUTE على دوال `public` و`private` في البناء (مقام المنح، مش مقارَن كله) | `select count(*) from information_schema.routine_privileges where routine_schema in ('public','private')` | `835` |
| **39/39** | الحزمة الأولى: 39 توقيع في الميجريشن، 39 في الـrollback | `python3 scripts/parity/check_pairs.py` | `OK 20261231010000…: ميجريشن=39 · rollback=39 · ناقص=0 · زايد=0` |
| **36/36** | الحزمة التانية (بعد استثناء `posting_map_health`) | نفس الأمر | `OK 20261231020000…: ميجريشن=36 · rollback=36 · ناقص=0 · زايد=0` |
| **83/83** | حزمة منح EXECUTE: 83 توقيع في الميجريشن، 83 في الـrollback | نفس الأمر | `OK 20261231050000…: ميجريشن=83 · rollback=83 · ناقص=0 · زايد=0` |
| **1/1** | حزمة `posting_map_health`: دالة واحدة | نفس الأمر | `OK 20261231040000…: ميجريشن=1 · rollback=1 · ناقص=0 · زايد=0` |
| **5917** | طول `pg_get_functiondef` للوحة على `main` (الجسم المباشر، بلا بوابة) | `select length(pg_get_functiondef('public.get_dashboard_overview()'::regprocedure))` على `nazra_p332` | `5917` |
| **2576** | نفس الطول على بناء الحزم (الغلاف بعد قايمة السماح) | نفس الأمر على `nazra_v5` | `2576` |
| **position=0** | `can_view_money` مش موجودة في جسم اللوحة على `main` | `select position('can_view_money' in pg_get_functiondef('public.get_dashboard_overview()'::regprocedure))` على `nazra_p332` | `0` |
| **position=455** | موجودة في بناء الحزم | نفس الأمر على `nazra_v5` | `455` |

**في كل العدّادات الأربعة، «ناقص» و«زايد» لازم يكونوا صفر** — يعني كل توقيع في الميجريشن له مقابل في الـrollback والعكس. الأرقام الأربعة نفسها هي عدد التوقيعات في كل ملف، مش عدد مطابقات.
