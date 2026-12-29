# ترتيب التسليم — استيراد البيانات والحارس

**المبدأ: مش محتاجين الخطوات تنزل مع بعض. محتاجين كل خطوة تبقى آمنة لوحدها.**

**بصمة الحكم (إلزامية):** أي حكم على الحزمة بيتكتب مع **الكوميت اللي اتحكم عليه** ومع **رقم الرن** اللي طلعت منه الأرقام. رقم من غير كوميت هو حكم على نسخة مش موجودة. الحزمة دي اتحكم عليها مرة على `d76acd90` وهو كان **خمس كوميتات ورا الرأس**، وأرقام الملفات اتغيّرت بعده. القاعدة: البصمة بتتحدد بـ`git rev-parse HEAD` وقت التسليم، والأرقام بتتقرا من مخرج `verify_tenant_guard.sql` في الرن نفسه.

كل خطوة تحت ليها حالة آمنة لو اللي بعدها ما نزلش. مفيش خطوة بتفتح قدرة كتابة على أمل إن خطوة تانية هتلحقها.

| # | اللي ينزل | حالته لو اللي بعده ما نزلش | إيه اللي بيتغيّر في البيئة |
|---|---|---|---|
| ١ | حزمة `20261229120000_restore_contracts_and_tenant_guard.sql` | **مفيش مسار كتابة اتفتح.** المفتاح مش مزروع أصلًا ⇒ `restore_import_gate()` = false | **٩ أسماء · ١٠ توقيعات** (الستة + `fill_tenant_id` ×٢ + `tenant_guard_ops_role` + `restore_import_warnings`) + جدول `tenant_guard_config` + تريجر حارس على **كل جدول `public` فيه `tenant_id`** (العدد مقيس في `MEASURED_TENANT_TABLES`، مش مكتوب هنا) + صفر تغيير بيانات |
| ٢ | فحص البوابة `verify_tenant_guard.sql` — **مربوط بالـCI خلاص**: الـjob `verify-tenant-guard` في `.github/workflows/ci.yml` بينادي الملف على قاعدة مبنية من ترحيلات نفس الكوميت | لو الفحص ما اتشغّلش، الخطوة ٣ بتبقى بلا شبكة | فحص بيفشل بصوت عالي — **في كل push وكل PR** |
| ٣ | التحقق في البيئة المقصودة (تحت) — **كتابة داخل معاملة بترجع**: صفوف probe في `system_settings`، ودالة وتريجر مؤقتين على `audit_trail`، وكل حاجة بتترجع في آخر البلوك | لو شرط ناقص، المفتاح ما يتفتحش | **كتابة داخل معاملة بترجع** |
| ٤ | فتح المفتاح: `system_settings.restore_import.enabled = true` | المسار بيفضل مقفول | **أول لحظة يبقى فيها الاستيراد ممكن** |
| ٥ | الواجهة (الاسم «استيراد بيانات» + المعاينة) | المسار شغال والواجهة القديمة لسه باسم «استعادة» | تجربة المستخدم بس |

### إزاي الفحص بيتشغّل (الأمر بالحرف)

