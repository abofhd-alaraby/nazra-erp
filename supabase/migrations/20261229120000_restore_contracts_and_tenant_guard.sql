
-- **حماية الغلاف: الملف بيوقف نفسه عند أول خطأ.**
-- `\set ON_ERROR_STOP on` هنا بيتغلّب على `-v ON_ERROR_STOP=0` اللي أي رانر ممكن يمرّره،
-- وبيخلي أي `raise exception` (فيه ٢٧) يوقف الملف فعلًا بدل ما البلوكات اللي بعده تكمّل
-- على حالة مرفوضة — نفس شكل العيب اللي كان في رجوع H01. الرجوع عنده السطر ده من الأول.
-- (اختيار `\set` مش `begin;/commit;`: التفاف الملف في معاملة واحدة بيمسك قفل
-- `ShareRowExclusive` على ١٠٠ جدول لحد الكوميت — تكلفة حقيقية على قاعدة شغالة، وده قرار
-- منفصل. الحماية من «نكمّل بعد الرفض» مش محتاجة معاملة.)
\set ON_ERROR_STOP on

-- **ذرّية (جولة ٢٠٢٦-١٢-٢٩):** الملف كله في معاملة واحدة. `ON_ERROR_STOP` لوحده بيوقف
-- اللي بعده بس — توقف متأخر بيسيب نص الحارس على القاعدة، ونص حارس أخطر من مفيش حارس.
-- التكلفة: كل الأقفال بتفضل لحد الكوميت (قستها: `ShareRowExclusiveLock` على ١٠٠ جدول،
-- والتركيب نفسه ٠٫٤ ثانية). نافذة صيانة بتستحمل ده.
begin;
-- لو حد قافل الجداول، أفضل أفشل في ٥ ثواني من إني أتراصّ في طابور أقفال وأوقف القراءات كلها.
set local lock_timeout = '5s';
-- =====================================================================
-- 20261229120000_restore_contracts_and_tenant_guard.sql
-- الحزمة: عقد الاستيراد (أعمدة + مراجع) + حارس عدم تغيير الشركة
-- الحالة: للمراجعة — لم تُطبَّق على أي قاعدة.
-- الكاتب: وكيل النسخ الاحتياطي، ٢٩ ديسمبر ٢٠٢٦.
--
-- ليه حزمة جديدة مش تعديل على drizzle/migrations/0012_...sql:
--   ١. 0012 في drizzle/migrations/ — سلسلة مفيش لها أي أثر على المنشورة
--      (لا schema اسمه drizzle ولا جدول bookkeeping)، ومفيش ولا ملف منها في migration_log.
--      مسار التنفيذ الفعلي هو supabase/migrations/.
--   ٢. 0012 بيفشل لو اتنفّذ: سطر ٥٦ بيعمل
--        REVOKE EXECUTE ON FUNCTION public.atomic_supplier_balance_update(uuid,numeric)
--      والدالة دي مش موجودة في أي schema (الميجريشن اللي المفروض تنشئها،
--      20261205200000_supplier_balance_single_source.sql، مش في migration_log كمان).
--      فبيرمي undefined_function قبل ما يوصل لتعريف الدالتين.
--   ٣. 0012 بيعرّف record_supplier_payment بـpublic.payment_method (enum)، والحيّة
--      بتاخد text — وCREATE OR REPLACE هيزوّد overload بدل ما يستبدل.
--      الحزمة دي مش بتلمس record_supplier_payment خالص.
--   ٤. رصيد المورّد ليه مسار ذرّي شغال بالفعل:
--      zzz_sync_supplier_balance_payments / zzz_sync_supplier_balance_purchase_invoices
--        -> sync_supplier_balance_from_doc() -> recompute_supplier_balance()
--      وguard_supplier_balance() بيمنع أي كتابة مباشرة على current_balance
--      إلا لو app.balance_writer='1'. فـatomic_supplier_balance_update مش محتاجة،
--      ومش هتتعمل هنا.
--
-- نوع العملية: **إنشاء، مش استبدال.** الدالتين restore_table_contract وrestore_reference_contract
--   غير موجودتين على المنشورة أصلًا (صفر صف في pg_proc للاسمين، وصفر صف لـprevent_tenant_reassignment)،
--   وكذلك لا يوجد أي تريجر zz_prevent_tenant_reassignment. فالحزمة دي بتنشئ من الصفر،
--   ومفيش تعريف قديم بيتم استبداله.
-- المصدر: 0012 المجمّد + قياس حيّ على المنشورة (pg_proc / pg_trigger / pg_constraint)،
--   مش نسخ أعمى من الملف.
--
-- حدّ معروف (مقيس النهاردة): **صفر مفتاح أجنبي مركّب** بين جداول الاستيراد على المنشورة.
--   وrestore_reference_contract بتبلّغ المفاتيح الأحادية بس (cardinality(conkey)=1).
--   لو ظهر مفتاح مركّب بكرة، الدالة مش هتشوفه — والفحص المرافق (verify_tenant_guard.sql،
--   بيتسلّم مع الحزمة دي في نفس الـPR) بيسأل عنه كل مرة عشان مايفوتش.
--
-- المعاملة: الحزمة **مش بتفتح معاملة**. الرانر هو اللي بيفتح وبيقفل.
--   أثر الأقفال: CREATE TRIGGER بياخد SHARE ROW EXCLUSIVE على الجدول، وتريجر لكل جدول فيه tenant_id في معاملة
--   واحدة = الكتابة على الـ١٠٠ جدول واقفة لحد ما الرانر يعمل commit. مقيس على كلستر
--   مسترجع من أرشيف ٢٩ ديسمبر: زمن التنفيذ الكامل للحزمة أقل من ثانية، فالنافذة قصيرة —
--   لكنها **نافذة كتابة موقوفة**، فالحزمة تتنفّذ في نافذة صيانة معلنة، وبعد التريجرات
--   مفيش أي جملة طويلة (الحزمة DDL بس، وده اللي بيخلّي النافذة قصيرة).
--
-- **حارس قايم بالفعل في الريبو — بس مش منزّل.** `drizzle/migrations/0012_secure_supplier_payments_and_restore_authority.sql`
--   فيه `prevent_tenant_reassignment()` بترمي 42501 «Company ownership cannot be changed»، وعليها
--   تريجرات على **٣٨ جدول** مسمّاة بالاسم. و`drizzle/migrations/README.md` بيقول إن المجلد تاريخي
--   ومش بيتنفّذ. يعني: الحارس مكتوب، مش منزّل، وفي مسار ميت — **ومفيش جدول استثناءات ومفيش فحص CI ليه**.
--   الحزمة دي بتغطي **١٠٠ جدول في public** (مقيس) بدل ٣٨ — يعني **+٦٢ جدول** كانوا بلا حماية.
--
--   وتريجرات `set_tenant_id_default` الموجودة (عددها بيتقاس في MEASURED_FILL_TRIGGERS) وظيفتها **تعبئة** الخانة لو فاضية،
--   مش **منع** تغييرها. الفرق مهم: حد يشوف تريجرات تعبئة ويفتكر إن الحماية موجودة وهي مش موجودة.
--
--   **سياسة التعبئة:** الحارس **بيسمح** بـ`NULL → قيمة` و`NULL → NULL`، وبيرفض أي تغيير على صف
--   مالك أصلًا (`قيمة → قيمة` أو `قيمة → NULL`). السبب: `supabase/repairs/fix_seed.sql` بيعبّي صفوف
--   الـseed بـ`UPDATE ... WHERE tenant_id IS NULL` على ٨ جداول — **مسار شرعي لازم يفضل شغال**.
--
-- **حدود النطاق:** الحارس على جداول `public` بس. `tenant_id` بره public موجود في schema
--   `private` في ٥ جداول (fiscal_period_guard · fiscal_period_run_tenant · fiscal_period_seed_log ·
--   security_events · state_log) — **دي مش محمية بالحارس ده**، ومكتوبة كحد صريح في DELIVERY-ORDER.md.
--
-- نطاق الحارس — مقصود ومكتوب صريح: الحارس بيتحط على **كل جدول في public فيه tenant_id**
--   (١٠٠ جدول وقت التنفيذ)، **مش على قائمة الاستيراد الـ٣٨**. السبب: الحارس بيحمي **خاصية**
--   (إن صف مينتقلش من شركة لشركة)، والاستيراد بيحمي **جدول** (إن مستخدم ميكتبش في جدول مسموحش له).
--   الخاصية موجودة في ١٠٠ جدول، فالحراسة بتتبع العمود مش قائمة الاستيراد.
--
-- تطابق قائمة الاستيراد: فيه قائمتين — واحدة في SQL (restore_import_tables) وواحدة في التطبيق
--   (ALLOWED_TABLES + SENSITIVE_TABLES في supabase/functions/restore-backup/index.ts).
--   اتطابقوا وقت المراجعة (٣٨ جدول). **التطابق مش مؤتمت ضد كود التطبيق** — الفحص المرافق
--   بيقارن قائمة SQL بقائمة مثبّتة جوه الفحص نفسه، فأي تغيير في أي ناحية بيفشل الفحص لحد
--   ما الاتنين يتحدّثوا مع بعض. المسؤول عن إعادة القياس: اللي بيغيّر أي من القائمتين، في نفس الـPR.
--
-- تغيير السلوك — مقصود ومكتوب صريح: الحزمة **بتفتح مسار استعادة الملفات** (restore-backup كان
--   بيرمي عند سطر ٣٤٦ قبلها). يعني «صفر تغيير في البيانات» صح، لكن «صفر تغيير في السلوك» مش صح.
--   **تنزل مع تغيير الواجهة في نفس الإصدار، مش قبله** — عشان الزر مايبقاش حيّ قبل ما اسمه
--   ومعاينته يبقوا صح.
--
-- ترتيب الرجوع — مرقّم، ومفيش خطوة بتبدأ قبل اللي قبلها تخلص:
--   ١) اقفل المفتاح: UPDATE system_settings SET setting_value = jsonb_set(setting_value,'{enabled}','false'::jsonb)
--      WHERE setting_key='restore_import' AND tenant_id IS NULL;
--      من اللحظة دي السيرفر بيرفض أي طلب جديد — **وده مش رجوع للواجهة ولا للـAPI**.
--   ٢) اعرف مصير الطلبات الجارية قبل أي حاجة تانية: الاستيراد متزامن، فأي طلب التزم سايب أثر في
--      restore_snapshots و activity_logs. اعمل الجرد ده **قبل** ما تلمس الواجهة أو الـAPI.
--   ٣) الطلبات اللي التزمت فعلًا: وقف الكتابة الجديدة **مش بيعكس أثر التزم**. العكس مسار منفصل:
--      استرجاع من الأرشيف بدليل واعتماد، مش DROP للحارس.
--   ٤) بعد ما الجرد يخلص: ارجع الواجهة/الـAPI. لو الميزة بتتشال خالص، ساعتها بس تنزل
--      DROP لتريجرات الحارس والدوال — والفحص المرافق هيفشل بعدها، **وده الإنذار مش عيب**.
--   ٥) سجّل حالة المفتاح النهائية وسببه في migration_log/ملاحظات التشغيل.
--
-- الفحص المرافق بيتشغّل **كجلسة مستقلة** — ممنوع جوّه `psql -1` أو أي معاملة خارجية.
--   السبب: بلوك الحارس بيفتح `begin; … rollback;`، و`rollback` جوّه معاملة خارجية بيرجّعها
--   ويمسح اللي قبلها. فحص بيمسح شغل حواليه أسوأ من مفيش فحص.
--
-- التصريح بالتعبئة بيعتمد على `auth.uid()`. على Supabase بتقرا JWT؛ على كلستر فيه stub بيرجّع
--   NULL دايمًا، التصريح مش بيفرّق (كل حاجة تبقى "وظيفة تشغيل"). الفحص بيرفض يقيس الحالة دي
--   ويقول `FAIL_FILL_AUTH_UNMEASURED` بدل ما يعدّي أخضر.
--
-- كل تعبئة (`NULL → قيمة`) بتتسجل في `audit_trail` بـ`changed_fields = {tenant_id}` و`user_id = auth.uid()`
--   (NULL في تعبئة وظائف التشغيل). لو السجل فشل، التعبئة بتفشل.
--   التعبئة مسموحة **لدور التشغيل بس** (عضوية في `tenant_guard_config.ops_role`، افتراضي `postgres`)،
--   ومسارها المسمّى `public.fill_tenant_id(...)`. `db_role` في السجل = `current_user`.
--   `audit_trail.tenant_id` عليه FK لـ`tenants(id)` ⇒ **الشركة لازم تكون موجودة قبل التعبئة**. ترتيب إلزامي.
--   **النطاق: `UPDATE` بس.** `INSERT` و`DELETE` و`TRUNCATE` برّه الحارس — ده حدّ مكتوب، مش عيب.
--   الرجوع بيسقط الحارس، **بس مش بيرجّع قيم `tenant_id` اللي اتعبّت**: التعبئة حصلت وفاتت.
--
-- النطاق: DDL بس. صفر تغيير في بيانات موجودة.
--        تسع توقيعات دوال جديدة (٩: ستة للاستيراد والحارس + fill_tenant_id ×٢ + tenant_guard_ops_role + restore_import_warnings)
--        + تريجر واحد لكل جدول فيه tenant_id في public (١٠٠ وقت الكتابة).
--        الستة بالاسم والدور:
--          restore_import_tables()        مصدر قائمة الجداول الـ٣٨        — مسار الاستيراد
--          restore_table_contract(text[])  عقد الأعمدة                    — مسار الاستيراد
--          restore_reference_contract(text[]) عقد المراجع                 — مسار الاستيراد
--          restore_import_gate()          قرار التفعيل                    — مسار الاستيراد
--          restore_import_readiness()     شروط الجاهزية                   — مسار الاستيراد (البوابة بتناديها)
--          prevent_tenant_reassignment()  حارس عدم تغيير الشركة           — حارس، مش على مسار الاستيراد
--        الممنوح لـservice_role: **ستة** — الخمسة على مسار الاستيراد + restore_import_warnings()
--        (كل ما عدا prevent_tenant_reassignment، اللي عليها REVOKE ALL). الرقم ده كان مكتوب
--        «خمسة» والكود بيمنح ستة، والفحص كان بيعدّ خمسة — رقم واحد في التلاتة. `grant execute`
--        على الدالة السادسة هو المصدر، والفحص بقى بيعدّها بالاسم.
--
--        الملفات الثلاثة وأماكنها في الريبو:
--          الحزمة:    supabase/migrations/20261229120000_restore_contracts_and_tenant_guard.sql
--          الرجوع:    supabase/rollbacks/20261229120000_restore_contracts_and_tenant_guard_rollback.sql
--          الفحص:     supabase/tests/verify_tenant_guard.sql
--        والملف القديم اللي الحزمة دي بتحل محله: drizzle/migrations/0012_secure_supplier_payments_and_restore_authority.sql
--        مفيش أي ALTER/DROP على كائن موجود (التريجر بيتعمل DROP IF EXISTS لنفسه هو بس،
--        عشان الحزمة تبقى قابلة لإعادة التنفيذ).
--
-- قبل التنفيذ (بوابة المراجعة):
--   بصمة قبل/بعد: عدد صفوف كل جدول في public قبل التنفيذ وبعده — لازم يتطابق. الحزمة DDL بس،
--   فأي فرق في العدد معناه إن حاجة تانية كتبت أثناء التنفيذ، مش إن الحزمة كتبت.
--   بعد التنفيذ: نفس الاستعلام — لازم يتطابق.
--   التريجرات هتزيد بعدد الجداول اللي فيها tenant_id؛ ده تغيير هيكلي متوقع،
--   مش تغيير بيانات، وexplain-change بيشوفه كـ triggers count فقط.
-- =====================================================================

