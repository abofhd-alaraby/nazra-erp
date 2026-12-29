# الحزم المعلّقة — ٢٠٢٦-١٢-٢٨

**الفرع مش نهائي:** ٧ ملفات تانية عند وكيل السلامة فيها نفس سنتاكس `\set`/`BEGIN`، وهتدخل هنا لما تتصحح.

**الحالة للكل: معلّقة — مش متنفّذة.** الكوميت مش تنفيذ: مفيش `DDL` ولا كتابة اتنفّذت على المنشورة.

كل ملف SQL في الفرع ده بيبدأ بهيدر `PENDING PARTNER REVIEW — DO NOT APPLY TO PRODUCTION`،
والهيدر **بيغيّر البايتات** — فالبصمة المكومَّتة مش هي البصمة المستلمة. العمودين الاتنين تحت:
الأول هو اللي اتطابق مع المانيفست عند الاستلام، والتاني هو اللي في الريبو دلوقتي.

| # | الحزمة (كوميت) | الملف في الريبو | sha256 المستلم | sha256 المكومَّت | الحكم | التصريح |
|---|---|---|---|---|---|---|
| 1 | tenant appearance draft versions (v1 of 15) | `supabase/migrations/20261226140000_tenant_appearance_draft_versions.sql` | `6bf662ea23b23adb4e97b2a1c1f3e03082e615aa51a91e8208a37b8da1044994` | `e8f6afa981c3f852fda2c375a7b672bdf97dfb073c37fdcd7d8579ab5fbcfeb4` | ينزل | — |
| 2 | h10 payment posted functions | `supabase/migrations/20261228200000_h10_payment_posted_functions.sql` | `e2248cf37832635e06ade5b188a9a1b06f7a8f0f7306683a317d55a2f984f784` | `e938c65ba8fb12fb06cd9a28bb74d3f0301003c4a976fb0b08d552424a042fb8` | ينزل | اتحقق |
| 3 | payment counter lock order (needs h10 first) | `supabase/migrations/20261229040000_payment_counter_lock_order.sql` | `a60baecb2e332a09bcfb54d7ec3957e1844f75810637c16841018edc2a7aded0` | `20e1284a78bed58df8a4c0a582e98ac876211a321f3e54974aca41ff60a9a9d0` | ينزل | — |
| 4 | h17 payment path dependencies | `supabase/migrations/20261228210000_h17_payment_path_dependencies.sql` | `c26ea2380773f8e5b0970fb119521ae0d4c36cc48d2c826fc46bdfce75179746` | `311192a7dce8cbf7a26495a6f9dcf77d1c79ab10e4c75fdf3a797a81486f6412` | بلا حكم | — |
| 5 | h17 payment path dependencies | `supabase/rollbacks/20261228210000_h17_payment_path_dependencies_rollback.sql` | `889522e9dea636a03c21e9fdc2a8e0e7023791a13bf566177d59595f3f3e6249` | `76708bd2364313bbc2098d8b387557168d029e0b964ac644a304a81302991388` | بلا حكم | — |
| 6 | merge customers fix | `supabase/migrations/20261229041000_merge_customers_fix.sql` | `2901c6aaf05637a5a4df29eda2a2820dc79583bb83617434c876da01ba3f07fe` | `bd09553d13e5b26a03919d2095b395fdea09e3e672e3a151ae1e75929adab636` | ينزل | — |
| 7 | merge customers fix | `supabase/rollbacks/20261229041000_merge_customers_fix_rollback.sql` | `45c72c9dfffac4afdb63f7713928f9b47fba2426886e7c3aec2a1c44764b0b8a` | `cd01b786b3c1784b117aead629be007b954e1b30e269ad1be9d11ffdfaba4170` | ينزل | — |
| 8 | h07-b1 posting atomic | `supabase/migrations/20261228235900_h07_b1_posting_atomic.sql` | `4d99c919ede7b5b87683af7cbc86f6fc6bba2d85ca0b634b7225de8cd9b2d3a2` | `baf2341ced94ee1e722eedc6eecbf9857d563652ff1487db85980d4b26d5845a` | ينزل | — |
| 9 | h07-b1 posting atomic | `supabase/rollbacks/20261228235900_h07_b1_posting_atomic_rollback.sql` | `4b8998cc1f0f3707b6c82bd7ccdb9d8b6f0e17b64c817adb7fef61f9e1e26672` | `30af930a20e8e63b6ffc69d4b06c2129ca30875d3e9417f384726e2b5d093854` | ينزل | — |
| 10 | l20 fix | `supabase/migrations/20261229042000_l20_fix.sql` | `58da6beb6cc53db009e4324834b4a2d9d72837f4a705130e02cd971b568d75b4` | `1babdabeaff2267e279bf79c4356f26155d13fa0d4233b5ca97990a769751b80` | ينزل | اتحقق |
| 11 | the three database checks (verification, not a migration) | `supabase/verification/20261228230000_ci_checks.sql` | `441e4e796cf5e89c78285a17cce813216b7c818ae377e6d41354ecab40b4df4a` | `b01162f75ae48c0f6c9ee88b39169025b3b4138764e9d699b1785fe85533080a` | ينزل | — |
| 12 | post manual journal | `supabase/migrations/20261229030000_post_manual_journal.sql` | `a2a797c79e17f4bc527406f47ce3f823344331fcf3c6810745b90f6b8fdeda00` | `f66961addedf55d502e3b628186a75c044b6f234f9320601b3c7d6095c81df77` | ينزل | — |
| 13 | post manual journal | `supabase/rollbacks/20261229030000_post_manual_journal_rollback.sql` | `e1edba3506dc6af5af5767822ea1cca523b9dea953aa6e4b20c8d48aa69d56ff` | `b7492e4cac4b5df87d1041edb22d219104a3ddc4fd440b34e069f686ba5cbab3` | ينزل | — |
| 14 | search_path harden - always last | `supabase/migrations/20261229043000_search_path_harden.sql` | `374cfd91e74f215281fbeff235a3710d8ea077437dcc0d86842442c8ed786140` | `c06b17a5035392b30e3ee89e586a767362f6608fb9863bbbdda527235bf34d81` | ينزل | — |
| 15 | search_path harden - always last | `supabase/rollbacks/20261229043000_search_path_harden_rollback.sql` | `743a38b5c2fe27297b6e008449f9b1ed1ec5f04edfa811797622bc285ea132ab` | `cedc3ad7d3a5e6ad9c4a7083dcc24c00ce02db29af5ed0b4520eef70ec2246a8` | ينزل | — |
| 16 | search_path harden - always last | `supabase/verification/20261229043000_search_path_harden_fingerprints.txt` | `1fe1ce621dcaf04a95e6b185735af978282c7d1668388f3c7ab59c0f11a64a73` | `1fe1ce621dcaf04a95e6b185735af978282c7d1668388f3c7ab59c0f11a64a73` | ينزل | — |
| 17 | h18 audit and expense guards (v3) | `supabase/migrations/20261228220000_h18_audit_and_expense_guards.sql` | `e2784a4b165b3d6547a6fa69a19353e1270b41a64e0a883f8a39fa1156a9c1b9` (md5 `09d32952dc737f5df055dba9da86f9fc`) | `957a6f2662ac58708c155fdf6e468a679c5183e77d3a70f7d3f463a9b2b0fdd7` | ينزل بعد تصريح | عدّت على الهارنس |