الملف فيه بلوكات `begin; … rollback;` جوّاه، فممنوع `--single-transaction` / `-1`:
```bash
# من جذر الريبو، على قاعدة فيها الميجريشن مطبَّق
set -o pipefail
psql "$DATABASE_URL" -X -q -v ON_ERROR_STOP=0 \
     -f supabase/tests/verify_tenant_guard.sql 2>&1 | tee /tmp/verify_tenant_guard.out
ok=$(grep -c 'RSLT ok' /tmp/verify_tenant_guard.out)
refused=$(grep -c 'RSLT fail' /tmp/verify_tenant_guard.out)
skips=$(grep -c 'RSLT skip' /tmp/verify_tenant_guard.out)
# سقف السكيب محسوب من الملف زي total — مش رقم مكتوب بالإيد
skip_ceiling=$(grep -c 'RSLT ski[p]' supabase/tests/verify_tenant_guard.sql)
# البيئة: الملف نفسه بيطبعها كرقم (env=0 سليمة · env=1 مش سليمة · مفيش سطر = غير مقيسة = فشل)
env=$(grep -o 'RSLT env=[0-9]*' /tmp/verify_tenant_guard.out | tail -1 | cut -d= -f2)
# وحزام تاني: أي خطأ خام مش موسوم RSLT fail (نظريًا مش بيحصل بعد عزل الفحوص)
raw=$(grep -E 'psql: error|ERROR:' /tmp/verify_tenant_guard.out | grep -vc 'RSLT fail' || true)
total=$(grep -c "RSLT o[k]" supabase/tests/verify_tenant_guard.sql)
echo "TOTAL_CHECKS=$total · SKIP_CEILING=$skip_ceiling · ok=$ok · fail=$refused · skips=$skips · env=${env:-unset} · raw=$raw"
[ "$total" -gt 0 ]    || { echo "NO_CHECKS: total=0 — الملف مفيهوش ولا فحص"; exit 1; }
[ "${env:-1}" -eq 0 ] || { echo "ENV_ERROR: env=${env:-unset} — البيئة مش سليمة، الفحص مش دليل"; exit 1; }
[ "$raw" -eq 0 ]      || { echo "RAW_ERRORS: $raw"; exit 1; }
[ "$refused" -eq 0 ]  || { echo "REFUSED: $refused حالة رفض مقصود"; exit 1; }
[ "$skips" -le "$skip_ceiling" ] || { echo "SKIP_OVER_LIMIT: $skips > $skip_ceiling"; exit 1; }
[ "$ok" -ge $((total - skips)) ] || { echo "FAIL: ok=$ok total=$total skips=$skips"; exit 1; }
```
- `ON_ERROR_STOP=0` مقصود: الفحص بيكمّل ويطلّع كل الفشل مش أول واحد. **ولما الحكم بيتنقل من كود الخروج لـ`grep`، الـ`grep` نفسه بيبقى الضابط — فلازم يتصمم كضابط.**
- **النتائج مهيكلة:** كل سطر نتيجة بيبدأ بـ`RSLT ok` · `RSLT fail` · `RSLT skip` — مطابقة على **وسم**، مش على نص حر. والانهيار البيئي (`psql: error` · أي `ERROR:` مش موسوم) بيتعدّ لوحده، فالتقرير بيفرّق بين **رفض مقصود** و**بيئة مكسورة**.
- **البيئة غير السليمة بتنزّل العدادات، واللي بيمسكها `env` مش `fail`:** قِسْتها على اتصال `default_transaction_read_only=on` → `RSLT env=1` والفحص نزل لـ`ok=10 fail=2` بدل ٢٦/٠. يعني `ok` و`fail` لوحدهم مش دليل على إن البيئة صح، والسطر اللي بيقول `env` هو اللي بيمسكها.
- **`env` بقى مطبوع من الملف، مش مستنتج:** آخر سطر `RSLT env=<n>` في المخرج هو الحكم (`0` سليمة · `1` مش سليمة). غياب السطر = غير مقيسة = فشل، لأن غياب القياس مش نجاح. **`ok >= total - skips` هو اللي بيمنع «صفر فحص = صفر فشل»** — و`psql` بيطبع أخطاءه القاتلة بحروف صغيرة (`psql: error: could not open file …` · `psql: error: connection … failed`)، فمن غير الشرط الإيجابي ده الاتنين بيدّوا أخضر.
- **حد أقصى للسكيب: محسوب من الملف، مش مكتوب.** الخمسة دول بالظبط اللي محتاجين دور أعلى (خط أساس العزل · ٣ · ٤ · ١٢-أ · ١٢-ب) — والحد القديم كان مكتوب «٤» والملف فيه ٥، يعني التشغيل بدور ضيق كان بيطلع `SKIP_OVER_LIMIT` على ملف سليم. بقى `skip_ceiling=$(grep -c 'RSLT ski[p]' …)` وبيتطبع في `SKIP_CEILING`. **من غير الحد ده، بيئة مفيهاش صلاحيات كانت هتسكّيب كل الحالات وتطلع خضراء بصفر فحص** — نفس «فحص بيعدّي وهو مش بيفحص». فوق الحد الأمر بيطلع `SKIP_OVER_LIMIT` وأحمر.
- **`total` بيتحسب من الملف، مش مكتوب:** `total=$(grep -c "RSLT o[k]" verify_tenant_guard.sql)` — العدد بيتطبع في الرن (`TOTAL_CHECKS`) ومش مكتوب هنا، عشان ما يفضلش ثابت لما الحالات تزيد (كل فحص مستقل بيطبع سطر `RSLT` واحد؛ والحالة ١٢ فحصين فبتطبع سطرين لو اتخطّت). الرانر بيطبع `TOTAL_CHECKS`، والشرط `ok >= total - skips` مع `bad = 0` و`env = 0`. **رقم مكتوب بالإيد بيفضل ثابت بعد ما الحالات تزيد، أو يستحيل يتحقق لما الحدود تختلف.** لو الحالات زادت، الرقم يزيد معاها. **رقم بيفضل ثابت بعد ما الحالات تزيد هو نفسه فحص بيعدّي وهو مش شغّال.**
- **شرط «جلسة مستقلة، ممنوع `-1`» مسؤولية الرانر، مش حارس SQL.** مفيش حاجة جوّه الملف تمنع حد من لفّه في معاملة خارجية؛ الـCI هو اللي بيفرضه (لما البند يتقفل).
- **الحد ده مقبول بشرط واحد:** الفحص لازم يتشغّل **بالدور اللي هينفّذ فعلًا** في البيئة المقصودة. سطر `ENV: db=… · user=… · server_addr=…` في أول مخرج الفحص بيثبت مين اللي شغّله — لو `user` مش دور التنفيذ الحقيقي، النتيجة مش دليل.