-- ---------------------------------------------------------------------
-- ١) مصدر واحد لقائمة الجداول المسموح استيرادها.
--    نفس الـ٣٨ جدول اللي في ALLOWED_TABLES + SENSITIVE_TABLES في
--    supabase/functions/restore-backup/index.ts — عشان ميبقاش فيه مصدرين للحقيقة.
-- ---------------------------------------------------------------------
-- تثبيت مسار البحث: `pg_get_function_identity_arguments` بيرسم **أسماء الأنواع** بأهلية
-- حسب `search_path` بتاع الجلسة (`app_role` مقابل `public.app_role`). من غير التثبيت، مفتاح
-- البصمة بيتغيّر على رانر بمسار مضيّق ⇒ `_fp is null` ⇒ INSTALL_REFUSED على تركيب سليم.
select set_config('search_path', 'pg_catalog, public', false);

-- =====================================================================
-- ٠) رفض التركيب فوق كائن موجود بهوية مختلفة — **قبل أي CREATE**.
--    (الفحص لازم يسبق إنشاء أي كائن، وإلا بيلاقي كائنات الحزمة نفسها ويرفض نفسه.)
-- =====================================================================
-- ٣-أ) رفض التركيب فوق كائن موجود بهوية مختلفة.
--    البصمة اللي بتتسجّل **بعد** الاستبدال بتسجّل الكائن اللي كان موجود، والرجوع بعدها
--    بيرجّع الكائن الغلط. فالحزمة بترفض من الأول بدل ما تستبدل وتسجّل.
-- ---------------------------------------------------------------------
do $$
declare
  r record;
  _fp text;
  _names text[] := array['restore_import_tables','restore_table_contract','restore_reference_contract',
                         'restore_import_gate','restore_import_readiness','prevent_tenant_reassignment',
                         'fill_tenant_id','tenant_guard_ops_role','restore_import_warnings'];
  _tbl boolean := to_regclass('public.tenant_guard_config') is not null;