## الترتيب — مش اختيار

· `search_path_harden` **الآخر دايمًا**: `ALTER FUNCTION … SET search_path` بيتخزن في `proconfig`،
  وأي `CREATE OR REPLACE` بعده بلا `SET search_path` بيمسحه. عشان كده `20261229043000` هو أعلى بادئة في الفرع.
· `payment_counter_lock_order` بعد `h10` (`20261228200000` ← `20261229040000`).
· `merge_customers_fix` و`l20_fix` بعد `l21` (`20261228230000`) — والاتنين ليهم بادئة أحدث منه.
· `h07_b1_posting_atomic` على `20261228235900` زي ما اتطلب.
| 18 | platform revenue currency v3 | `supabase/migrations/20261228203000_h16_platform_stats_currency.sql` | `d1e18d1046dce1e93792232e47325754abec3304b4440d278ace6e7b8137057b` (md5 `779f36e412b64ebccc18ad91d9248db7`) | `720fd2eb7964b53398333bce45411075c8df1cb344e9e30d92253d6947ef1853` | ينزل بعد تصريح | اتحقق |
| 19 | platform revenue currency v3 — rollback | `supabase/rollbacks/20261228203000_h16_platform_stats_currency_rollback.sql` | `c06fa96bff566148f6573a3f1934ad3c91871bde2aab8e343a427a26f29e802c` (md5 `8f82fb683c1131d575ee3c943c08ce13`) | `70b4bda0eba968086b6118a4ede1ba74737619d1673d0ea5f3c477f4bdb8bc2a` | — | — |