### خطوة ٣ بالتفصيل — قياس على المنشورة قبل فتح المفتاح
1. `select * from public.restore_import_readiness();` — العشر شروط كلهم `true`. أي `null` = **مقفول**.
2. **جذر ثقة البوابة:** سياسات RESTRICTIVE على `system_settings`:
   `select cmd, permissive, qual, with_check from pg_policies where schemaname='public' and tablename='system_settings';`
   لازم `INSERT` و`UPDATE` الاتنين `RESTRICTIVE` بشرط `tenant_id = get_current_tenant()`.
   **لو أي واحدة غايبة: المفتاح ما يتفتحش** — أي admin في أي شركة يقدر يزرع صف `tenant_id NULL` ويتحكم في البوابة.
3. `get_current_tenant()` على المنشورة بنفس سلوك الـbuild (ترجع NULL لغير المنتمي، مش استثناء).
4. `select count(*) from public.system_settings where setting_key='restore_import' and tenant_id is null;` = ٠ أو ١، مش أكتر.

**قاعدة الحارس:**
- `NULL → قيمة` مسموحة **لدور التشغيل بس**. التصريح **إيجابي**: عضوية في الدور اللي في `public.tenant_guard_config.ops_role` (افتراضي `nazra_guard_ops` — الترحيل نفسه بيعمله: `nologin nosuperuser nobypassrls nocreatedb nocreaterole noinherit`، و`postgres` عضو فيه عشان يشغّل التعبئة) — `pg_has_role(current_user, ops_role, 'MEMBER')`. غير كده: `TENANT_FILL_NOT_AUTHORIZED`. `service_role` مش عضو في `postgres`، و`SET ROLE` محتاج عضوية ⇒ مش قادر يزوّر التصريح (الثقب ده كان مقيس ومقفول).
- **المسار المسمّى:** `public.fill_tenant_id(_table regclass, _id uuid, _tenant uuid)` لصف واحد، و`fill_tenant_id(_table regclass, _tenant uuid)` لكل الصفوف بلا شركة (اللي بيستدعيه `fix_seed.sql`). `SECURITY DEFINER` مالكها `postgres`، `EXECUTE` مسحوب من `public`/`anon`/`authenticated`/`service_role`، وممنوح لـ`nazra_guard_ops` بس.
- **`UPDATE` مباشر من دور التشغيل مسموح** (مسار تشغيلي شرعي)، والاتنين بيتسجلوا في نفس المكان.
- لو دور التشغيل مش `postgres`: لازم يكون **مالك الجداول أو عنده `BYPASSRLS`** و**`INSERT` على `audit_trail`** — وإلا التعبئة بتعدّي على صفر صفوف من غير أي خطأ (RLS بيفلتر الصفوف قبل الحارس).
- حزام إضافي: لو `auth.uid()` مش فاضي (طلب جاي من التطبيق) التعبئة بتترفض بـ`TENANT_FILL_BY_APP_USER_BLOCKED` حتى من دور تشغيلي.
- **أي تغيير على صف مالك أصلًا مرفوض**: `قيمة → قيمة` و`قيمة → NULL`.
- `NULL → NULL` مسموحة (مفيش تغيير).
- السبب في السماح بالتعبئة: `supabase/repairs/fix_seed.sql` (البند ٣ في `supabase/repairs/README.md`) بيعبّي ٨ جداول — مسار شرعي لازم يفضل شغال. **النسخة الجديدة بديل لـ`supabase/repairs/fix_seed.sql` نفسه: بتستدعي `fill_tenant_id` بدل `UPDATE` مباشر، وهيدرها بيقول إنها محتاجة اتصال مالك. مفيش ملف اسمه `fix_seed_v2.sql` — النسخة ٢ هي `fix_seed.sql` نفسها بعد الاستبدال، في نفس المسار.**
- **كل تعبئة بتتسجل في `audit_trail`** — المكان الواحد اللي بيتسأل فيه «مين غيّر الصف ده؟»: `operation='UPDATE'`، `changed_fields={tenant_id}`، `before_value/after_value` فيهم `tenant_id`، و**`after_value.db_role = current_user`** (يعني `postgres` للتشغيل، و`service_role` لو الصلاحية اتغيّرت بكرة — السجل بيفرّقهم)، و`user_id = auth.uid()` (يعني **NULL** في تعبئة وظائف التشغيل — زي `track_changes` بالظبط؛ عدد صفوف `audit_trail` بـ`user_id NULL` بيتقاس في `MEASURED_AUDIT_ROWS`، مش مكتوب هنا).
- **ولو السجل فشل، التعبئة بتفشل.** الحارس مش بيعمل `exception` حول الكتابة.
- `record_id` = **مفتاح الصف مش محتواه**. ٩٦ جدول مفتاحهم `id uuid` ⇒ `record_id` = قيمة الصف نفسها. ٣ جداول بمفتاح مختلف (`invoice_events(event_id)` · `_backfill_20261205_sales_role(user_role_id)` · `document_counters(tenant_id, prefix, doc_year)`) ⇒ بصمة md5 من أعمدة المفتاح. جدول واحد بلا PK (`repair_metrics_snapshot`) ⇒ بصمة من المحتوى، **حد معروف**: بتتغيّر لو الصف نفسه اتغيّر.
- **`audit_trail.tenant_id` عليه FK لـ`tenants(id)` (مقيس)** ⇒ التعبئة بقت معتمدة على وجود صف الشركة. **الترتيب الإلزامي: الشركة الأول، التعبئة بعدها.**