begin
  perform set_config('search_path', 'pg_catalog, public', true);
  for r in
    select p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' as sig,
           md5(
             p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')'
             || '|' || coalesce(array_to_string(p.proconfig, ','), '')
             || '|' || p.prosecdef::text
             || '|' || p.provolatile::text
             || '|' || p.proisstrict::text
             || '|' || p.prosrc
           ) as live
      from pg_proc p
     where p.pronamespace = 'public'::regnamespace and p.proname = any(_names)
  loop
    if not _tbl then
      raise exception 'INSTALL_REFUSED_OBJECT_MISMATCH: % موجود ومعندوش بصمة محفوظة (جدول البصمات مش موجود) — مش هنستبدل كائن مش بتاعنا', r.sig;
    end if;
    select value into _fp from public.tenant_guard_config where key = 'fp:' || r.sig;
    if _fp is null then
      raise exception 'INSTALL_REFUSED_OBJECT_MISMATCH: % موجود ومعندوش بصمة — مش هنستبدل كائن مش بتاعنا', r.sig;
    end if;
    if _fp <> r.live then
      raise exception 'INSTALL_REFUSED_OBJECT_MISMATCH: تعريف % اتغيّر بعد آخر تركيب — راجع التغيير قبل ما تعيد التركيب', r.sig;
    end if;
  end loop;
  if _tbl then
    -- الجدول نفسه: نفس فحص الرجوع، قبل أي لمس
    select value into _fp from public.tenant_guard_config where key = 'fp:table:tenant_guard_config';
    -- **تماثل مع الرجوع:** جدول موجود بلا بصمة = مش بتاعنا. الرجوع بيرفض يسقطه، فالتركيب
    -- يرفض يكتب فوقه. الحالة دي بتحصل كمان لو تركيب سابق وقع قبل ما يكتب البصمات — والمطلوب
    -- ساعتها إن حد يبص، مش إن التركيب يكمّل ويكتب فوق حالة نص-متركّبة.
    if _fp is null then
      raise exception 'INSTALL_REFUSED_UNKNOWN_TABLE: جدول tenant_guard_config موجود بلا بصمة — مش هنكتب فوق جدول مش بتاعنا (الرجوع بيرفضه بنفس الشرط)';
    end if;
    if _fp <> md5(
         (select c.relkind::text || '|' || coalesce((
            select string_agg(a.attname || ':' || format_type(a.atttypid, a.atttypmod)
                              || ':' || a.attnotnull::text, ',' order by a.attnum)
              from pg_attribute a
             where a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped), '')
            from pg_class c where c.oid = 'public.tenant_guard_config'::regclass)) then
      raise exception 'INSTALL_REFUSED_OBJECT_MISMATCH: جدول tenant_guard_config اتغيّر بعد آخر تركيب — راجع التغيير قبل ما تعيد التركيب';
    end if;
  end if;
end $$;


create or replace function public.restore_import_tables()
returns text[]
language sql
immutable
set search_path = pg_catalog, public, pg_temp
as $$
  select array[
    -- business tables (ALLOWED_TABLES)
    'customers','customer_addresses','customer_categories','customer_notes',
    'customer_communications','customer_reminders','suppliers','supplier_notes',
    'products','product_categories','product_variants','product_stock','warehouses',
    'quotations','quotation_items','sales_orders','sales_order_items','invoices',
    'invoice_items','payments','purchase_orders','purchase_order_items',
    'supplier_payments','stock_movements','expenses','expense_categories','tasks',
    'employees','bank_accounts','cash_registers',
    -- sensitive tables (SENSITIVE_TABLES) — إضافتها محتاجة allow_sensitive + admin
    'custom_roles','role_section_permissions','role_limits','user_tenants',
    'company_settings','approval_chains','fiscal_periods','chart_of_accounts'
  ]::text[]
$$;

revoke all on function public.restore_import_tables() from public, anon, authenticated;
grant execute on function public.restore_import_tables() to service_role;

-- ---------------------------------------------------------------------
-- ---------------------------------------------------------------------
-- ١ب) بوابة التفعيل على السيرفر — fail-closed، مقفولة من الأول.
--
--     المفتاح: صف واحد مقروء في public.system_settings
--       setting_key = 'restore_import'
--       tenant_id   IS NULL
--       setting_value = {"enabled": true|false}
--
--     سلوك لو المفتاح مش موجود / القيمة مش "true" / الصف مش موجود:
--       **مقفول**. مفيش استثناء، ومفيش default مفتوح.
--     البوابة مش شرط مخبوز في الكود: تتقرأ من القاعدة، وتتقفل بتعديل الصف، مش بنشر.
--
--     الحزمة **مش بتزرع الصف ده** (DDL بس، صفر تغيير بيانات). زرعه خطوة تفعيل
--     منفصلة ومكتوبة في ترتيب الرجوع تحت.
--
--     **شرط إصدار الواجهة — مش موجود، ومش هيتحط وهو مش مقروء.**
--     اتفحص: مفيش في القاعدة أي مصدر بيقول إصدار الواجهة المنشور (صفر صف في system_settings
--     بمفتاح فيه version، ومفيش عمود إصدار تطبيق). فالشرط ده اتشال من الجاهزية بدل ما يتأكد
--     إن حد كتب رقم في متغير — ده كان هيرجّع نفس المشكلة جوّه البوابة.
--     الترتيب بين الواجهة والتفعيل إجرائي (وثيقة التسليم)، مش قياس. البوابة بتغطي اللي بيتقاس:
--     وجود الدوال بالتوقيع · العقد بيرجّع صفوف · منح service_role · شكل الـ٣٨ جدول.
-- ---------------------------------------------------------------------

create or replace function public.restore_import_readiness()
returns table(check_name text, ok boolean, detail text)
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  _ok boolean;
  _detail text;
  _names text;
  _write_roles text[];
  _exempt_roles text[];
