# مصالحة انحراف الدوال: التقرير

## ٠) المرجع: الأساس، الشجرة، وبصمة كل ملف

| البند | القيمة |
|---|---|
| الأساس | `77829e2e` (main) |
| ميجريشنات الأساس | **332** |
| الفرع | `reconcile/on-main-77829e2e` |
| ميجريشنات الفرع بعد الحزم الخمسة | **337** |
| تصدير المنشورة | `docs/measurements/PUBLISHED_FUNCTIONS.sql` · 83 مفتاح |

**أوامر العد:**
```bash
git ls-tree -r --name-only 77829e2e supabase/migrations | grep -c '\.sql$'   # 332
ls supabase/migrations/*.sql | wc -l                                          # 337
grep -c '^-- ===== ' docs/measurements/PUBLISHED_FUNCTIONS.sql                # 83
```

**بصمات الملفات المقيسة** (sha256). **قاعدة الاستخدام:** لو بصمة أي ملف عندك مختلفة عن اللي هنا، الأرقام اللي تحت مش بتخص الشجرة اللي عندك.

| الملف | sha256 |
|---|---|
| `supabase/migrations/20261231010000_functions_reconcile_published.sql` | `126bf3a6a0c89695738e7d8f9b7a3cf06044888d0fb2fd61d04897b929600c8e` |
| `supabase/migrations/20261231020000_published_only_functions.sql` | `502e3f634345ec3ddf462b25db9b33aef0ffa0746407083cef7fdf2ea29b05e4` |
| `supabase/migrations/20261231030000_posting_account_map_purchase_discount.sql` | `8b6befb319bc6a15229bc80ecdcb6f68d81ffc603eb7e35851f99245537b9911` |
| `supabase/migrations/20261231040000_function_execute_grants_match_published.sql` | `fe78bc50c1b06a200a04727db005491df38dabb7250a8d8b6a670f7bbae43ea6` |
| `supabase/migrations/20261231050000_posting_map_health_final_state.sql` | `d3cd6e4dc68d9908ea935200d7d9f68403d73722dcaacb04290be4ff1dbf8564` |
| `supabase/rollbacks/20261231010000_functions_reconcile_published_rollback.sql` | `76f13f9d1b60579edd2e1924c71345ef6f7a2e3ac5f20c9fb07e3038109adce3` |
| `supabase/rollbacks/20261231020000_published_only_functions_rollback.sql` | `032ab118c5b696af73b84ef2219b6212baca4584cc3c7b5a026e0197548e698d` |
| `supabase/rollbacks/20261231030000_posting_account_map_purchase_discount_rollback.sql` | `309780333f583b33bd78bf29a2ee53cd72a41ba9afaf4a42d3be1cbd8b1d0daa` |
| `supabase/rollbacks/20261231040000_function_execute_grants_match_published_rollback.sql` | `c70e46f3813fae028ad41918ef81326c8a6ce0607ec3350c86d4b02a4d005e1a` |
| `supabase/rollbacks/20261231050000_posting_map_health_final_state_rollback.sql` | `72b02ef225162a86b31bd36efdb307f9f25f2a86e26d0e382b3ab3e7f184e4cf` |
| `scripts/parity/reconcile_functions.py` | `1a78ed3665fcae0fc6e839bde9c66930a00f99090d29124f3a64d2462d7d1851` |
| `scripts/parity/build_reconciliation.py` | `923e320b923c64f2c6b75c8523422d729a1e426f0fca7f3b9bac4d05c9265cf5` |
| `scripts/parity/build_published_only.py` | `041f7056825eb116084f0899890014dcef60250e53928ac6d1d51b612980ce82` |
| `scripts/parity/build_grants_reconcile.py` | `3941b3fbb20233bda588fb5b7799d45cafb1d3ac55cdc852cc8bcb51ea026816` |
| `scripts/parity/build_posting_map_health_final.py` | `d6bff6dde8d23e053f36ed9c5f37a5c32bd3fdc7adcfcea567d5b27015abc0ef` |
| `scripts/parity/grants_diff.py` | `6a7465ab58fb30e6db7e1fb275a4d0b6b5a4079da942f7c0653925f3fde23962` |
| `docs/measurements/PUBLISHED_FUNCTIONS.sql` | `2b3ad34a893d194c0a7f7915638e8853b621ae8c777cfff2384aa16e30e8f803` |