**حدود النطاق:**
- الحارس على جداول `public` بس. `tenant_id` بره `public` موجود في schema `private` في **٥ جداول**: `fiscal_period_guard` · `fiscal_period_run_tenant` · `fiscal_period_seed_log` · `security_events` · `state_log` — **مش محمية بالحارس ده**، ولو اتحرّك فيها tenant_id مفيش منع.
- تريجرات التعبئة الموجودة (`set_tenant_id_default`) **تعبئة** مش **منع** — العدد بيتقاس في `MEASURED_FILL_TRIGGERS` مش بينكتب هنا. الحارس ده أول واحد من نوعه.
- مفتاح البوابة: `system_settings` فيه `id uuid NOT NULL` (مقيس ٢٠٢٦-١٢-٢٩)، لكن البوابة **مش بتعتمد عليه**: صف واحد بالظبط أو مقفول.

**الأرقام بقت من الرن، مش من الملف:** كل تشغيل للفحص بيطبع بلوك `MEASURED_*` (جداول `tenant_id` · تريجرات الحارس · تريجرات التعبئة · صفوف التدقيق · عضوية دور التطبيق · كاتبو `system_settings` · صفوف بلا شركة **مصنّفة**) والـCI بيحطهم في ملخص الـjob. اللي بيقرا التسليم بيشوف الرقم بعينه، ومش محتاج يثق في رقم مكتوب هنا.
- **الترتيب: الفحص بيتشغّل قبل ٠د.** لو ٠د (حارس الـDDL) متسطّب على القاعدة، `verify_tenant_guard.sql` **مش بيتشغّل**: بيطبع `RSLT fail FAIL_DDL_GUARD_INSTALLED` ويخرج بكود **٣**. مقيس على الحالتين: قاعدة فيها ٠د ⇒ سطر رفض واحد ومفيش فحص تاني اشتغل · قاعدة من غيره ⇒ `ok=35 fail=0 skip=0 env=0`.
- **بعد `٠د`: شغّل الفحص بـ`set role <دور التشغيل>`** — الجلوس بدور التشغيل هو الباب المصرّح اللي الحارس نفسه بيعترف بيه. **رفض بلا بديل مسدود، مش قرار.**
- **مسؤولية مقابلة:** **`٠د` مسؤولية إنها تنزل ومعاها نسخة محدّثة من الفحص ده.** وإلا الحارس بيفضل شغال بلا أي إثبات، **ومحدش هيلاحظ لأن الرفض شكله «صح»**.
- **الفحص بيزرع عينته والحارس شغال:** الخمس صفوف بلا شركة بتتزرع بالدور الحالي (المالك، `rolbypassrls`)، و`set_tenant_id_default` بتحط `get_current_tenant()` اللي بترجّع NULL لما `auth.uid()` NULL ⇒ صف بلا شركة **بلا تعطيل تريجر وبلا أمر تجاوز**. ولو البيئة فيها سياق مستخدم، الفحص بيرمي `FAIL_PROBE_NOT_ORPHAN` (مقيس: الصف بيتزرع و`tenant_id is null` = true على الكلاستر المحلي، والحارس شغال).
- **تغطية «الحزمة مش متركّبة» مسار رجوع، مش بلوك في الفحص:** `ROLLBACK_NOTHING_TO_DO` في `20261229120000_restore_contracts_and_tenant_guard_rollback.sql` (§٧) — بيتنفّذ على قاعدة متركّبش عليها حاجة فيطلع `ROLLBACK_NOTHING_TO_DO` بـrc=0 بدل ما يرمي `relation does not exist`. `verify_tenant_guard.sql` **مالوش** بلوك للحالة دي، لأنه بيتشغّل على قاعدة الحزمة متسطّبة عليها.
- **صفوف بلا شركة بتتطبع مصنّفة، مش مجموع واحد:** لكل جدول `(tenant:absent|notnull|nullable, rls:on|off, restrict:exact|other|none, policies:N)`. جدول بلا عمود شركة **مرجعي** ومش بيدخل في «ناقص»؛ جدول فيه عمود بيقبل NULL وRLS عليه = صفوف مستأجر ناقصة. جمع الاتنين في رقم واحد بيضلّل.