begin
  -- ١) الـRPCs موجودة بالتوقيعات المتوقعة
  begin
    select bool_and(to_regprocedure(sig) is not null),
           coalesce(string_agg(case when to_regprocedure(sig) is null then sig end, ', '), '(كلها موجودة)')
      into _ok, _detail
      -- **عشرة توقيعات، مش أربعة (بند د):** الاسم `rpcs_present` كان بيغطي أربع توقيعات
      -- والرجوع بيسقط عشرة — فالاسم أوسع من التغطية. القائمة بقت نفس قائمة الرجوع بالحرف.
      from (values ('public.restore_import_tables()'),
                   ('public.restore_table_contract(text[])'),
                   ('public.restore_reference_contract(text[])'),
                   ('public.prevent_tenant_reassignment()'),
                   ('public.restore_import_gate()'),
                   ('public.restore_import_readiness()'),
                   ('public.restore_import_warnings()'),
                   ('public.tenant_guard_ops_role()'),
                   ('public.fill_tenant_id(regclass, uuid)'),
                   ('public.fill_tenant_id(regclass, uuid, uuid)')) as x(sig);
  exception when others then
    _ok := null; _detail := 'غير مقيس: ' || sqlerrm;
  end;
  return query select 'rpcs_present'::text, _ok, _detail;

  -- ٢) عقد الاستعادة متاح فعليًا (نفس استعلام العقد، من غير نداء الدالة — تجنّبًا للتكرار)
  begin
    select count(*) > 0, format('%s عمود لعينة customers', count(*))
      into _ok, _detail
      from pg_attribute a
      join pg_class c on c.oid = a.attrelid
      join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relname = 'customers'
       and a.attnum > 0 and not a.attisdropped
       and a.attgenerated = '' and a.attidentity = ''
       and a.attname not in ('tenant_id','created_at','updated_at');
  exception when others then
    _ok := null; _detail := 'غير مقيس: ' || sqlerrm;
  end;
  return query select 'contract_rows'::text, _ok, _detail;

  -- ٣) المنح المطلوبة — بتُقاس في البيئة اللي بتتنفّذ فيها، مش مرة واحدة على كلستر
  begin
    select coalesce(bool_and(granted), false),
           format('service_role على %s من %s دالة في مسار الاستيراد', count(*) filter (where granted), count(*))
      into _ok, _detail
      from (
        select sig,
               exists (select 1 from pg_roles where rolname = 'service_role')
               and to_regprocedure(sig) is not null
               and has_function_privilege('service_role', sig, 'execute') as granted
          from unnest(array[
                 'public.restore_import_tables()',
                 'public.restore_table_contract(text[])',
                 'public.restore_reference_contract(text[])',
                 'public.restore_import_gate()',
                 'public.restore_import_readiness()'
               ]) as sig
      ) s;
  exception when others then
    _ok := null; _detail := 'غير مقيس: ' || sqlerrm;
  end;
  return query select 'service_role_grants'::text, _ok, _detail;

  -- ٤) شكل الاستيراد: كل جداول القائمة موجودة وفيها عمود id
  begin
    select string_agg(t, ', ' order by t) into _names
      from unnest(public.restore_import_tables()) as t
     where not exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
                        where n.nspname = 'public' and c.relname = t and c.relkind in ('r','p'))
        or not exists (select 1 from pg_attribute a join pg_class c on c.oid = a.attrelid
                        join pg_namespace n on n.oid = c.relnamespace
                        where n.nspname = 'public' and c.relname = t and a.attname = 'id'
                          and a.attnum > 0 and not a.attisdropped);
    _ok := _names is null;
    _detail := coalesce('جداول ناقصة أو بلا id: ' || _names, '(٣٨ جدول سليمة)');
  exception when others then
    _ok := null; _detail := 'غير مقيس: ' || sqlerrm;
  end;
  return query select 'import_shape'::text, _ok, _detail;

  -- ٥) صف المفتاح واحد بالكتير. **التكرار مش ممكن النهاردة** لأن `system_settings` عليه
  --    unique على `setting_key` لوحده (`system_settings_setting_key_key`) — مقيس: إدخال صفين
  --    بـtenant_id NULL اترفض بالقيود. الشرط ده حزام تاني للحالة اللي القيد يغيب فيها
  --    (سكيما مختلفة)، ولذلك بيتفرّق الحالات صريح بدل ما يفترض إنها مستحيلة.
  --    **والحالات متفرّقة صريح (بند ب):** الغياب (٠) والتكرار (>١) والواحد حالة واحدة
  --    برسالة واحدة كانت بتخلي «مفيش صف» و«صفين» يبانوا نفس الحكاية.
  begin
    select count(*) <= 1,
           case count(*) when 0 then 'ABSENT: مفيش صف مفتاح — البوابة مقفولة لغياب الصف'
                         when 1 then 'ONE: صف مفتاح واحد'
                         else 'DUPLICATE: ' || count(*) || ' صفوف بـtenant_id NULL — غموض مش هيتم حسمه عشوائيًا'
           end
      into _ok, _detail
      from public.system_settings
     where setting_key = 'restore_import' and tenant_id is null;
  exception when others then
    _ok := null; _detail := 'غير مقيس: ' || sqlerrm;
  end;
  return query select 'settings_single_row'::text, _ok, _detail;

  -- ٦) جذر ثقة البوابة: صفوف tenant_id NULL في system_settings محجوبة عن **كل دور بيقدر يكتب**
  --    بسياسات RESTRICTIVE على الجدول. لو غابت، أي admin في أي شركة يزرع صف enabled=true
  --    ويتحكم في البوابة — البوابة ساعتها بتحرس نفسها.
  --
  --    تغطية الأدوار (جولة المراجعة ٢٠٢٦-١٢-٢٩): الشرط ده كان بيقيس `authenticated`/`public`
  --    بس، فأي دور تالت بياخد INSERT/UPDATE على الجدول كان بيعدّي من غير ما حد يسأل عنه.
  --    دلوقتي القائمة بتتبني من ACL الجدول نفسه، والاستثناء الوحيد هو الدور اللي RLS
  --    **مش بيسري عليه** (المالك · superuser · bypassrls) — وبيتسجل في التفصيل عشان
  --    يبقى استثناءً مقيسًا، مش مفترضًا.
  --
  --    القياس هنا كتالوجي (الدالة STABLE، و SET ROLE مش مسموح جواها).
  --    القياس الفعلي بصلاحية authenticated مكانه verify_tenant_guard.sql.
  begin
    select coalesce(array_agg(distinct wr.role_name) filter (where wr.rls_bound), array[]::text[]),
           coalesce(array_agg(distinct wr.role_name) filter (where not wr.rls_bound), array[]::text[])
      into _write_roles, _exempt_roles
      from (
        select case when a.grantee = 0 then 'public' else r.rolname::text end as role_name,
               case when a.grantee = 0 then true
                    else coalesce(
                      (select not r2.rolsuper and not r2.rolbypassrls
                              and r2.oid <> (select c2.relowner from pg_class c2
                                              where c2.oid = 'public.system_settings'::regclass)
                         from pg_roles r2 where r2.rolname = r.rolname), false)
               end as rls_bound
          from pg_class c
          cross join lateral aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
          left join pg_roles r on r.oid = a.grantee
         where c.oid = 'public.system_settings'::regclass
           -- **DELETE داخل عن قصد (جولة ٢٠٢٦-١٢-٢٩، بند أ):** سياسة حذف مقيدة موجودة،
           -- والشرط كان بيسأل عن INSERT/UPDATE بس — يعني حذف عبر المستأجرين كان بره السؤال
           -- ومعمول له سياسة. اللي بيمنع الكتابة لازم يمنع الحذف كمان.
           and a.privilege_type in ('INSERT','UPDATE','DELETE')
      ) wr;

    select
      -- ٦-أ) RLS مفعّل على الكائن نفسه: سياسات على جدول RLS مقفول عليه مش بتحمي حاجة.
      coalesce((select c.relrowsecurity from pg_class c
                 where c.oid = 'public.system_settings'::regclass), false)
      and
      -- ٦-ب) كل دور بيكتب وRLS بيسري عليه عنده RESTRICTIVE للـINSERT وللـUPDATE بتعبير
      --      get_current_tenant بالظبط. المطابقة النصية لوحدها بتعدّي أي تعبير بيذكر
      --      العمود (مثال: `tenant_id is not null`)، فالتطبيع على التعبير المتوقع.
      not exists (
        select 1 from unnest(_write_roles) as w(role_name)
         where not exists (
                 select 1 from pg_policies pp
                  where pp.schemaname = 'public' and pp.tablename = 'system_settings'
                    and pp.permissive = 'RESTRICTIVE'
                    and pp.cmd in ('INSERT','ALL')
                    and pp.roles && array['public', w.role_name]::name[]
                    -- **fail-closed، وبسيمانتيك Postgres:** `with_check` المخزّن NULL معناه
                    -- «استخدم تعبير `using`» (وده اللي بيحصل وقت التنفيذ فعلًا). فالـfallback
                    -- على `qual`، وبعده سلسلة فاضية — **مش** على التعبير المتوقع. الـcoalesce
                    -- على المتوقع كان بيخلي `using (true)` بلا `with check` يعدّي كمطابق.
                    and replace(replace(coalesce(nullif(btrim(pp.with_check),''), nullif(btrim(pp.qual),''), ''),
                                        ' ', ''), 'public.', '') = '(tenant_id=get_current_tenant())'
               )
            or not exists (
                 select 1 from pg_policies pp
                  where pp.schemaname = 'public' and pp.tablename = 'system_settings'
                    and pp.permissive = 'RESTRICTIVE'
                    and pp.cmd in ('UPDATE','ALL')
                    and pp.roles && array['public', w.role_name]::name[]
                    and replace(replace(btrim(coalesce(pp.qual,'')), ' ', ''), 'public.', '')
                        = '(tenant_id=get_current_tenant())'
                    and replace(replace(coalesce(nullif(btrim(pp.with_check),''), nullif(btrim(pp.qual),''), ''),
                                        ' ', ''), 'public.', '') = '(tenant_id=get_current_tenant())'
               )
      )
      and
      -- ٦-ج) ومفيش سياسة PERMISSIVE مفتوحة (بلا tenant_id) لأي دور منهم — دي اللي بتفتح الباب.
      not exists (
        select 1 from pg_policies pp
         where pp.schemaname = 'public' and pp.tablename = 'system_settings'
           and pp.permissive = 'PERMISSIVE'
           and pp.roles && (_write_roles::name[] || 'public'::name)
           and pp.cmd in ('INSERT','UPDATE','DELETE','ALL')
           and coalesce(nullif(btrim(pp.with_check),''), nullif(btrim(pp.qual),''), '') not ilike '%tenant_id%'
      )
      and
      -- ٦-د) الحذف عبر المستأجرين مسدود بنفس التعبير: سياسة RESTRICTIVE للـDELETE بـ`using`
      --      مطابق. الحذف مالوش `with check`، فالشرط على `qual` بس — ومطابقة العمود
      --      (`tenant_id is not null`) مش كفاية، فالتطبيع على التعبير المتوقع.
      not exists (
        select 1 from unnest(_write_roles) as w(role_name)
         where not exists (
                 select 1 from pg_policies pp
                  where pp.schemaname = 'public' and pp.tablename = 'system_settings'
                    and pp.permissive = 'RESTRICTIVE'
                    and pp.cmd in ('DELETE','ALL')
                    and pp.roles && array['public', w.role_name]::name[]
                    and replace(replace(btrim(coalesce(pp.qual,'')), ' ', ''), 'public.', '')
                        = '(tenant_id=get_current_tenant())'
               )
      ),
      format('rls=%s · bound_roles=%s · exempt(owner/superuser/bypassrls)=%s · policies=%s',
             coalesce((select c.relrowsecurity from pg_class c
                        where c.oid = 'public.system_settings'::regclass), false),
             coalesce(array_to_string(_write_roles, ','), '(none)'),
             coalesce(array_to_string(_exempt_roles, ','), '(none)'),
             (select count(*) from pg_policies
               where schemaname = 'public' and tablename = 'system_settings'))
      into _ok, _detail;
    -- **«مفيش دليل» مش «مطابق» (بند ج):** لو مفيش ولا دور كتابة مربوط بـRLS، كل الـ`not exists`
    -- فوق بتبقى صحيحة على مجموعة فاضية ⇒ الشرط بيطلع true وهو مابسألش عن حاجة.
    if _ok and coalesce(array_length(_write_roles, 1), 0) = 0 then
      _ok := null;
      _detail := 'غير مقيس: مفيش دور كتابة مربوط بـRLS على system_settings — «مفيش سياسة» على مجموعة فاضية مش دليل مطابقة · ' || _detail;
    end if;
  exception when others then
    _ok := null; _detail := 'غير مقيس: ' || sqlerrm;
  end;
  return query select 'settings_isolation'::text, _ok, _detail;

  -- ٧) فصل دور التطبيق عن دور التشغيل — **شرط إلزامي، مش تحذير**.
  --    لو أي دور تطبيق عضو في دور التشغيل، فهو يقدر يتحوّل له ويعبّي. التحذير مابيمنعش،
  --    والشرط ده بيمنع: البوابة تفضل مقفولة لحد ما الفصل يبقى حقيقي.
  begin
    select not exists (
             select 1 from unnest(array['service_role','authenticated','anon']) as a(role_name)
              where pg_has_role(a.role_name::name, public.tenant_guard_ops_role(), 'MEMBER')
           ),
           format('ops_role=%s · app_roles=service_role,authenticated,anon · فصل=%s',
                  public.tenant_guard_ops_role(),
                  (select string_agg(a.role_name, ',' order by a.role_name)
                     from unnest(array['service_role','authenticated','anon']) as a(role_name)
                    where pg_has_role(a.role_name::name, public.tenant_guard_ops_role(), 'MEMBER')))
      into _ok, _detail;
  exception when others then
    _ok := null; _detail := 'غير مقيس: ' || sqlerrm;
  end;
  return query select 'app_role_separation'::text, _ok, _detail;

  -- ٨) RLS **مفعّل** على جدول المفتاح — السياسات لوحدها مش كفاية.
  begin
    select c.relrowsecurity,
           format('relrowsecurity=%s · relforcerowsecurity=%s', c.relrowsecurity, c.relforcerowsecurity)
      into _ok, _detail
      from pg_class c where c.oid = 'public.system_settings'::regclass;
  exception when others then
    _ok := null; _detail := 'غير مقيس: ' || sqlerrm;
  end;
  return query select 'settings_rls_enabled'::text, _ok, _detail;

  -- ٩) كل دور عنده صلاحية كتابة على الجدول لازم تكون مغطّى بسياسة RESTRICTIVE للكتابة.
  --    شرط واحد على 'authenticated' أو 'public' بيسيب دور تاني مكشوف.
  begin
    -- المصدر `aclexplode` مش `information_schema.role_table_grants`: الثاني بيتفلتر
    -- بحسب الدور الحالي، فدور عنده كتابة ومش مغطّى ممكن ما يبانش والفحص يعدّي.
    -- grantee = 0 يعني PUBLIC — بيتمثّل بدور اسمه 'public'.
    select not exists (
             select 1
               from pg_class c
               cross join lateral aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
               cross join lateral (
                 select case when a.grantee = 0 then 'public'
                             else (select pr.rolname from pg_roles pr where pr.oid = a.grantee) end as role_name,
                        case when a.grantee = 0 then true
                             else coalesce((select pr.rolsuper or pr.rolbypassrls from pg_roles pr where pr.oid = a.grantee), false) end as privileged
               ) g
              where c.oid = 'public.system_settings'::regclass
                and a.privilege_type in ('INSERT','UPDATE')
                and not g.privileged
                and g.role_name is distinct from pg_get_userbyid(c.relowner)
                and not exists (
                  select 1 from pg_policies pp
                   where pp.schemaname = 'public' and pp.tablename = 'system_settings'
                     and pp.permissive = 'RESTRICTIVE'
                     and pp.cmd in ('INSERT','UPDATE','ALL')
                     and (g.role_name = any(pp.roles) or 'public' = any(pp.roles))
                )
           ),
           coalesce((select string_agg(distinct g.role_name, ',' order by g.role_name)
                       from pg_class c
                       cross join lateral aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
                       cross join lateral (
                         select case when a.grantee = 0 then 'public'
                                     else (select pr.rolname from pg_roles pr where pr.oid = a.grantee) end as role_name,
                                case when a.grantee = 0 then true
                                     else coalesce((select pr.rolsuper or pr.rolbypassrls from pg_roles pr where pr.oid = a.grantee), false) end as privileged
                       ) g
                      where c.oid = 'public.system_settings'::regclass
                        and a.privilege_type in ('INSERT','UPDATE')
                        and not g.privileged
                        and g.role_name is distinct from pg_get_userbyid(c.relowner)), '(مفيش)')
      into _ok, _detail;
  exception when others then
    _ok := null; _detail := 'غير مقيس: ' || sqlerrm;
  end;
  return query select 'write_role_coverage'::text, _ok, _detail;

  -- ١٠) دور التشغيل نفسه ضيق: مابيدخلش · مش superuser · مش bypassrls.
  begin
    select (r.rolcanlogin = false and r.rolsuper = false and r.rolbypassrls = false),
           format('ops_role=%s · canlogin=%s · superuser=%s · bypassrls=%s',
                  r.rolname, r.rolcanlogin, r.rolsuper, r.rolbypassrls)
      into _ok, _detail
      from pg_roles r where r.rolname = public.tenant_guard_ops_role();
    if _ok is null then
      _ok := false; _detail := format('ops_role=%s مش موجود كدور', public.tenant_guard_ops_role());
    end if;
  exception when others then
    _ok := null; _detail := 'غير مقيس: ' || sqlerrm;
  end;
  return query select 'ops_role_narrow'::text, _ok, _detail;
