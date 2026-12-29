-- =====================================================================
-- verify_tenant_guard.sql — فحص البوابة لحزمة 20261229120000_restore_contracts_and_tenant_guard
-- قراءة فقط. يتشغّل **كل مرة** بعد أي ترحيل، مش مرة واحدة.
--
-- بيتنفّذ بـ: psql -v ON_ERROR_STOP=1 -f verify_tenant_guard.sql
-- الفحص **بيرمي** لو فيه نقص، فالكود بيرجع غير صفر لوحده — مش محتاج رانر بيقرا المخرجات.
--   FAIL_MISSING_TRIGGER  : جدول فيه tenant_id ومفيهوش الحارس
--   FAIL_MISSING_FUNCTION : دالة من دوال الحزمة ناقصة
--   SKIP                  : الحزمة مش مطبقة على البيئة دي (الدوال مش موجودة) —
--                           الاستعلامات ٣ و٤ بس، لأن ١ و٢ هيكونوا فشلوا قبلها.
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
                        and not t.tgisinternal);
  if coalesce(_n, 0) > 0 then
    raise exception 'FAIL_MISSING_TRIGGER: % جدول بلا حارس — %', _n, _names;
  end if;
  raise notice 'OK_MISSING_TRIGGER: صفر جدول بلا حارس';
end $$;

-- ٢) كائنات الحزمة الناقصة
do $$
declare _n int; _names text;
begin
  select count(*), string_agg(x.name, ', ' order by x.name) into _n, _names
    from (values ('restore_import_tables'),('restore_table_contract'),
                 ('restore_reference_contract'),('prevent_tenant_reassignment')) as x(name)
   where not exists (select 1 from pg_proc p
                      where p.pronamespace = 'public'::regnamespace and p.proname = x.name);
  if coalesce(_n, 0) > 0 then
    raise exception 'FAIL_MISSING_FUNCTION: % دالة ناقصة — %', _n, _names;
  end if;
  raise notice 'OK_MISSING_FUNCTION: الدوال الأربعة موجودة';
end $$;

-- ٣) مفاتيح أجنبية مركّبة بين جداول الاستيراد  → حدّ معروف (تقرير، مش فشل)
do $$
declare _n int; _names text;
begin
  if to_regprocedure('public.restore_import_tables()') is null then
    raise notice 'SKIP: الحزمة مش مطبقة على البيئة دي (restore_import_tables غير موجودة)';
    return;
  end if;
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
  if to_regprocedure('public.restore_import_tables()') is null then
    raise notice 'SKIP: الحزمة مش مطبقة على البيئة دي (restore_import_tables غير موجودة)';
    return;
  end if;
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