**حقائق مقيسة على المنشورة (قراءة فقط، ٢٠٢٦-١٢-٢٩ ١٠:٤٨) — ولازمة تتأكد من جديد على أي بيئة قبل فتح المفتاح:**
- `system_settings.relrowsecurity = t` · `relforcerowsecurity = f` — **RLS مفعّل**؛ والمالك (`postgres`) بيعدّي، وده مقصود.
- صلاحيات الكتابة على `system_settings`: `authenticated` · `postgres` · `service_role`. **`anon` معندهاش.**
- `zz_prevent_tenant_reassignment` على المنشورة: **٠** (الحزمة مش منزّلة) · `set_tenant_id_default`: **٨٧**.
- `audit_trail`: **٨٦١ صف `user_id NULL` من ٥٤٩٣** (كان ٨٥٨ من ٥٤٩٠ الساعة ٠٩:٥٠ — الرقم بيتحرك مع الوقت).
- `pg_has_role('service_role'|'authenticated'|'anon', 'postgres', 'MEMBER')` = **f · f · f** ⇒ الفصل قايم النهاردة.
- صفوف بلا شركة في جداول الاستيراد الثمانية: **٠** في كل جدول.
- الأمر: استعلام واحد على `pg_class`/`information_schema`/`pg_trigger`/`pg_proc` بجلسة `default_transaction_read_only=on`.