## ١) الرقم

**القياس على:** بناء `nazra_full3` = الأساس `77829e2e` + الحزم الخمسة = **337 ميجريشن · 337 نجح · صفر فشل**.

| البند | العدد |
|---|---|
| دوال في تصدير المنشورة | 83 |
| **مطابقة للمنشورة بعد التطبيع** | **77** |
| **مختلفة، وكلها استثناءات مكتوبة** | **6** |
| ناقصة من البناء | **0** |

**الأمر اللي بيعيد الرقم:**
```bash
python3 scripts/parity/reconcile_functions.py \
  --export docs/measurements/PUBLISHED_FUNCTIONS.sql --dsn nazra_full3
# identical after normalization: 77 / 83 · different: 6
```

**التفكيك، ومجموعه 83:** 2 متطابقة أصلًا في `main` · 31 كتبتها الحزمة الأولى بنص المنشورة · 8 دوال `_money_impl_*` · 36 من 37 في الحزمة التانية بنص المنشورة · 5 استثناءات `main` · 1 استثناء جديد (`posting_map_health`، بند ٣ تحت).
**2 + 31 + 8 + 36 = 77 مطابق · 5 + 1 = 6 مختلف · 77 + 6 = 83.**

**التطبيع المعلن:** `norm()` في `reconcile_functions.py` بيوحّد المسافات، وبيعتبر `::public.X` و`::X` نفس النوع، و`extensions.mv_ar_aging` و`mv_ar_aging` نفس النوع. **3 دوال من الـ77 مطابقة بعد التطبيع بس** (`_payment_row_and_journal` · `ensure_logistics_posting_accounts` · `save_invoice_with_items`).

## ٢) الاستثناءات الستة

| الدالة | النسخة اللي كسبت | السبب |
|---|---|---|
| `private.can_view_money(text)` | `main` | المنشورة بتتجاوز المدير بلا شرط `tenant_id` |
| `save_role_section_permissions(uuid,jsonb)` | `main` | `main` بيرفض الأقسام خارج الـ18 وبيرفض `INVALID_CHANGES` |
| `backup_health(integer)` | `main` | `main` بيقصرها على `is_platform_admin` |
| `auto_assign_default_tenant()` | `main` | المنشورة بتعمل شركة تلقائيًا عند التسجيل |
| `handle_new_user()` | `main` | نفس السبب، وبيمنع `provision_tenant` |
| `posting_map_health(uuid)` | **نص المنشورة + مفتاح واحد** | بوابة القيم كانت بـ14 والحالة النهائية 15 (بند ٣) |

## ٣) اعتراض المراجع رقم ٣: بوابة القيم المسموحة مربوطة بالحالة النهائية

**العيب:** `posting_map_health` (نص المنشورة) بتعرّف 14 مفتاح في `expected`. الميجريشن `20261231030000` بيوسّع قيد `posting_account_map_key_chk` لـ15 (`PURCHASE_DISCOUNT`)، و`private.provision_tenant_core` بيزرع 15. يعني المفتاح الخمستاشر بيتزرع وبيبقى برّه أي فحص.

**الإصلاح:** `20261231050000_posting_map_health_final_state.sql` · نص المنشورة بالحرف + `('PURCHASE_DISCOUNT','revenue')` بس. نوع الحساب مأخوذ من `20260506052159_dc3c82bf-f73d-456c-9fbd-24c3ff121460.sql:22`. **انحراف معلن، مش صامت.**

**القياس (نفس الـ`insert` على القاعدتين، الفرق الوحيد وجود `20261231050000`):**
```sql
insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
select 'a0000000-0000-0000-0000-000000000001','PURCHASE_DISCOUNT',
       (select id from public.chart_of_accounts
         where tenant_id='a0000000-0000-0000-0000-000000000001' order by code limit 1),'probe'
on conflict (tenant_id, posting_key) do update set account_id = excluded.account_id;

select problem, posting_key from public.posting_map_health('a0000000-0000-0000-0000-000000000001')
 where posting_key = 'PURCHASE_DISCOUNT';
```