end
$$;

revoke all on function public.restore_import_readiness() from public, anon, authenticated;
grant execute on function public.restore_import_readiness() to service_role;

-- البوابة: ثلاث حالات. المفتاح مفتوح **و** كل شروط الجاهزية true **و** مفيش شرط "غير مقيس".
-- "مش عارف" = مقفول. (bool_and في Postgres بتتجاهل NULL، فالسطر اللي بيعدّ الـNULL لازم يكون موجود.)
create or replace function public.restore_import_gate()
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  _flag boolean := false;
  _all_ok boolean;
  _n_unknown int;
  _n_rows int;
begin
  begin
    -- ملاحظة مقيسة (٢٠٢٦-١٢-٢٩): system_settings فيه id uuid NOT NULL، فـorder by id كان آمن.
    -- بس الحزمة مش بتعتمد على العمود ده: صف واحد بالظبط، وإلا مقفول.
    -- اللي يقرا بعدين: متعملش الافتراض ده في مكان تاني — القاعدة هنا هي «صف واحد أو مقفول».
    -- صفر صف = مقفول. أكتر من صف = غموض = مقفول. (مفيش order by id ولا ctid، فمفيش عمود مفترض.)
    select count(*) into _n_rows
      from public.system_settings
     where setting_key = 'restore_import' and tenant_id is null;
    if _n_rows = 1 then
      select lower(btrim(coalesce(setting_value->>'enabled', 'false'))) = 'true'
        into _flag
        from public.system_settings
       where setting_key = 'restore_import' and tenant_id is null;
    end if;
    _flag := coalesce(_flag, false);
  exception when others then
    _flag := false;
  end;

  begin
    select bool_and(ok), count(*) filter (where ok is null)
      into _all_ok, _n_unknown
      from public.restore_import_readiness();
  exception when others then
    return false;
  end;

  return _flag and coalesce(_all_ok, false) and coalesce(_n_unknown, 0) = 0;
end
$$;

revoke all on function public.restore_import_gate() from public, anon, authenticated;
grant execute on function public.restore_import_gate() to service_role;

-- ٢) عقد الأعمدة: كل عمود مسموح كتابته، نوعه، وهل مطلوب (NOT NULL بلا default).
--    بيرفض بصوت عالي لو الجدول مش في القائمة، أو القائمة فاضية،
--    أو الجدول مش موجود في public. مفيش "تحذير وكمّل".
-- ---------------------------------------------------------------------
create or replace function public.restore_table_contract(_tables text[])
returns table(table_name text, column_name text, data_type text, is_required boolean)
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  _bad text;
begin
  if _tables is null or cardinality(_tables) = 0 then
    raise exception 'RESTORE_CONTRACT_EMPTY: no tables requested' using errcode = '22023';
  end if;

  -- البوابة على السيرفر: مفيش تفعيل = مفيش استيراد، حتى لو النداء جه بـservice_role
  if not public.restore_import_gate() then
    raise exception 'RESTORE_IMPORT_DISABLED: مسار الاستيراد مقفول — المفتاح system_settings.restore_import.enabled مش true، أو شروط الجاهزية مش مكتملة (public.restore_import_readiness())'
      using errcode = '42501';
  end if;

  -- NULL بيمرّ من <> all() (النتيجة NULL مش true)، فلازم فحص صريح قبله
  if exists (select 1 from unnest(_tables) as t where t is null) then
    raise exception 'RESTORE_TABLE_INVALID: null table name in list' using errcode = '22023';
  end if;

  select t into _bad
    from unnest(_tables) as t
   where t <> all (public.restore_import_tables())
   limit 1;
  if _bad is not null then
    raise exception 'RESTORE_TABLE_NOT_ALLOWED: %', _bad using errcode = '42501';
  end if;

  select t into _bad
    from unnest(_tables) as t
   where not exists (
     select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'public' and c.relname = t and c.relkind in ('r','p')
   )
   limit 1;
  if _bad is not null then
    raise exception 'RESTORE_TABLE_MISSING: public.%', _bad using errcode = '42P01';
  end if;

  return query
    select c.relname::text,
           a.attname::text,
           format_type(a.atttypid, a.atttypmod)::text,
           (a.attnotnull and not a.atthasdef)
      from pg_attribute a
      join pg_class c on c.oid = a.attrelid
      join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public'
       and c.relname = any(_tables)
       and a.attnum > 0
       and not a.attisdropped
       and a.attgenerated = ''
       and a.attidentity = ''
       and a.attname not in ('tenant_id','created_at','updated_at')
     order by c.relname, a.attnum;
end
$$;

revoke all on function public.restore_table_contract(text[]) from public, anon, authenticated;
grant execute on function public.restore_table_contract(text[]) to service_role;

