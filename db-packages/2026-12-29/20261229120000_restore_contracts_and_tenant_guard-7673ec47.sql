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
-- النطاق: DDL بس. صفر تغيير في بيانات موجودة.
--        ٣ دوال جديدة + تريجر واحد لكل جدول فيه tenant_id في public.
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
begin
  if new.tenant_id is distinct from old.tenant_id then
    raise exception 'TENANT_REASSIGNMENT_BLOCKED: %.tenant_id cannot change (% -> %)',
      tg_table_name, old.tenant_id, new.tenant_id
      using errcode = '42501';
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