| القاعدة | النتيجة |
|---|---|
| `nazra_acl2` (335، بلا `20261231050000`) | **صفر صفوف** · المفتاح مش موجود أصلًا في `expected` |
| `nazra_full3` (337، مع `20261231050000`) | **`INELIGIBLE_ACCOUNT \| PURCHASE_DISCOUNT \| asset`** |

**يعني قبل الإصلاح: مفتاح مدفون على حساب غلط وبيعدي بلا اعتراض. بعد الإصلاح: بيتقال.**

## ٤) اعتراض المراجع رقم ١ (منح التنفيذ): ثلاث حالات، والرجوع بيرجّع الحالة اللي قبله

**السؤال اللي اتسأل:** الرجوع بيرجّع «الحالة اللي كانت قبل الميجريشن» ولا «حالة المنشورة»؟
**الجواب المقيس:** بيرجّع **الحالة اللي كانت قبل الميجريشن**، وده بند ٤ من الدليل: الفرق بيرجع 49، مش صفر.

**القياس على قاعدة واحدة، `nazra_acl2` = 335 ميجريشن (الأساس + الحزم 1·2·3):**

| الحالة | ACL مختلف من 83 | الأمر |
|---|---|---|
| **قبل** تطبيق `20261231040000` | **49** | `python3 scripts/parity/grants_diff.py --dsn nazra_acl2` |
| **بعد** التطبيق | **0** | نفس الأمر |
| **بعد** الرجوع | **49** | نفس الأمر |

**والدليل الأقوى، مقارنة نصية للكتالوج كله قبل التطبيق وبعد الرجوع** (345 توقيع في `public` و`private`، لكل واحد `proacl`):

```sql
set search_path to public;
select p.oid::regprocedure::text || ' :: ' || coalesce(array_to_string(p.proacl,'|'),'DEFAULT')
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname in ('public','private') order by 1;
```
| المقارنة | أسطر مختلفة |
|---|---|
| لقطة قبل التطبيق مقابل لقطة بعد الرجوع | **0** |

**اتجاه الـ49:** البناء كان بيمنح `authenticated` و/أو `service_role` على دوال المنشورة مامنحاهمش، يعني **صلاحية أوسع من المرجع**. الميجريشن `20261231040000` بياخد كل توقيع لـACL المنشورة بالحرف: 83 توقيع · 330 سطر · `revoke all` من `public, anon, authenticated, service_role` وبعدها `grant execute` للأدوار اللي في المنشورة بس.

**عيب اتكشف في الرجوع الأول واتصلح:** 3 توقيعات فيها `timestamp with time zone` كان مولّد الرجوع بيبني مفتاحها بلا مسافات (`timestampwithtimezone`)، فمش لاقي لها صف، فبيرجّعها `PUBLIC` بدل الأدوار الأصلية، يعني **أوسع من الحالة الأصلية**. اتصلح في `build_grants_reconcile.py` (`nk()`)، والمولّد بقى **يرفض التوليد** لو أي توقيع مالوش صف في كتالوج البناء بدل ما يفترض `DEFAULT`. الدليل فوق: 0 سطر اختلاف.

## ٥) اعتراض المراجع رقم ٤: الحراس بالتوقيع الكامل مش بالاسم

| الملف | الحارس |
|---|---|
| rollback 1 | `to_regprocedure('public._money_impl_get_customer_stats()') is null` |
| rollback 2 | `to_regprocedure('public._assert_cash_register(uuid, uuid)') is null` |
| rollback 4 | `to_regprocedure('private.can_view_money(text)') is null` |
| rollback 5 | `to_regprocedure('public.posting_map_health(uuid)') is null` |
| rollback 3 | نص القيد لازم يحتوي `PURCHASE_DISCOUNT` (أثر التطبيق نفسه) |

**مفيش حارس بيدوّر على `proname` لوحده، ومفيش واحد بيعتمد على `migration_log`.**

## ٦) اعتراض المراجع رقم ٧ و٨: رقم واحد، وكل رقم مربوط بالشجرة اللي اتقاس عليها

