-- =====================================================================
-- verify_tenant_guard.sql — فحص البوابة لحزمة 20261229120000_restore_contracts_and_tenant_guard
-- قراءة فقط. يتشغّل **كل مرة** بعد أي ترحيل، مش مرة واحدة.
--
-- بيتنفّذ بـ: psql -v ON_ERROR_STOP=1 -f verify_tenant_guard.sql
-- الفحص **بيرمي** لو فيه نقص، فالكود بيرجع غير صفر لوحده — مش محتاج رانر بيقرا المخرجات.
--   FAIL_MISSING_TRIGGER  : جدول فيه tenant_id ومفيهوش الحارس (أو التريجر موجود على دالة تانية)
--   FAIL_MISSING_FUNCTION : دالة من دوال الحزمة ناقصة، أو موجودة بتوقيع مختلف
--
-- **الفحص ده بيفشل على بيئة مفيهاش الحزمة — وده هو المطلوب.** مفيش وضع "تخطّي بأدب":
-- على قاعدة لسه مترحّلة، البوابة لازم توقف، مش تعدّي بهدوء.
-- الاستعلامات ٣ و٤ تقارير (NOTICE) وبتفترض إن الدالة موجودة، لأن ١ و٢ بيرموا قبلها لو مش موجودة.
-- =====================================================================

-- ١) جداول فيها tenant_id ومفيهاش الحارس
do $$
declare _n int; _names text;
begin
  select count(*), string_agg(c.relname, ', ' order by c.relname) into _n, _names
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public'
     and c.relkind in ('r','p')
     and exists (select 1 from pg_attribute a
                  where a.attrelid = c.oid and a.attname = 'tenant_id'
                    and a.attnum > 0 and not a.attisdropped)
     and not exists (select 1 from pg_trigger t
                      where t.tgrelid = c.oid
                        and t.tgname = 'zz_prevent_tenant_reassignment'
                        and not t.tgisinternal
                        and t.tgfoid = to_regprocedure('public.prevent_tenant_reassignment()'));
  if coalesce(_n, 0) > 0 then
    raise exception 'FAIL_MISSING_TRIGGER: % جدول بلا حارس — %', _n, _names;
  end if;
  raise notice 'OK_MISSING_TRIGGER: صفر جدول بلا حارس';
end $$;

-- ٢) كائنات الحزمة الناقصة — **بالتوقيع** مش بالاسم
do $$
declare _n int; _names text;
begin
  select count(*), string_agg(x.sig, ', ' order by x.sig) into _n, _names
    from (values ('public.restore_import_tables()'),
                 ('public.restore_table_contract(text[])'),
                 ('public.restore_reference_contract(text[])'),
                 ('public.prevent_tenant_reassignment()')) as x(sig)
   where to_regprocedure(x.sig) is null;
  if coalesce(_n, 0) > 0 then
    raise exception 'FAIL_MISSING_FUNCTION: % دالة ناقصة أو بتوقيع مختلف — %', _n, _names;
  end if;

  raise notice 'OK_MISSING_FUNCTION: الدوال الأربعة موجودة بتوقيعها الصحيح';

  -- الصلاحية مش الوجود: الدالة ممكن تبقى موجودة وservice_role مش قادر ينفّذها
  if not exists (select 1 from pg_roles where rolname = 'service_role') then
    raise exception 'FAIL_MISSING_GRANT: الدور service_role مش موجود في القاعدة دي';
  end if;
  if not has_function_privilege('service_role', 'public.restore_table_contract(text[])', 'execute')
     or not has_function_privilege('service_role', 'public.restore_reference_contract(text[])', 'execute')
     or not has_function_privilege('service_role', 'public.restore_import_tables()', 'execute') then
    raise exception 'FAIL_MISSING_GRANT: service_role مش قادر ينفّذ دوال الاستيراد';
  end if;
  raise notice 'OK_SERVICE_ROLE_GRANT: service_role بيقدر ينفّذ التلاتة';
end $$;

