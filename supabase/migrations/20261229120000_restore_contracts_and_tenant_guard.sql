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
--   أثر الأقفال: CREATE TRIGGER بياخد SHARE ROW EXCLUSIVE على الجدول، و١٠٠ تريجر في معاملة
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
--   والـ٨٧ تريجر اللي اسمها `set_tenant_id_default` وظيفتها **تعبئة** الخانة لو فاضية،
--   مش **منع** تغييرها. الفرق مهم: حد يشوف ٨٧ تريجر ويفتكر إن الحماية موجودة وهي مش موجودة.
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
--      DROP للـ١٠٠ تريجر والأربع دوال — والفحص المرافق هيفشل بعدها، **وده الإنذار مش عيب**.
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
--   `audit_trail.tenant_id` عليه FK لـ`tenants(id)` ⇒ **الشركة لازم تكون موجودة قبل التعبئة**. ترتيب إلزامي.
--
-- النطاق: DDL بس. صفر تغيير في بيانات موجودة.
--        ست دوال جديدة (٦) + تريجر واحد لكل جدول فيه tenant_id في public (١٠٠ وقت الكتابة).
--        الستة بالاسم والدور:
--          restore_import_tables()        مصدر قائمة الجداول الـ٣٨        — مسار الاستيراد
--          restore_table_contract(text[])  عقد الأعمدة                    — مسار الاستيراد
--          restore_reference_contract(text[]) عقد المراجع                 — مسار الاستيراد
--          restore_import_gate()          قرار التفعيل                    — مسار الاستيراد
--          restore_import_readiness()     شروط الجاهزية                   — مسار الاستيراد (البوابة بتناديها)
--          prevent_tenant_reassignment()  حارس عدم تغيير الشركة           — حارس، مش على مسار الاستيراد
--        الممنوح لـservice_role: خمسة (كل ما عدا prevent_tenant_reassignment، اللي عليها REVOKE ALL).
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
create or replace function public.restore_import_tables()
returns text[]
language sql
immutable
set search_path = public, pg_temp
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
set search_path = public, pg_temp
as $$
declare
  _ok boolean;
  _detail text;
  _names text;
begin
  -- ١) الـRPCs موجودة بالتوقيعات المتوقعة
  begin
    select bool_and(to_regprocedure(sig) is not null),
           coalesce(string_agg(case when to_regprocedure(sig) is null then sig end, ', '), '(كلها موجودة)')
      into _ok, _detail
      from (values ('public.restore_import_tables()'),
                   ('public.restore_table_contract(text[])'),
                   ('public.restore_reference_contract(text[])'),
                   ('public.prevent_tenant_reassignment()')) as x(sig);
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

  -- ٥) صف المفتاح واحد بالكتير — التكرار بـtenant_id NULL ممكن (NULL ≠ NULL في unique)
  begin
    select count(*) <= 1, format('%s صف بـtenant_id NULL', count(*))
      into _ok, _detail
      from public.system_settings
     where setting_key = 'restore_import' and tenant_id is null;
  exception when others then
    _ok := null; _detail := 'غير مقيس: ' || sqlerrm;
  end;
  return query select 'settings_single_row'::text, _ok, _detail;

  -- ٦) جذر ثقة البوابة: صفوف tenant_id NULL في system_settings محجوبة عن authenticated
  --    بسياسات RESTRICTIVE على الجدول. لو غابت، أي admin في أي شركة يزرع صف enabled=true
  --    ويتحكم في البوابة — البوابة ساعتها بتحرس نفسها.
  --    القياس هنا كتالوجي (الدالة STABLE، و SET ROLE مش مسموح جواها).
  --    القياس الفعلي بصلاحية authenticated مكانه verify_tenant_guard.sql.
  begin
    -- شرط السياسة: RESTRICTIVE · تشمل authenticated أو public · وشرطها بيذكر tenant_id
    -- (سياسة with_check = true مش بتمنع حاجة) · وcmd = 'ALL' بيتعدّ زي INSERT/UPDATE.
    select
      count(*) filter (where permissive = 'RESTRICTIVE'
                         and ('authenticated' = any(roles) or 'public' = any(roles))
                         and cmd in ('INSERT','ALL')
                         and coalesce(with_check,'') ilike '%tenant_id%') >= 1
      and
      count(*) filter (where permissive = 'RESTRICTIVE'
                         and ('authenticated' = any(roles) or 'public' = any(roles))
                         and cmd in ('UPDATE','ALL')
                         and (coalesce(qual,'') ilike '%tenant_id%'
                              or coalesce(with_check,'') ilike '%tenant_id%')) >= 1,
      format('insert=%s · update=%s (RESTRICTIVE على authenticated/public بشرط tenant_id)',
             count(*) filter (where permissive = 'RESTRICTIVE'
                                and ('authenticated' = any(roles) or 'public' = any(roles))
                                and cmd in ('INSERT','ALL')),
             count(*) filter (where permissive = 'RESTRICTIVE'
                                and ('authenticated' = any(roles) or 'public' = any(roles))
                                and cmd in ('UPDATE','ALL')))
      into _ok, _detail
      from pg_policies
     where schemaname = 'public' and tablename = 'system_settings';
  exception when others then
    _ok := null; _detail := 'غير مقيس: ' || sqlerrm;
  end;
  return query select 'settings_isolation'::text, _ok, _detail;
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
set search_path = public, pg_temp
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
set search_path = public, pg_temp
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
set search_path = public, pg_temp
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
-- ٤) حارس عدم تغيير الشركة.
--    نفس نمط الحراس الموجودين (SECURITY DEFINER + search_path ثابت + RAISE EXCEPTION بكود).
--    ملاحظة مهمة: الحارس ده بيمنع تغيير tenant_id على صف موجود، وده اللي بيمنع
--    "نقل" صف من شركة لشركة عبر UPDATE. الحذف/الإدخال مش متأثرين.
-- ---------------------------------------------------------------------
create or replace function public.prevent_tenant_reassignment()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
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
            jsonb_build_object('tenant_id', new.tenant_id, 'db_role', session_user),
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