## ملاحظة على `platform-revenue-currency-v3`

· الحارس بيقرا `proconfig` ويتحقق من **الترتيب** `'%public, pg_temp%'`، مش مجرد وجود `pg_temp` —
  لأن `(pg_temp, public)` أخطر من غيابها: المخطط المؤقت بيتفحص الأول، فالخطف ممكن برضه.
· `monthly_revenue` القديم لسه بيرجع **مجموع مختلط**، والواجهة بتقرأ المفتاح الجديد. ده مقصود
  ومكتوب في الهيدر: التغيير الكاسر مؤجل.

## ملاحظة على `l20_fix` — الأربعة الأغلفة

`l20_fix` بتأهّل ٢٠ دالة، بس **٤ منهم مش دوال حقيقية**: `get_customer_financial_summary` ·
`get_customer_health_score` · `get_customer_chart_data` · `get_customer_aging` عندهم **صفر مراجع
مؤهّلة على `main`** لأن الجسم بقى غلافًا بينادي `_money_impl_*`. الحزمة بتأهّل الأغلفة، والسطح
الحقيقي في `_money_impl_*` (مقفولين بصلاحية، ومقيسين).

يعني الحزمة دي **بتأهّل ١٦ دالة فعليًا و٤ أغلفة**. الرقم ده يتقال في التسليم، مش يتساب يتفهم من الأسماء.

## اللي **مش** في الفرع، وليه

| الحزمة | السبب |
|---|---|
| ~~`h18_audit_and_expense_guards` v2~~ | **مش في الفرع.** v2 فشل على الهارنس (بيشترط إن الـ١٨ كلهم `SECURITY DEFINER` و١١ منهم مش كذلك)، وبصمته اللي وصلتني `09d46f7f…` مش اللي في المانيفست `a64a9b6b…`. **اتبدل بـv3** فوق |
| `20261228230000_l21_qualify_table_refs` | **مش محتاجة تتولّد — `l20_fix` هي هي.** `l20` اتولّدت بدون `merge_customers_atomic` من `main@882e9c5e`: ٢٠ دالة و٢٠ حارس خط أساس. `l21` (٢١ دالة، فيها النسخة القديمة) **متتكومتش خالص** |
| ~~`platform-revenue-currency-v3`~~ | **وصلت واتكومتت** (صف ١٨ و١٩). الـUI بتاعها (`PlatformBillingPage` · `PlatformDashboard`) في فرعها الأصلي `fix/platform-revenue-currency`، مش هنا |
| `branch-fix-currency-hardcoded-in-source.diff` · `branch-fix-currency-format-5-files.diff` | وصلوا وبصمتهم مطابقة، بس دول **باتشات فروع أمامية** مش ملفات في الريبو. مكانهم فرعين، مش كوميت هنا |

## ملاحظة على `ci_checks`

المانيفست كان بيقول `supabase/migrations/`، والصح `supabase/verification/`: الملف تلات `select` بترجّع
صفوف لما فيه عيب، مفيش فيه `DDL`. لو دخل `migrations/` هيتنفّذ مع كل `db reset` ويفشل البناء على أي
قاعدة فيها صفوف شجرة بلا مستأجر — وده بالظبط اللي بيقيسه. و`20261228230000` مستخدم مرتين في المانيفست
(`l21` و`ci_checks`)، وده كان هيخلي ترتيبهم غير محدد لو الاتنين دخلوا `migrations/`.

## ملاحظات مش من الحزم — للفرع التالي

- **`supabase/functions/process-payment/index.ts:14`** — نوع TypeScript بيسمّي قيمتين **مش موجودتين** في
  `public.payment_method` (`credit_card` · `check`) وبيسيب تلاتة **موجودة** (`credit` · `installment` ·
  `advance_payment`). الـenum في `20251224113132_…sql:6` فيه الخمسة الصح، والقاعدة هي اللي بتفرض العقد،
  والدالة مش بتفحص وقت التشغيل أصلًا. يعني **كذبة نوع بتكسر الـ`typecheck` لأي كود بيبعت `credit` أو
  `installment`، ومش بتكسر التشغيل**. تتصحح في فرع لوحدها، مش مع حزم أمنية.