-- ٢ب) تطابق قائمة الاستيراد: قائمة SQL مقابل قائمة مثبّتة هنا.
--      القائمة المثبّتة هي نسخة من ALLOWED_TABLES + SENSITIVE_TABLES في
--      supabase/functions/restore-backup/index.ts وقت المراجعة (٢٠٢٦-١٢-٢٩، ٣٨ جدول).
--      أي تغيير في أي ناحية لازم يتعمله في الاتنين في نفس الـPR، وإلا الفحص بيرمي.
do $$
declare
  _pinned text[] := array[
    'customers','customer_addresses','customer_categories','customer_notes',
    'customer_communications','customer_reminders','suppliers','supplier_notes',
    'products','product_categories','product_variants','product_stock','warehouses',
    'quotations','quotation_items','sales_orders','sales_order_items','invoices',
    'invoice_items','payments','purchase_orders','purchase_order_items',
    'supplier_payments','stock_movements','expenses','expense_categories','tasks',
    'employees','bank_accounts','cash_registers',
    'custom_roles','role_section_permissions','role_limits','user_tenants',
    'company_settings','approval_chains','fiscal_periods','chart_of_accounts'
  ];
  _db text[] := public.restore_import_tables();
  _extra text;
  _missing text;
begin
  select string_agg(x, ', ' order by x) into _extra   from unnest(_db) x     where x <> all(_pinned);
  select string_agg(x, ', ' order by x) into _missing from unnest(_pinned) x where x <> all(_db);
  if _extra is not null or _missing is not null then
    raise exception 'FAIL_IMPORT_LIST_DRIFT: زايد في SQL [%] · ناقص من SQL [%]',
      coalesce(_extra,'-'), coalesce(_missing,'-');
  end if;
  raise notice 'OK_IMPORT_LIST: % جدول، مطابقة للقائمة المثبّتة', cardinality(_db);
end $$;

-- ٣) مفاتيح أجنبية مركّبة بين جداول الاستيراد  → حدّ معروف (تقرير، مش فشل)
do $$
declare _n int; _names text;
begin
  select count(*), string_agg(src.relname || '.' || con.conname, ', ' order by src.relname, con.conname)
    into _n, _names
    from pg_constraint con
    join pg_class src on src.oid = con.conrelid
    join pg_class tgt on tgt.oid = con.confrelid
    join pg_namespace sn on sn.oid = src.relnamespace
    join pg_namespace tn on tn.oid = tgt.relnamespace
   where con.contype = 'f'
     and cardinality(con.conkey) > 1
     and sn.nspname = 'public' and tn.nspname = 'public'
     and src.relname = any (public.restore_import_tables());
  raise notice 'INFO_COMPOSITE_FK: % مفتاح مركّب — %', coalesce(_n,0), coalesce(_names,'(لا شيء)');
end $$;

-- ٤) مراجع أحادية لجدول هدف مفيهوش tenant_id  → تقرير
do $$
declare _n int; _names text;
begin
  select count(*), string_agg(src.relname || '.' || sa.attname, ', ' order by src.relname, sa.attname)
    into _n, _names
    from pg_constraint con
    join pg_class src on src.oid = con.conrelid
    join pg_class tgt on tgt.oid = con.confrelid
    join pg_namespace sn on sn.oid = src.relnamespace
    join pg_namespace tn on tn.oid = tgt.relnamespace
    join pg_attribute sa on sa.attrelid = src.oid and sa.attnum = con.conkey[1]
   where con.contype = 'f'
     and cardinality(con.conkey) = 1
     and sn.nspname = 'public' and tn.nspname = 'public'
     and src.relname = any (public.restore_import_tables())
     and tgt.relname <> 'tenants'
     and not exists (select 1 from pg_attribute tt
                      where tt.attrelid = tgt.oid and tt.attname = 'tenant_id' and not tt.attisdropped);
  raise notice 'INFO_CROSS_TENANT_REF: % مرجع — %', coalesce(_n,0), coalesce(_names,'(لا شيء)');
end $$;