-- ---------------------------------------------------------------------
-- ٣) عقد المراجع: كل مفتاح أجنبي أحادي العمود من الجداول المطلوبة لجدول في public،
--    وهل الجدول الهدف فيه tenant_id (يعني لازم المرجع يكون جوّه نفس الشركة).
-- ---------------------------------------------------------------------
create or replace function public.restore_reference_contract(_tables text[])
returns table(table_name text, column_name text, target_table text, target_column text, target_has_tenant boolean)
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  _bad text;
begin
  if _tables is null or cardinality(_tables) = 0 then
    raise exception 'RESTORE_CONTRACT_EMPTY: no tables requested' using errcode = '22023';
  end if;

  -- البوابة على السيرفر: مفيش تفعيل = مفيش استيراد، حتى لو النداء جه بـservice_role
  if not public.restore_import_gate() then
    raise exception 'RESTORE_IMPORT_DISABLED: مسار الاستيراد مقفول — المفتاح system_settings.restore_import.enabled مش true، أو شروط الجاهزية مش مكتملة (public.restore_import_readiness())'
      using errcode = '42501';
  end if;

  -- NULL بيمرّ من <> all() (النتيجة NULL مش true)، فلازم فحص صريح قبله
  if exists (select 1 from unnest(_tables) as t where t is null) then
    raise exception 'RESTORE_TABLE_INVALID: null table name in list' using errcode = '22023';
  end if;

  select t into _bad
    from unnest(_tables) as t
   where t <> all (public.restore_import_tables())
   limit 1;
  if _bad is not null then
    raise exception 'RESTORE_TABLE_NOT_ALLOWED: %', _bad using errcode = '42501';
  end if;

  -- نفس فحص الجدول الغائب اللي في عقد الأعمدة: قائمة مراجع فاضية معناها استيراد بلا تحقق
  select t into _bad
    from unnest(_tables) as t
   where not exists (
     select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'public' and c.relname = t and c.relkind in ('r','p')
   )
   limit 1;
  if _bad is not null then
    raise exception 'RESTORE_TABLE_MISSING: public.%', _bad using errcode = '42P01';
  end if;

  return query
    select src.relname::text,
           sa.attname::text,
           tgt.relname::text,
           ta.attname::text,
           exists (select 1 from pg_attribute tt
                    where tt.attrelid = tgt.oid and tt.attname = 'tenant_id' and not tt.attisdropped)
      from pg_constraint con
      join pg_class src on src.oid = con.conrelid
      join pg_namespace sn on sn.oid = src.relnamespace
      join pg_class tgt on tgt.oid = con.confrelid
      join pg_namespace tn on tn.oid = tgt.relnamespace
      join pg_attribute sa on sa.attrelid = src.oid and sa.attnum = con.conkey[1]
      join pg_attribute ta on ta.attrelid = tgt.oid and ta.attnum = con.confkey[1]
     where con.contype = 'f'
       and cardinality(con.conkey) = 1
       and sn.nspname = 'public'
       and tn.nspname = 'public'
       and src.relname = any(_tables)
       and sa.attname <> 'tenant_id';
end
$$;

revoke all on function public.restore_reference_contract(text[]) from public, anon, authenticated;
grant execute on function public.restore_reference_contract(text[]) to service_role;

-- ---------------------------------------------------------------------
-- ---------------------------------------------------------------------
-- ٣-ب) دور التشغيل + العملية المسمّاة للتعبئة.
--     التصريح بالتعبئة **إيجابي**: «إنت عضو في دور التشغيل؟» — مش «إنت مالكش هوية؟».
--     `current_user` بيتغيّر بـ`SET ROLE` بس، و`SET ROLE` محتاج عضوية — فدور التطبيق
--     (`service_role`) مش قادر يتحوّل لدور التشغيل ولا يزوّر التصريح.
--     والدور نفسه في صف إعدادات (مش مخبوز في الدالة) عشان الاستثناء مايموتش في مكان مش باين.
-- ---------------------------------------------------------------------
create table if not exists public.tenant_guard_config (
  key        text primary key,
  value      text not null,
  updated_at timestamptz not null default now()
);
-- دور تشغيل ضيق مخصص: بيتعمل هنا، عشان مايبقاش الاعتماد على `postgres`
-- (اللي هو superuser + bypassrls + canlogin، وده مش دور تعبئة ضيق).
do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'nazra_guard_ops') then
    execute 'create role nazra_guard_ops nologin nosuperuser nobypassrls nocreatedb nocreaterole noinherit';
    insert into public.tenant_guard_config(key, value) values ('ops_role_created', 't')
    on conflict (key) do update set value = 't';
  else
    -- الدور كان موجود قبل الحزمة: الرجوع مايشيلهوش (مش بتاعنا).
    insert into public.tenant_guard_config(key, value) values ('ops_role_created', 'f')
    on conflict (key) do nothing;
  end if;
  -- المالك (postgres) عضو فيه: هو اللي بيشغّل الترحيل وبيستدعي fill_tenant_id.
  execute 'grant nazra_guard_ops to postgres';
end $$;

insert into public.tenant_guard_config(key, value)
values ('ops_role', 'nazra_guard_ops')
on conflict (key) do nothing;
revoke all on table public.tenant_guard_config from public, anon, authenticated, service_role;
-- طبقة تانية تحت المنحة: الجدول ده جذر ثقة الحارس (اسم دور التشغيل + بصمات الكائنات).
-- RLS مفعّل بلا سياسات = منع كامل لغير المالك، فلو المنحة اتزحلقت بعدين الجدول يفضل مقفول.
alter table public.tenant_guard_config enable row level security;

create or replace function public.tenant_guard_ops_role()
returns name
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
  select coalesce(
           (select value from public.tenant_guard_config where key = 'ops_role'),
           'postgres'
         )::name
$$;
-- القارئ نفسه متاح للكل عن قصد: بيرجّع اسم دور وبس، ومحتاجه الحارس عشان يفحص العضوية
-- باسم المستدعي (الحارس INVOKER). لو كان مسحوب، أي دور غير postgres هيتوقف بـ
-- «permission denied for function» بدل رسالة الرفض المقصودة — رفض لسبب غلط.
grant execute on function public.tenant_guard_ops_role() to public;

-- تحذيرات (مش شروط جاهزية): مبتقفلش البوابة، بس مبتسكتش.
create or replace function public.restore_import_warnings()
returns table(warning text, detail text)
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
  with r as (
    select public.tenant_guard_ops_role() as ops_role
  )
  select 'ops_role_is_default'::text,
         format('ops_role=%s — الافتراضي اللي بيعمله التركيب. الإنتاج يقدر يحط دور تشغيل أضيق باسمه', r.ops_role)
    from r
   where r.ops_role = 'nazra_guard_ops'
  union all
  -- صفوف موجودة قبل الحارس وبلا شركة: بتفضل NULL، ومفيش مسار بيعبّيها غير العملية المسمّاة.
  select 'unattributed_rows'::text,
         format('%s صف بلا شركة في جداول الاستيراد الثمانية — التعبئة بتمرّ من fill_tenant_id بس، ومفيش تعبئة تلقائية',
                (select count(*) from public.chart_of_accounts      where tenant_id is null)
              + (select count(*) from public.product_categories   where tenant_id is null)
              + (select count(*) from public.customer_categories  where tenant_id is null)
              + (select count(*) from public.system_settings      where tenant_id is null and setting_key is distinct from 'restore_import')
              + (select count(*) from public.warehouses           where tenant_id is null)
              + (select count(*) from public.custom_roles         where tenant_id is null)
              + (select count(*) from public.fiscal_periods       where tenant_id is null)
              + (select count(*) from public.company_settings     where tenant_id is null))
  union all
  select 'ops_role_over_privileged'::text,
         format('ops_role=%s عنده %s — دور التشغيل مش محتاج صلاحية على مستوى القاعدة', r.ops_role,
                concat_ws('+', case when pg.rolbypassrls then 'BYPASSRLS' end,
                               case when pg.rolsuper then 'SUPERUSER' end))
    from r join pg_roles pg on pg.rolname = r.ops_role::text
   where pg.rolbypassrls or pg.rolsuper
$$;
revoke all on function public.restore_import_warnings() from public, anon, authenticated;
grant execute on function public.restore_import_warnings() to service_role;


-- العملية المسمّاة: المسار الوحيد المسموح للتعبئة من التطبيق/الأدوات.
-- SECURITY DEFINER مالكها postgres ⇒ `current_user` جوّاها = postgres ⇒ الحارس بيسمح.
-- EXECUTE مسحوب من كل أدوار التطبيق ⇒ مفيش تعبئة من `service_role`.
create or replace function public.fill_tenant_id(_table regclass, _id uuid, _tenant uuid)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  _n integer;
begin
  if _tenant is null then
    raise exception 'FILL_TENANT_ID: _tenant مطلوب' using errcode = '22023';
  end if;
  -- الشركة: موجودة **ونشطة**. «موجودة» لوحدها مش تحقق — شركة موقوفة مش مكان صف.
  perform 1 from public.tenants where id = _tenant and is_active;
  if not found then
    raise exception 'FILL_TENANT_ID: الشركة % مش موجودة أو مش نشطة — مفيش تعبئة', _tenant
      using errcode = '23503';
  end if;
  if _table::oid not in (
    select c.oid from pg_class c
     where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
  ) then
    raise exception 'FILL_TENANT_ID: % مش جدول عادي في public — الدالة دي بتشتغل على جداول بس', _table
      using errcode = '42501';
  end if;
  if not exists (
    select 1 from pg_attribute
     where attrelid = _table and attname = 'id' and attnum > 0 and not attisdropped
  ) then
    raise exception 'FILL_TENANT_ID: % مفيهاش عمود id — استخدم المسار المناسب للجدول', _table
      using errcode = '42703';
  end if;
  -- صف مفتاح البوابة (system_settings.restore_import) عايش في نفس الجدول ومقصود يبقى بلا شركة.
  -- تعبئته بتقفل البوابة بصمت (البوابة بتقرا صفوف tenant_id NULL). فبنيستثناه هنا،
  -- في أي مسار بيستدعي الدالة — مش في fix_seed بس.
  if _table = 'public.system_settings'::regclass and exists (
    select 1 from public.system_settings
     where id = _id and setting_key = 'restore_import'
  ) then
    raise exception 'FILL_TENANT_ID: صف مفتاح البوابة (restore_import) مستثنى — تعبئته بتقفل مسار الاستيراد'
      using errcode = '42501';
  end if;
  execute format('update %s set tenant_id = $1 where id = $2 and tenant_id is null', _table)
    using _tenant, _id;
  get diagnostics _n = row_count;
  raise notice 'FILL_TENANT_ID: table=% id=% tenant=% rows=%', _table, _id, _tenant, _n;
  return _n;
