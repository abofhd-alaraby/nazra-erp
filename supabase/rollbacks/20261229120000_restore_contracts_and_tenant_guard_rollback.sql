-- =====================================================================
-- 20261229120000_restore_contracts_and_tenant_guard_rollback.sql
-- رجوع حزمة الاستيراد والحارس. **مفيش CASCADE في الملف ده، وممنوع يتكتب فيه.**
--
-- ليه مفيش CASCADE: `drop function public.prevent_tenant_reassignment()` لوحده إما بيرمي
-- (١٠٠ تريجر متعلّقين بيه) أو، مع CASCADE، بيشيل الـ١٠٠ تريجر **بصمت ويقول نجح**.
-- الاتنين مش رجوع: الأول بيفشل، والتاني بيمسح حماية من غير ما يقول.
-- فالملف ده بيمشي بالترتيب الصح: التريجرات صراحة واحدة واحدة، وبعدهم الدوال.
--
-- القاعدة الميكانيكية في الـCI: الكلمة ممنوعة في **كود** ملفات الرجوع (تعليقات مستثناة):
--   grep -v '^[[:space:]]*--' file.sql | grep -in cascade   → أي نتيجة = مرفوض.
--
-- ملاحظة قبل التشغيل: الرجوع ده **بيضعّف الحماية**. استخدمه لما الميزة بتتشال فعلًا،
-- مش كخطوة أولى عند مشكلة. إقفال المفتاح (system_settings.restore_import.enabled=false)
-- بيوقف المسار من غير ما يشيل حارس.
-- =====================================================================

-- ٠) قبل أي حاجة: البوابة لازم تكون مقفولة. رجوع من غير إقفال = نافذة كتابة أثناء الرجوع.
do $$
declare _enabled text; _n int;
begin
  -- نفس قاعدة البوابة: صف واحد بالظبط، وإلا رفض صريح بدل اختيار صف عشوائي
  select count(*) into _n from public.system_settings
   where setting_key = 'restore_import' and tenant_id is null;
  if _n > 1 then
    raise exception 'ROLLBACK_REFUSED: % صف للمفتاح بـtenant_id NULL — الغموض مش هيتم حسمه عشوائيًا', _n;
  end if;
  select lower(btrim(coalesce(setting_value->>'enabled','false'))) into _enabled
    from public.system_settings
   where setting_key = 'restore_import' and tenant_id is null;
  if coalesce(_enabled,'false') = 'true' then
    raise exception 'ROLLBACK_REFUSED: المفتاح مفتوح — اقفل system_settings.restore_import.enabled الأول';
  end if;
  raise notice 'ROLLBACK_PRECONDITION_OK: المفتاح مقفول';
end $$;

-- ١) جرد التريجرات الموجودة (مرجع في المخرجات)
do $$
declare _n int;
begin
  select count(*) into _n
    from pg_trigger t
   where t.tgname = 'zz_prevent_tenant_reassignment' and not t.tgisinternal;
  raise notice 'ROLLBACK_TRIGGERS_FOUND=%', _n;
end $$;

-- ٢) إسقاط التريجرات **صراحة**، جدول جدول
do $$
declare
  r record;
  _n int := 0;
begin
  for r in
    select c.relname
      from pg_trigger t
      join pg_class c on c.oid = t.tgrelid
      join pg_namespace n on n.oid = c.relnamespace
     where t.tgname = 'zz_prevent_tenant_reassignment'
       and not t.tgisinternal
       and n.nspname = 'public'
     order by c.relname
  loop
    execute format('drop trigger zz_prevent_tenant_reassignment on public.%I', r.relname);
    _n := _n + 1;
  end loop;
  raise notice 'ROLLBACK_TRIGGERS_DROPPED=%', _n;
end $$;

-- ٣) تأكيد إن مفيش تريجر فاضل قبل لمس الدوال
do $$
declare _n int;
begin
  select count(*) into _n
    from pg_trigger t
   where t.tgname = 'zz_prevent_tenant_reassignment' and not t.tgisinternal;
  if _n > 0 then
    raise exception 'ROLLBACK_INCOMPLETE: % تريجر لسه موجود — مش هنلمس الدوال', _n;
  end if;
  raise notice 'ROLLBACK_TRIGGERS_CLEAR';
end $$;

-- ٤) الدوال — من الأعلى اعتمادًا للأقل
drop function if exists public.restore_import_gate();
drop function if exists public.restore_import_readiness();
drop function if exists public.restore_table_contract(text[]);
drop function if exists public.restore_reference_contract(text[]);
drop function if exists public.restore_import_tables();
drop function if exists public.prevent_tenant_reassignment();

-- ٥) تأكيد النهاية: الستة مش موجودين
do $$
declare _n int; _names text;
begin
  select count(*), string_agg(x.name, ', ' order by x.name) into _n, _names
    from (values ('restore_import_tables'),('restore_table_contract'),
                 ('restore_reference_contract'),('prevent_tenant_reassignment'),
                 ('restore_import_readiness'),('restore_import_gate')) as x(name)
   where exists (select 1 from pg_proc p
                  where p.pronamespace = 'public'::regnamespace and p.proname = x.name);
  if _n > 0 then
    raise exception 'ROLLBACK_INCOMPLETE: % دالة لسه موجودة — %', _n, _names;
  end if;
  raise notice 'ROLLBACK_DONE: صفر تريجر · صفر دالة';
end $$;