**حدود مكتوبة (مش مغطّاة):**
- **ربط البوابة بدالة الحافة:** البوابة متحقق منها **على مستوى الدوال** (`restore_table_contract` · `restore_reference_contract` بتناديها). الربط بدالة الحافة `restore-backup` (TypeScript) **متحقق بالقراءة مش بالتنفيذ** — والفحص مش بينادي دالة حافة. **اختباره بند في فرع الواجهة**، ومش مدّعى إنه مغطّى هنا.
- **إزالة `SECURITY DEFINER` من دالتي العقد** ليست شرط جاهزية. **بند مفتوح**، مرهون بتحقق بقاء صلاحية المستدعين الشرعيين بالضبط.
- **`fill_tenant_id` مش بتعبّي صف مفتاح البوابة** (`system_settings.restore_import`) — مستثنى جوّه الدالة، لأن تعبئته بتخلي البوابة تقرا صفر صف وتقفل بصمت، و`settings_single_row` بيفضل أخضر (صفر صف بيعدّي). الاستثناء في الدالة مش في `fix_seed`، فأي مسار تاني بيستدعيها آمن.
- **بصمة الكائنات:** `md5(signature ‖ proconfig ‖ prosecdef ‖ provolatile ‖ proisstrict ‖ prosrc)` — من غير OID ولا المالك ولا ACL ولا schema الجلسة (دي اللي بتتغيّر من بيئة لبيئة). `prosecdef`/`proconfig` داخلين عن قصد: تغيير `security definer` أو `search_path` مش بيلمس جسم الدالة، والبصمة لازم تشوفه. وبصمة السياسات (للي الحزمة بتعمله بس) `md5(permissive ‖ roles ‖ cmd ‖ coalesce(qual,'') ‖ coalesce(with_check,''))` — `NULL` مش بيدخل الـhash. بتتخزن بمفتاح `fp:policy:<name>` جنب مفتاح `created:policy:<name>`، والرجوع بيقارنها قبل أي `DROP POLICY` — مختلفة أو ناقصة ⇒ `ROLLBACK_OBJECT_MISMATCH` ووقف. سياسة كانت موجودة قبل الحزمة مالهاش مفتاح ⇒ مايتلمسش.
- **الرجوع بيتشغّل بأمره:**
```bash
psql "$DATABASE_URL" -X -q -v ON_ERROR_STOP=1 \
     -f supabase/rollbacks/20261229120000_restore_contracts_and_tenant_guard_rollback.sql
```
الملف نفسه فيه `\set ON_ERROR_STOP on` كمان — الاتنين مع بعض، لأن `-v` على سطر الأوامر بيتخطّاه أي رانر بيلفّ الملف، و`\set` جوّه الملف بيتخطّاه أي رانر بيمرّر الملف كـSQL خام.
- **الرجوع — إيه اللي بيتشال وإيه اللي بيفضل:**
  - **بيتشال:** السياسات الأربعة **اللي الترحيل عملها** (بمفاتيح `created:policy:*`، وبعد ما يتأكد إن تعريفها لسه مطابق لبصمة `fp:policy:*`) — وسياسة كانت موجودة قبل الترحيل مالهاش مفتاح فبتفضل · ١٠ توقيعات دوال (الستة + `fill_tenant_id` ×٢ + `tenant_guard_ops_role` + `restore_import_warnings`) · تريجرات `zz_prevent_tenant_reassignment` على كل جدول فيه `tenant_id` (`MEASURED_GUARD_TRIGGERS`) · جدول `tenant_guard_config` **ببصمات الكائنات اللي جواه** · صف مفتاح التفعيل · **دور `nazra_guard_ops` لو الترحيل هو اللي عمله** (بعلامة `ops_role_created` في جدول الإعدادات؛ دور كان موجود قبل الترحيل مايتشالش).
  - **بيفضل عن قصد:** صفوف `audit_trail` — **التدقيق مش بيتشال بالرجوع.** سطور التعبئة اللي اتكتبت بتفضل، وده مقصود: سجل «مين غيّر شركة الصف» مش أثر مؤقت.
  - **بيفضل كمان:** أي صف `system_settings` تاني غير مفتاح التفعيل.