end
$$;
revoke all on function public.fill_tenant_id(regclass, uuid, uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.fill_tenant_id(regclass, uuid, uuid) to nazra_guard_ops;

-- نفس العملية على مستوى الجدول (تعبئة كل الصفوف اللي بلا شركة) — المسار اللي بيستدعيه
-- supabase/repairs/fix_seed.sql بدل `UPDATE … SET tenant_id` المباشر.
create or replace function public.fill_tenant_id(_table regclass, _tenant uuid)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  _n integer;
begin
  if _tenant is null then
    raise exception 'FILL_TENANT_ID: _tenant مطلوب' using errcode = '22023';
  end if;
  perform 1 from public.tenants where id = _tenant and is_active;
  if not found then
    raise exception 'FILL_TENANT_ID: الشركة % مش موجودة أو مش نشطة — مفيش تعبئة', _tenant
      using errcode = '23503';
  end if;
  if _table::oid not in (
    select c.oid from pg_class c
     where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
  ) then
    raise exception 'FILL_TENANT_ID: % مش جدول عادي في public — الدالة دي بتشتغل على جداول بس', _table
      using errcode = '42501';
  end if;
  if not exists (
    select 1 from pg_attribute
     where attrelid = _table and attname = 'tenant_id' and attnum > 0 and not attisdropped
  ) then
    raise exception 'FILL_TENANT_ID: % مفيهاش عمود tenant_id', _table using errcode = '42703';
  end if;
  -- استثناء صف مفتاح البوابة: عايش في system_settings ومقصود يبقى بلا شركة.
  -- تعبئته بتخلي البوابة تقرا صفر صف ⇒ مقفولة، وsettings_single_row يفضل أخضر (صفر بيعدّي).
  if _table = 'public.system_settings'::regclass then
    execute 'update public.system_settings set tenant_id = $1 where tenant_id is null
               and setting_key is distinct from ''restore_import''' using _tenant;
  else
    execute format('update %s set tenant_id = $1 where tenant_id is null', _table) using _tenant;
  end if;
  get diagnostics _n = row_count;
  raise notice 'FILL_TENANT_ID: table=% tenant=% rows=%', _table, _tenant, _n;
  return _n;
end
$$;
revoke all on function public.fill_tenant_id(regclass, uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.fill_tenant_id(regclass, uuid) to nazra_guard_ops;

-- ---------------------------------------------------------------------
-- ٤) حارس عدم تغيير الشركة.
--    نفس نمط الحراس الموجودين (SECURITY DEFINER + search_path ثابت + RAISE EXCEPTION بكود).
--    ملاحظة مهمة: الحارس ده بيمنع تغيير tenant_id على صف موجود، وده اللي بيمنع
--    "نقل" صف من شركة لشركة عبر UPDATE. الحذف/الإدخال مش متأثرين.
-- ---------------------------------------------------------------------
-- SECURITY INVOKER مقصود: `current_user` جوّه دالة DEFINER بيرجّع مالك الدالة مش المستدعي،
-- ففحص الدور لازم يتنفّذ بصلاحية المستدعي عشان يقول الحقيقة. الكتابة في audit_trail
-- محتاجة INSERT للدور ده — `postgres` عنده، وأي دور تشغيل تاني لازم يتدّى الصلاحية دي.
create or replace function public.prevent_tenant_reassignment()
returns trigger
language plpgsql
set search_path = pg_catalog, public, pg_temp
as $$
declare
  _record_id uuid;
  _h         text;
  _pk_cols   text;
  _c         text;
  _key_txt   text;
  _tz        text;
begin
  -- ١) أي تغيير على صف **مالك أصلًا** لشركة مرفوض: قيمة -> قيمة، أو قيمة -> NULL.
  --    (NULL -> NULL مش تغيير، فبيمرّ.)
  if old.tenant_id is not null and new.tenant_id is distinct from old.tenant_id then
    raise exception 'TENANT_REASSIGNMENT_BLOCKED: %.tenant_id cannot change (% -> %)',
      tg_table_name, old.tenant_id, new.tenant_id
      using errcode = '42501';
  end if;

  -- ٢) تعبئة (NULL -> قيمة): مسار الـseed الشرعي (supabase/repairs/fix_seed.sql، البند ٣)،
  --    **لوظائف التشغيل بس**. التصريح مش عام للدور: لو فيه مستخدم تطبيق في السياق
  --    (auth.uid() مش فاضي) التعبئة بتترفض — عشان مين اللي بيقول «دي ملكيتي» يبقى معروف.
  if old.tenant_id is null and new.tenant_id is not null then
    -- تصريح إيجابي: عضوية في دور التشغيل. `SET ROLE` محتاج عضوية، فمفيش تزوير.
    if not pg_has_role(current_user, public.tenant_guard_ops_role(), 'MEMBER') then
      raise exception 'TENANT_FILL_NOT_AUTHORIZED: %.tenant_id fill من الدور % — لازم عضوية في دور التشغيل %',
        tg_table_name, current_user, public.tenant_guard_ops_role()
        using errcode = '42501';
    end if;

    -- حزام إضافي: لو فيه مستخدم تطبيق في السياق، التعبئة مرفوضة حتى لو الدور تشغيلي.
    if auth.uid() is not null then
      raise exception 'TENANT_FILL_BY_APP_USER_BLOCKED: %.tenant_id fill من مستخدم تطبيق (uid=%) — التعبئة وظيفة تشغيل مش إجراء مستخدم',
        tg_table_name, auth.uid()
        using errcode = '42501';
    end if;

    -- سجل إلزامي لكل تعبئة، في `audit_trail` — المكان اللي بيتسأل فيه «مين غيّر الصف ده؟».
    -- مكان واحد لكل التعبئات، و`user_id` = auth.uid() (NULL في تعبئة وظائف التشغيل،
    -- زي `track_changes` بالظبط) بدل معرّف وهمي.
    -- لو الكتابة فشلت، التعبئة نفسها بتفشل — سجل بيسقط بصمت ديكور.
    -- `record_id` = مفتاح الصف، **مش محتواه**: المحتوى بيتغيّر (document_counters عدّاد)،
    -- و`to_jsonb(timestamptz)::text` بيتأثر بـTimeZone بتاع الجلسة، فبصمة المحتوى مش ثابتة.
    select string_agg(a.attname, ',' order by a.attnum) into _pk_cols
      from pg_index i
      join pg_attribute a on a.attrelid = i.indrelid and a.attnum = any(i.indkey)
     where i.indrelid = tg_relid and i.indisprimary;

    _record_id := null;
    if _pk_cols = 'id' then
      -- ٩٦ من ١٠٠: المفتاح هو `id` من نوع uuid — بنكتب القيمة نفسها، فالسجل بيشاور على الصف بجد.
      begin
        _record_id := nullif(to_jsonb(new) ->> 'id', '')::uuid;
      exception when others then
        _record_id := null;
      end;
    end if;

    if _record_id is null then
      -- التوقيت لازم UTC عشان البصمة متتغيّرش من جلسة لجلسة.
      -- بنحفظ التوقيت الأصلي ونرجّعه: set_config(..., true) بيمتد لآخر المعاملة،
      -- فمن غير الرجوع، معاملة المتصل كلها تفضل شغالة بـUTC من غير ما حد يعرف.
      _tz := current_setting('TimeZone');
      perform set_config('timezone', 'UTC', true);
      if _pk_cols is not null then
        -- ٣ جداول بمفتاح مركّب/مسمّى غير id:
        --   _backfill_20261205_sales_role(user_role_id) · invoice_events(event_id) ·
        --   document_counters(tenant_id, prefix, doc_year)
        _key_txt := null;
        foreach _c in array string_to_array(_pk_cols, ',') loop
          _key_txt := coalesce(_key_txt || '|', '') || coalesce(to_jsonb(new) ->> _c, '');
        end loop;
        _h := md5(tg_table_name || ':' || _key_txt);
      else
        -- جدول واحد بلا PK خالص: repair_metrics_snapshot. الحد صريح — البصمة من المحتوى،
        -- ثابتة بشرط UTC، وبتتغيّر لو الصف نفسه اتغيّر. مفيش مفتاح نحسب منه.
        _h := md5(tg_table_name || ':' || (to_jsonb(new) - 'tenant_id')::text);
      end if;
      _record_id := (substr(_h,1,8)||'-'||substr(_h,9,4)||'-'||substr(_h,13,4)||'-'||substr(_h,17,4)||'-'||substr(_h,21,12))::uuid;
      perform set_config('timezone', _tz, true);
    end if;

    insert into public.audit_trail(tenant_id, user_id, table_name, record_id, operation,
                                   before_value, after_value, changed_fields)
    values (new.tenant_id,
            auth.uid(),
            tg_table_name,
            _record_id,
            'UPDATE',
            jsonb_build_object('tenant_id', null),
            jsonb_build_object('tenant_id', new.tenant_id, 'db_role', current_user),
            array['tenant_id']);
  end if;

  return new;
end
$$;

revoke all on function public.prevent_tenant_reassignment() from public, anon, authenticated;

-- ٥) التريجر على كل جدول في public فيه عمود tenant_id.
--    BEFORE UPDATE OF tenant_id — مش بيكلّف حاجة على أي UPDATE مش بيلمس العمود ده.
do $$
declare
  _table text;
  _made  int := 0;
begin
  for _table in
    select c.relname
      from pg_class c
      join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public'
       and c.relkind in ('r','p')
       and exists (select 1 from pg_attribute a
                    where a.attrelid = c.oid and a.attname = 'tenant_id'
                      and a.attnum > 0 and not a.attisdropped)
     order by c.relname
  loop
    execute format('drop trigger if exists zz_prevent_tenant_reassignment on public.%I', _table);
    execute format('create trigger zz_prevent_tenant_reassignment before update of tenant_id on public.%I for each row execute function public.prevent_tenant_reassignment()', _table);
    _made := _made + 1;
  end loop;
  raise notice 'TENANT_GUARD_TRIGGERS_CREATED=%', _made;
end
$$;

-- ٥-ب) سياسات RESTRICTIVE على public.system_settings — **أربعة كائنات** بأسماء المنشورة
--       الحقيقية (مقروءة من pg_policies على المنشورة، مش مخترعة):
--         system_settings_tenant_restrict_select  SELECT  using
--         system_settings_tenant_restrict_insert  INSERT  with check
--         system_settings_tenant_restrict_update  UPDATE  using + with check
--         system_settings_tenant_restrict_delete  DELETE  using
--       كلها `as restrictive to anon, authenticated` وتعبيرها `(tenant_id = get_current_tenant())`.
--
--       **الكائنات أربعة والشرط (٦ في الفحص) بيسأل عن تلاتة** — الفرق مقصود: سؤال الشرط
--       «إيه اللي بيمنع الكتابة عبر المستأجرين» (INSERT/UPDATE/PERMISSIVE مفتوحة)، والحذف
--       مش جوّاه؛ لكن غياب سياسة DELETE على قاعدة نضيفة معناها مستأجر يمسح إعدادات مستأجر
--       تاني. فالكائن بيتعمل، والشرط مايتوسّعش.
--
--       تماثل مع الرجوع: الموجود بالاسم **مش بيتلمس** (idempotent على المنشورة، اللي فيها
--       الأربعة أصلًا)، واللي إحنا عملناه بيتسجّل بمفتاح `created:policy:<name>` — والرجوع
--       بيسقط اللي عليه مفتاح بس. سياسة كانت موجودة قبل الحزمة مالهاش مفتاح ⇒ مايتشالش.
do $$
declare
  _made text[] := '{}';
  _kept text[] := '{}';
  _r record;
  _now int;
begin
  if to_regclass('public.system_settings') is null then
    raise notice 'POLICIES_SKIPPED_NO_SETTINGS_TABLE: مفيش public.system_settings — مفيش سياسات تتزرع';
    return;
  end if;

  for _r in
    select * from (values
      ('system_settings_tenant_restrict_select','SELECT','(tenant_id = get_current_tenant())', null::text),
      ('system_settings_tenant_restrict_insert','INSERT', null, '(tenant_id = get_current_tenant())'),
      ('system_settings_tenant_restrict_update','UPDATE','(tenant_id = get_current_tenant())','(tenant_id = get_current_tenant())'),
      ('system_settings_tenant_restrict_delete','DELETE','(tenant_id = get_current_tenant())', null)
    ) v(n,c,q,w)
  loop
    if exists (select 1 from pg_policies
                where schemaname = 'public' and tablename = 'system_settings' and policyname = _r.n) then
      _kept := _kept || _r.n;
    else
      execute format(
        'create policy %I on public.system_settings as restrictive for %s to anon, authenticated%s%s',
        _r.n, _r.c,
        case when _r.q is not null then ' using ' || _r.q else '' end,
        case when _r.w is not null then ' with check ' || _r.w else '' end);
      insert into public.tenant_guard_config(key, value)
      values ('created:policy:' || _r.n, 't')
      on conflict (key) do update set value = 't', updated_at = now();
      -- بصمة تعريف السياسة اللي **إحنا** عملناها: الرجوع بيقارن بيها قبل ما يشيلها.
      -- `coalesce(qual,'')` و`coalesce(with_check,'')` قبل الـmd5 — NULL مش بيدخل الهاش.
      insert into public.tenant_guard_config(key, value)
      select 'fp:policy:' || _r.n,
             md5(p.permissive || '|' || array_to_string(p.roles, ',') || '|' || p.cmd
                 || '|' || coalesce(p.qual, '') || '|' || coalesce(p.with_check, ''))
        from pg_policies p
       where p.schemaname = 'public' and p.tablename = 'system_settings' and p.policyname = _r.n
      on conflict (key) do update set value = excluded.value, updated_at = now();
      _made := _made || _r.n;
    end if;
  end loop;

  select count(*) into _now from pg_policies
   where schemaname = 'public' and tablename = 'system_settings' and permissive = 'RESTRICTIVE';
  raise notice 'POLICIES_CREATED=%', coalesce(nullif(array_to_string(_made, ','), ''), '(none)');
  raise notice 'POLICIES_KEPT_EXISTING=%', coalesce(nullif(array_to_string(_kept, ','), ''), '(none)');
  raise notice 'POLICIES_RESTRICTIVE_NOW=%', _now;
end $$;

-- ٦) بصمات الكائنات اللي الحزمة عملتها — الرجوع بيقارن بيها قبل أي DROP.
--    ده بيشمل **جدول الإعدادات نفسه**: الرجوع كان بيحذفه بلا أي تحقق من هويته.
insert into public.tenant_guard_config(key, value)
select 'fp:table:tenant_guard_config',
       md5(c.relkind::text || '|' || coalesce((
             select string_agg(a.attname || ':' || format_type(a.atttypid, a.atttypmod)
                               || ':' || a.attnotnull::text, ',' order by a.attnum)
               from pg_attribute a
              where a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped), ''))
  from pg_class c
 where c.oid = 'public.tenant_guard_config'::regclass
on conflict (key) do update set value = excluded.value, updated_at = now();

--    كائن بنفس الاسم بتعريف مختلف = مش بتاعنا، والرجوع بيقف بدل ما يمسح شغل حد تاني.
--
--    **البصمة بتتحسب من إيه بالحرف** (ونفس التعبير في ملف الرجوع، لازم يفضلوا متطابقين):
--      md5( signature || '|' || proconfig || '|' || prosecdef || '|' || provolatile
--           || '|' || proisstrict || '|' || prosrc )
--    - signature = p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')'
--      ⇒ اسم غير مؤهَّل + أنواع الوسائط. **مش `oid::regprocedure::text`**: دي بترسم الاسم
--      بالسكيما لما تكون مش مرئية وبدونها لما تكون مرئية، فالبصمة كانت بتتغيّر مع `search_path`
--      بتاع الجلسة، والرجوع كان بيرفض بـ«مفيش بصمة» وهو شغّال صح.
--    - proconfig = كلاسات SET (search_path …) مفكوكة نص. ثابت.
--    - prosecdef / provolatile / proisstrict ⇒ خصائص الأمان والسلوك. **مهمة**: تغيير
--      `security definer` أو `search_path` مش بيلمس prosrc، فالبصمة لازم تشوفهم.
--    - prosrc = نص جسم الدالة.
--    **مش داخل البصمة عن قصد:** OID · proowner (المالك) · ACL · اسم schema الحالي للجلسة.
--    دي اللي بتتغيّر من بيئة لبيئة، ولو دخلت كان الرجوع هيرفض في كل بيئة ومحدش هيعرف ليه.
select set_config('search_path', 'pg_catalog, public', true);

insert into public.tenant_guard_config(key, value)
select 'fp:' || (p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')'),
       md5(
         (p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')')
         || '|' || coalesce(array_to_string(p.proconfig, ','), '')
         || '|' || p.prosecdef::text
         || '|' || p.provolatile::text
         || '|' || p.proisstrict::text
         || '|' || p.prosrc
       )
  from pg_proc p
 where p.pronamespace = 'public'::regnamespace
   and p.proname in ('restore_import_tables','restore_table_contract','restore_reference_contract',
                     'restore_import_gate','restore_import_readiness','prevent_tenant_reassignment',
                     'fill_tenant_id','tenant_guard_ops_role','restore_import_warnings')
on conflict (key) do update set value = excluded.value, updated_at = now();

do $$
declare _n int;
begin
  select count(*) into _n from public.tenant_guard_config where key like 'fp:%';
  raise notice 'TENANT_GUARD_FINGERPRINTS=%', _n;
end $$;


-- =====================================================================
-- تحقق بعد التنفيذ — **مش تعليق**: الملف المرافق verify_tenant_guard.sql (نفس الـPR) هو الفحص اللي
-- البوابة بتشغّله كل مرة (الاستعلامين ١ و٢ لازم يرجعوا صفر صف).
-- للتوضيح، نفس الفحوصات:
--
--   -- أ) الدوال التلاتة موجودة
--   select proname from pg_proc
--    where pronamespace = 'public'::regnamespace
--      and proname in ('restore_import_tables','restore_table_contract',
--                      'restore_reference_contract','prevent_tenant_reassignment');
--   -- متوقع: ٤ صفوف
--
--   -- ب) عدد التريجرات = عدد جداول public اللي فيها tenant_id
--   select count(*) from pg_trigger where tgname = 'zz_prevent_tenant_reassignment' and not tgisinternal;
--
--   -- ج) العقد بيرفض فعلاً (لازم يرمي استثناء، مش يرجع صفر صف)
--   select * from public.restore_table_contract(array['audit_trail']);   -- RESTORE_TABLE_NOT_ALLOWED
--   select * from public.restore_table_contract(array['customers']);     -- أعمدة customers
--
--   -- د) الحارس بيمنع فعلاً (على كلستر محلي، مش المنشورة)
--   --    update public.customers set tenant_id = gen_random_uuid() where id = (select id from public.customers limit 1);
--   --    متوقع: TENANT_REASSIGNMENT_BLOCKED
--
--   -- هـ) صفر تغيير في البيانات: نفس بصمة الصفوف قبل/بعد.
-- =====================================================================

commit;