**الرقم المتداول بقى واحد: 77 مطابق · 6 استثناءات · 83 إجمالي.** الجدول القديم (80/3) اتشال، لأنه كان مقيس على شجرة قبل نقل `handle_new_user` و`auto_assign_default_tenant` لنسخة `main`، وقبل `posting_map_health`.
**كل نتيجة في التقرير ده مربوطة بجدول البصمات في بند ٠.** أي بناء بيتسمى، وأي رقم جنبه الأمر.

## ٧) الرجوع الكامل: الخمسة بالعكس = بناء `main` بالحرف

**الإجراء:** بناء `nazra_full2` (337) ثم تنفيذ الـrollbacks بالترتيب العكسي 5 · 4 · 3 · 2 · 1، كل ملف بمعاملة واحدة و`ON_ERROR_STOP=1`.

| الفحص | النتيجة |
|---|---|
| الخمسة ملفات | **exit=0 · صفر `ERROR`** |
| بصمة `md5(pg_get_functiondef)` لكل توقيع في `public` و`private` مقابل بناء `main` (`nazra_p332`, 332 ميجريشن) | **300 دالة · 0 سطر اختلاف** |
| لقطة `proacl` كاملة، نفس المقارنة | **0 سطر اختلاف** |
| القيد بعد الرجوع | رجع 14 مفتاح (بلا `PURCHASE_DISCOUNT`) |
| دوال الحزمة التانية بعد الرجوع | `_assert_cash_register` = **0** (الـ37 اتشالوا) |

```bash
for v in 20261231050000_posting_map_health_final_state \
         20261231040000_function_execute_grants_match_published \
         20261231030000_posting_account_map_purchase_discount \
         20261231020000_published_only_functions \
         20261231010000_functions_reconcile_published; do
  psql -X -q -v ON_ERROR_STOP=1 -d nazra_full2 -f supabase/rollbacks/${v}_rollback.sql
done
```

## ٨) اعتراض المراجع رقم ٩: الحد على دوال الفلوس

**اللي اتقاس بالظبط، ومربوط بالتعريف اللي اتقاس عليه.** القياس اتعمل مرتين، على قاعدتين **مالهمش فرق غير تعريف `private.can_view_money`** (`nazra_cvm_pub` = نسخة من `nazra_fin3` ثم `CREATE OR REPLACE` بتعريف المنشورة). بصمة التعريفين:

| القاعدة | تعريف `private.can_view_money(text)` | md5 |
|---|---|---|
| `nazra_fin3` | نسخة `main` | `05858e7d67c992b0666d6fe69a41731c` |
| `nazra_cvm_pub` | نص المنشورة | `65bbc9abee6c2aacc3e69f316ee84d02` |

**البيانات واحدة في القاعدتين:** شركة `a0000000-…-0001`، وشركة تانية `b0000000-…-0002`، والمستخدم X (`c0000000-…-0001`) أدمن في الشركة التانية وعضو في الأولى، والمستخدم Y (`c0000000-…-0002`) أدمن في شركته.

**النداء:** `set request.jwt.claims = '{"sub":"<user>","role":"authenticated"}'` ثم `select * from public.get_monthly_sales_decline();` (الدالة بتستدعي البوابة في سطرها الرابع).

| القاعدة (التعريف) | X (أدمن في شركة تانية) | Y (أدمن في شركته) |
|---|---|---|
| `nazra_fin3` (`main`) | **يرمي `M-01: مفيش دور للمستخدم في الشركة الحالية`** | بيرجّع |
| `nazra_cvm_pub` (المنشورة) | **بيرجّع، بلا اعتراض** | بيرجّع |

**يعني الفرق الأمني مقيس سلوكيًا على التعريفين، كل واحد على قاعدته، مش مستنتج من قراءة.**

**تصحيح لكلام قديم في التقرير ده:** القياس السابق كان مكتوب إنه اتعمل عبر `get_dashboard_overview()`. ده غلط. **`get_dashboard_overview` مابتنادي البوابة أصلًا**؛ الدوال اللي بتناديها في البناء: `get_customer_aging` · `get_customer_chart_data` · `get_customer_financial_summary` · `get_customer_health_score` · `get_customer_statement` · `get_monthly_sales_decline` · `get_unpaid_invoices_summary` · `private.nazra_money_gate_assert()`. القياس فوق اتعمل على `get_monthly_sales_decline` لأنه بلا بارامترات.