- **الرجوع** بيسقط **٩ أسماء · ١٠ توقيعات** + جدول `tenant_guard_config` + **صف مفتاح التفعيل**، وبيمسح صف التفعيل ده بيقول عدّهم في مخرجه (`ROLLBACK_ACTIVATION_ROWS_DELETED`). وقبل أي `DROP` بيقارن تعريف كل كائن ببصمة md5 خزّنتها الحزمة (`fp:<signature>`): مختلف ⇒ `ROLLBACK_OBJECT_MISMATCH` ووقف. الملف فيه `\set ON_ERROR_STOP on` — من غيره الرفض بيقول «وقفت» وpsql بيكمّل الإسقاطات.

**حدود حقيقية (مكتوبة، مش مغطّاة):**
- **الحارس بيغطي `UPDATE` بس.** `INSERT` و`DELETE` و`TRUNCATE` برّه — حدّ مكتوب، مش عيب. (صف بلا شركة بيتزرع بـINSERT مسموح؛ الحارس بيمنع **نقله** لشركة.)
- **الرجوع بيسقط الحارس، ومش بيرجّع قيم `tenant_id` اللي اتعبّت.** التعبئة حصلت وفاتت؛ الرجوع بيرجّع **الكائنات**، مش البيانات.
- **تعطيل التريجرات ممكن لأي دور عنده صلاحية على مستوى القاعدة:** مفيش حارس بيمنع ده من `postgres`. الحارس بيحمي من الكتابة العادية، مش من دور عنده صلاحية على مستوى القاعدة. ده حدّ، مش عيب — والفحص نفسه **مابيعملش** تعطيل تريجر ولا بيعتمد عليه.
- **`ops_role` الافتراضي بقى `nazra_guard_ops`** — الترحيل بيعمله لو مش موجود، وبيحطّه في `tenant_guard_config('ops_role')` بـ`on conflict do nothing` (يعني إعداد الإنتاج الموجود مش بيتكتب عليه). شرط القراءة رقم ١٠ (`ops_role_narrow`) وبلوك ١٠ في الفحص **بيقفلوا** على دور واسع أو على دور تطبيق عضو فيه — مش بيحذّروا بس. **لو الإنتاج عايز اسمه الخاص، لازم يكون ضيق بنفس الصفات.**
- **`repair_metrics_snapshot` وحده بلا مفتاح أساسي:** سجل التعبئة عليه بيشاور على **بصمة محتوى**، مش على هوية صف. البحث فيه بيثبت «نفس المحتوى»، مش «نفس الصف». **قرار: مفتاح مايتضافش** (لقطة تشخيصية، وتغيير DDL على المنشورة مقابل تحسين في سجل تدقيق مش مستحق). باقي الجداول اللي مفتاحها مش `id`: `record_id = md5('table:'||أعمدة المفتاح كنص)`، وقِسْت إنه مطابق بالحرف لمفتاح الصف.
- **قراءة المنشورة:** `PGOPTIONS='-c default_transaction_read_only=on'` **مش بيوصل عبر pooler Supabase** (قِسْت `transaction_read_only = off`). أي قراءة على المنشورة تتعمل جوّه `begin read only;`، ويتأكد `current_setting('transaction_read_only') = 'on'` قبل أي استعلام. إعداد أمان شكله مطبّق ومش مطبّق هو نفس نوع الخطأ اللي الحزمة دي بتقفله.
- **بلوكات الفحص اللي محتاجة دور أعلى:** الحالة ٣ (تعبئة من `service_role`) · الحالة ٤ (EXECUTE مسحوب) · الحالة ١٢ (الكناري) · خط أساس العزل في بلوك ٦. في بيئة دورها ضيق بتطبع `SKIP_ELEVATED` وبتتخطّى صراحة — **مش بتنجح ومش بتفشل**. وأمر الحكم بيخصم عددهم من الحد الأدنى، فالسكيب مابيعدّيش كنجاح.
- **التحقق من هوية جدول الرجوع:** بقى موجود — بصمة على أعمدة `tenant_guard_config` وأنواعها و`relkind`، ومختلف ⇒ `ROLLBACK_OBJECT_MISMATCH` **قبل أي DROP**.

**ملاحظات تشغيل للفحص:**
- الفحص بيتشغّل **كجلسة مستقلة** — ممنوع `psql -1` أو جوّه معاملة: بلوكات الحارس بتعمل `rollback`، وده جوّه معاملة خارجية بيرجّعها ويمسح اللي قبلها.
- محتاج **`auth.uid()` حقيقية** (أو المكافئ اللي بيقرا `request.jwt.claims`). على كلستر فيه stub بيرجّع NULL، الفحص بيرمي `FAIL_FILL_AUTH_UNMEASURED` — بالتصميم، مش تخطّي.
- **`drizzle/migrations/0012` فيها نسخة قديمة من نفس الدالة بشرط بيمنع التعبئة.** المجلد مسار ميت، بس أي إحياء له بيكسر `fix_seed.sql`. **علّمها في نفس الـPR: `-- SUPERSEDED by supabase/migrations/20261229120000_restore_contracts_and_tenant_guard.sql`.**

**نقط مهمة:**
- **الخطوة ١ مش بتفتح مسار كتابة** حتى لو الواجهة القديمة موجودة، لأن الدالتين بيرموا `RESTORE_IMPORT_DISABLED` والمفتاح مش موجود.
- **بس الزر القديم هيفضل يقول رسالة عامة.** `supabase/functions/restore-backup/index.ts` سطر ٣٤٦ لسه `throw new Error("Restore contract unavailable")` على أي خطأ — يعني المستخدم هيشوف «Restore contract unavailable» مش «الاستيراد مقفول». **إصلاح الرسالة ده في فرع الواجهة** (نفس الفرع اللي بيغيّر `BackupPage.tsx` و`useRestoreBackup.ts` ويسمّي الزر «استيراد بيانات»)، **مش في الحزمة دي**. لحد ما الفرع ده ينزل: المسار آمن، والرسالة مش واضحة.
- **الخطوة ٤ هي اللي بتفتح القدرة.** قبلها مفيش أي احتمال كتابة من المسار ده، مهما كانت الواجهة أو الـedge function.
- **الخطوة ٥ مش شرط أمان** — هي تجربة. مينفعش تتأخر أكتر من اللازم، بس مش هتكسر حاجة لو اتأخرت.

## الرجوع (بالترتيب، ومفيش خطوة قبل اللي قبلها)
١. اقفل المفتاح (`enabled=false`) — السيرفر يرفض الجديد.
٢. جرد الطلبات الجارية من `restore_snapshots` و`activity_logs` **قبل** لمس الواجهة أو الـAPI.
٣. الطلبات اللي التزمت: وقف الجديد **مش بيعكس أثر التزم** — العكس مسار منفصل بدليل واعتماد.
٤. بعد الجرد: رجوع الواجهة/الـAPI.
٥. لو الميزة بتتشال خالص: `20261229120000_restore_contracts_and_tenant_guard_rollback.sql` — بيسقط تريجرات الحارس **صراحة** (واحد واحد) وبعدهم الدوال، وبيرفض يشتغل لو المفتاح لسه مفتوح. **مفيش CASCADE فيه.**
٦. سجّل حالة المفتاح النهائية وسببها.