```sql
-- الدوال اللي بتنادي البوابة في البناء
select n.nspname||'.'||p.proname||'('||oidvectortypes(p.proargtypes)||')'
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname in ('public','private') and p.prokind = 'f'
  and pg_get_functiondef(p.oid) ilike '%can_view_money%'
  and p.proname <> 'can_view_money' order by 1;
```


**اللي ماتقاسش:** باقي الأدوار (owner · accountant · viewer · أي دور مخصص) · باقي الدوال الستة اللي بتنادي البوابة · سلوك اللوحة نفسها لكل مستخدم · **باقي الدوال التسعة المالية سلوكيًا** (اتقارنت **بصمة نص** بـmd5 على الطرفين، مش بتشغيل: `get_dashboard_overview` · `get_ar_aging_mv` · `get_customer_balance_at` · `get_customer_stats` · `get_supplier_aging` · `get_supplier_chart_data` · `get_supplier_financial_summary` · `get_supplier_health_score` · `get_supplier_statement`) · القاعدة المنشورة نفسها.

**حد عام:** كل ده على الـ83 دالة في التصدير. **منح الجداول والأعمدة والتسلسلات، وسياسات RLS، والدوال اللي برّه الـ83: برّه القياس ده بالكامل.** والكتالوج المنشور فيه دوال أكتر من الـ83.

## ٩) الحدود اللي لسه مفتوحة، ومصدر كل حد

### أ) التلاتة أسماء: **غير محسومين من الأدلة المحفوظة**

- **`approve_expense_atomic`:** مش في التصدير ولا في الشجرة. ظهر في مراسلة ٩ ديسمبر عن حزمة كانت **مقترحة** في ٨ ديسمبر، والبصمة اتفحصت وقتها، لكن **الملف نفسه مش محفوظ**. ده يوثق الاقتراح، مش وجود الدالة على المنشورة.
- **`post_manual_journal`:** مش في التصدير ولا الشجرة ولا السجل المحفوظ. **الوجود والغياب غير متحققين.**
- **`journal_totals_mismatch`:** **علاقة مش دالة**، وتصدير الدوال ما يحسمش كائن من نوع تاني. `nz_recompute_journal_totals` اسم دالة مختلفة، مش مرجع للكائن المطلوب.
- مفيش تصدير كتالوج مستقل محفوظ. **الخلاصة: التلاتة غير محسومين من الأدلة المحفوظة، ويحتاجون وصول للمنشورة.** والوصول محجوب على كلمة سر قديمة، فهو مسجل **كمانع مش كإجابة**.
- **المصدر:** إجابة الشريك من الأدلة المحفوظة بس، بلا قراءة جديدة على المنشورة وبلا تصدير كتالوج جديد.

### ب) قائمة إعداد الكاتب: ٩ أسماء، ٧ منهم مش في البذرة

- **نوع القياس:** مقارنة أسماء ساكنة على `434488bf`، من ملفين بس: ترحيل مطابقة الدوال المنشورة (الأسطر 139 · 247 · 330 · 1289 · 1363) وترحيل الدوال المنشورة فقط (الأسطر 457 · 710 · 1035 · 1191).
- **القايمة المقابلة:** بذرة جدول السماح في ترحيل ٤ ديسمبر على `77829e2e`: الإدراج عند السطر 53، والـ14 صف عند 54–67. الملف مطابق بايت ببايت على الرأس والأساس.
- **المطابقان بالاسم:** `cancel_credit_note` و`confirm_credit_note`. **السبعة الباقيين مش في البذرة.**
- **الحد:** الرقم **للتسع قيم المختلفة في الملفين بس**، مش جرد لكل كتّاب الحزمة أو المستودع، ومش دليل على السجل الحي الآن.

## ١٠) صفر كتابة على المنشورة

كل القياس على قواعد محلية مبنية من ملفات الميجريشنز: `nazra_p332` · `nazra_acl2` · `nazra_full2` · `nazra_full3`. **المنشورة اتقرت من تصدير محفوظ (`PUBLISHED_FUNCTIONS.sql`)، مش من جلسة كتابة.**
