-- =====================================================================
-- 20261229120000_restore_contracts_and_tenant_guard_rollback.sql
-- رجوع حزمة الاستيراد والحارس. **مفيش CASCADE في الملف ده، وممنوع يتكتب فيه.**
--
-- ليه مفيش CASCADE: `drop function public.prevent_tenant_reassignment()` لوحده إما بيرمي
-- (تريجر على كل جدول فيه `tenant_id`) أو، مع CASCADE، بيشيلهم كلهم **بصمت ويقول نجح**.
-- الاتنين مش رجوع: الأول بيفشل، والتاني بيمسح حماية من غير ما يقول.
-- فالملف ده بيمشي بالترتيب الصح: التريجرات صراحة واحدة واحدة، وبعدهم الدوال.
--
-- **الكائنات اللي الحزمة بتبنيها ٩ أسماء · ١٠ توقيعات + جدول واحد، والرجوع بيسقطهم كلهم:**
--   restore_import_tables · restore_table_contract · restore_reference_contract ·
--   restore_import_gate · restore_import_readiness · prevent_tenant_reassignment ·
--   fill_tenant_id(regclass, uuid, uuid) · fill_tenant_id(regclass, uuid) · tenant_guard_ops_role
--   + جدول tenant_guard_config (فيه اسم دور التشغيل وبصمات الكائنات — سايب ورا = إعادة تركيب
--     بتاخد إعداد قديم).
--
-- **التحقق قبل الحذف:** الحزمة بتخزّن بصمة md5 لتعريف كل دالة في tenant_guard_config
-- (`fp:<signature>`). الرجوع بيقارن تعريف كل كائن موجود بالبصمة قبل أي DROP:
--   مطابق  ⇒ الكائن بتاعنا، يتشال.
--   مختلف أو مفيش بصمة ⇒ `ROLLBACK_OBJECT_MISMATCH` ووقف. مش بنمسح كائن مش متأكدين منه.
-- والتريجرات نفسها بتتحقق بنفس الطريقة: الدالة اللي بتشغّلها لازم تكون دالة الحزمة، وشكلها
-- BEFORE ROW UPDATE على عمود tenant_id بالظبط.
--
-- القاعدة الميكانيكية في الـCI: الكلمة ممنوعة في **كود** ملفات الرجوع (تعليقات مستثناة):
--   grep -v '^[[:space:]]*--' file.sql | grep -in cascade   → أي نتيجة = مرفوض.
--
-- ملاحظة قبل التشغيل: الرجوع ده **بيضعّف الحماية**. استخدمه لما الميزة بتتشال فعلًا،
-- مش كخطوة أولى عند مشكلة. إقفال المفتاح (system_settings.restore_import.enabled=false)
-- بيوقف المسار من غير ما يشيل حارس.
-- =====================================================================

-- **مفيش أوامر psql في الملف ده (قرار ٢٠٢٦-١٢-٢٩):** أي أمر بيبدأ بـ`\` ممنوع في ملف
-- ترحيل أو رجوع — المسار اللي بيبني القاعدة من الترحيلات مش psql، و`\set` بيرمي `42601`.
--
-- **الذرّية من الملف:** `BEGIN;` هنا و`COMMIT;` آخر البلوك. أي `raise exception` في النص
-- (ومنها `ROLLBACK_OBJECT_MISMATCH` و`ROLLBACK_INCOMPLETE`) بيقفل المعاملة، وكل اللي بعدها
-- بيرمي `25P02`، و`COMMIT` بيتحوّل لـrollback — **صفر أثر**. مش محتاجين `ON_ERROR_STOP`
-- عشان نضمن ده؛ `ON_ERROR_STOP` مسؤولية الرانر، والحكم بعدّ سطور الخطأ.
BEGIN;
-- نفس تثبيت المسار: مفاتيح البصمة بتترسم بأنواع مؤهَّلة حسب search_path، ولازم تتقرا
-- بنفس الطريقة اللي اتكتبت بيها.
select set_config('search_path', 'pg_catalog, public', false);


-- ٠) قبل أي حاجة: البوابة لازم تكون مقفولة. رجوع من غير إقفال = نافذة كتابة أثناء الرجوع.
--    **شرط مسبق مكتوب (بند ز):** الرجوع بيقرا `public.system_settings` — لو الجدول نفسه
--    مش موجود، الرفض لازم يكون برسالة تقول كده، مش `relation does not exist` وسط الملف.
do $$
declare _enabled text; _n int;
begin
  if to_regclass('public.system_settings') is null then
    raise exception 'ROLLBACK_PRECONDITION: public.system_settings مش موجود — الرجوع بيفترض وجود جدول المفتاح. ده مش «الحزمة مش متركّبة»، ده قاعدة مش جاهزة للرجوع';
  end if;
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

-- ٠-أ) هل فيه حاجة من الحزمة أصلًا؟ (بيتقرأ في الآخر عشان نفرّق بين «مسحت» و«مفيش حاجة»)
do $$
declare _trg int; _fn int; _tbl boolean; _rows int;
begin
  select count(*) into _trg from pg_trigger where tgname = 'zz_prevent_tenant_reassignment' and not tgisinternal;
  select count(*) into _fn from pg_proc
   where pronamespace = 'public'::regnamespace
     and proname in ('restore_import_tables','restore_table_contract','restore_reference_contract',
                     'restore_import_gate','restore_import_readiness','prevent_tenant_reassignment',
                     'fill_tenant_id','tenant_guard_ops_role','restore_import_warnings');
  _tbl := to_regclass('public.tenant_guard_config') is not null;
  select count(*) into _rows from public.system_settings
   where setting_key = 'restore_import' and tenant_id is null;
  create temp table if not exists _rb_state(existed boolean);
  delete from _rb_state;
  -- أثر الرجوع الفعلي: التقرير النهائي بيقرا منه بدل ما يفترض إنه مسح حاجة.
  create temp table if not exists _rb_effect(policies int, role_dropped boolean, activation_rows int);
  delete from _rb_effect;
  insert into _rb_effect values (0, false, 0);
  -- «الحزمة موجودة» = كائن من كائناتها. **صف التفعيل مش كائن**: صف قديم ممكن يفضل
  -- بعد رجوع سابق، أو يتزرع بإيد، ولو عدّيناه «وجود» يبقى الرجوع بيقول إنه عمل حاجة
  -- وهو مسح صف واحد بس. الصف بيتطبع في الرسالة للمعلومة، ومش بيدخل في القرار.
  insert into _rb_state values (_trg > 0 or _fn > 0 or _tbl);
  raise notice 'ROLLBACK_PRESENT: triggers=% · functions=% · config_table=% · activation_rows=% (الصف مش كائن — مش داخل في قرار الوجود)',
    _trg, _fn, _tbl, _rows;
end $$;

-- ٠-ب) تحقق الكائنات **قبل** أي DROP: كل كائن موجود لازم يطابق اللي الحزمة كتبته.
do $$
declare
  r record;
  _fp text;
  _pkg_names text[] := array['restore_import_tables','restore_table_contract','restore_reference_contract',
                             'restore_import_gate','restore_import_readiness','prevent_tenant_reassignment',
                             'fill_tenant_id','tenant_guard_ops_role','restore_import_warnings'];
  _found int := 0;
  _tbl int := 0;
begin
  perform set_config('search_path', 'pg_catalog, public', true);
  if to_regclass('public.tenant_guard_config') is null then
    select count(*) into _tbl
      from pg_proc p
     where p.pronamespace = 'public'::regnamespace and p.proname = any(_pkg_names);
    if _tbl > 0 then
      raise exception 'ROLLBACK_OBJECT_MISMATCH: في % دالة من الحزمة موجودة وجدول البصمات مش موجود — مش قادر أتحقق، ومش همسح', _tbl;
    end if;
    raise notice 'ROLLBACK_OBJECTS_ABSENT: مفيش كائنات من الحزمة';
    return;
  end if;

  for r in
    -- نفس تعبير البصمة اللي في الحزمة بالحرف (اتنين لازم يفضلوا متطابقين):
    --   md5(signature || '|' || proconfig || '|' || prosecdef || '|' || provolatile
    --       || '|' || proisstrict || '|' || prosrc)
    --   signature = proname || '(' || pg_get_function_identity_arguments(oid) || ')'
    --   (مش oid::regprocedure::text — دي بتتأثر بـsearch_path بتاع الجلسة)
    -- مش داخل: OID · المالك · ACL · schema الجلسة — بيتغيّروا من بيئة لبيئة.
    select (p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')') as sig,
           md5(
             (p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')')
             || '|' || coalesce(array_to_string(p.proconfig, ','), '')
             || '|' || p.prosecdef::text
             || '|' || p.provolatile::text
             || '|' || p.proisstrict::text
             || '|' || p.prosrc
           ) as live
      from pg_proc p
     where p.pronamespace = 'public'::regnamespace
       and p.proname = any(_pkg_names)
  loop
    select value into _fp from public.tenant_guard_config where key = 'fp:' || r.sig;
    if _fp is null then
      raise exception 'ROLLBACK_OBJECT_MISMATCH: مفيش بصمة محفوظة لـ% — مش بنمسح كائن مش متأكدين إن الحزمة عملته', r.sig;
    end if;
    if _fp <> r.live then
      raise exception 'ROLLBACK_OBJECT_MISMATCH: تعريف % اتغيّر بعد الحزمة — وقف', r.sig;
    end if;
    _found := _found + 1;
  end loop;

  -- التريجرات: الدالة لازم تكون دالة الحزمة، والشكل BEFORE ROW UPDATE على tenant_id بالظبط.
  for r in
    select c.relname,
           (t.tgfoid = to_regprocedure('public.prevent_tenant_reassignment()')) as is_pkg_fn,
           t.tgtype,
           (select count(*) from pg_attribute a
             where a.attrelid = t.tgrelid and a.attnum = any(t.tgattr)) as ncols,
           (select a.attname from pg_attribute a
             where a.attrelid = t.tgrelid and a.attnum = any(t.tgattr)) as col
      from pg_trigger t
      join pg_class c on c.oid = t.tgrelid
      join pg_namespace n on n.oid = c.relnamespace
     where t.tgname = 'zz_prevent_tenant_reassignment'
       and not t.tgisinternal
       and n.nspname = 'public'
  loop
    -- مقارنة بالـoid مش بالنص: `tgfoid::regprocedure::text` بيرسم الاسم بالسكيما أو بدونها
    -- حسب `search_path` بتاع الجلسة، فكان بيرفض في جلسة `search_path=pg_catalog` وهو شغّال صح.
    if not r.is_pkg_fn then
      raise exception 'ROLLBACK_OBJECT_MISMATCH: التريجر على % بيشغّل دالة تانية مش دالة الحزمة', r.relname;
    end if;
    if r.tgtype <> 19 or r.ncols <> 1 or r.col <> 'tenant_id' then
      raise exception 'ROLLBACK_OBJECT_MISMATCH: شكل التريجر على % مختلف (tgtype=%, أعمدة=%)', r.relname, r.tgtype, r.ncols;
    end if;
  end loop;

  raise notice 'ROLLBACK_OBJECTS_VERIFIED: % دالة مطابقة للبصمة · التريجرات مطابقة للشكل', _found;
end $$;

-- ٠-ج) التحقق من هوية جدول الإعدادات — **قبل أي DROP**، زي الدوال والتريجرات بالظبط.
--     لو الفحص ده كان بعد الإسقاطات، جدول متلاعب فيه كان بيسيب القاعدة نص مرجوعة.
do $$
declare _live text; _stored text;
begin
  perform set_config('search_path', 'pg_catalog, public', true);
  if to_regclass('public.tenant_guard_config') is null then
    raise notice 'ROLLBACK_CONFIG_TABLE_ABSENT';
    return;
  end if;
  select md5(
           c.relkind::text || '|' ||
           coalesce((
             select string_agg(a.attname || ':' || format_type(a.atttypid, a.atttypmod)
                               || ':' || a.attnotnull::text, ',' order by a.attnum)
               from pg_attribute a
              where a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped
           ), '')
         )
    into _live
    from pg_class c
   where c.oid = 'public.tenant_guard_config'::regclass;
  select value into _stored from public.tenant_guard_config where key = 'fp:table:tenant_guard_config';
  if _stored is null then
    raise exception 'ROLLBACK_OBJECT_MISMATCH: مفيش بصمة محفوظة لجدول tenant_guard_config — مش بنمسح جدول مش متأكدين إن الحزمة عملته';
  end if;
  if _live <> _stored then
    raise exception 'ROLLBACK_OBJECT_MISMATCH: تعريف جدول tenant_guard_config اتغيّر بعد الحزمة (live=% · stored=%) — وقف', _live, _stored;
  end if;
  raise notice 'ROLLBACK_CONFIG_TABLE_VERIFIED';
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

-- ٤) الدوال — من الأعلى اعتمادًا للأقل.
--    fill_tenant_id بتستدعي الحارس، فتتسقط قبله.
drop function if exists public.fill_tenant_id(regclass, uuid, uuid);
drop function if exists public.fill_tenant_id(regclass, uuid);
drop function if exists public.prevent_tenant_reassignment();
drop function if exists public.restore_import_gate();
drop function if exists public.restore_import_readiness();
drop function if exists public.restore_table_contract(text[]);
drop function if exists public.restore_reference_contract(text[]);
drop function if exists public.restore_import_tables();
drop function if exists public.tenant_guard_ops_role();
drop function if exists public.restore_import_warnings();

-- ٤-ب) السياسات اللي الحزمة عملتها: بنشيل **اللي عليه مفتاح** بس (`created:policy:*`).
--       لازم قبل سقوط جدول الإعدادات — هو اللي شايل المفاتيح.
--       سياسة كانت موجودة قبل الحزمة مالهاش مفتاح ⇒ بتفضل. الرجوع ميشيلش غير اللي عملته.
do $$
declare _k text; _name text; _fp text; _live text; _dropped text[] := '{}'; _kept int;
begin
  if to_regclass('public.tenant_guard_config') is null then
    raise notice 'ROLLBACK_POLICIES_NOTHING_TO_DO: جدول الإعدادات مش موجود ⇒ مفيش مفتاح سياسة';
  elsif to_regclass('public.system_settings') is null then
    raise notice 'ROLLBACK_POLICIES_NO_TABLE: public.system_settings مش موجود ⇒ مفيش سياسة تتشال';
  else
    for _k in select key from public.tenant_guard_config
               where key like 'created:policy:%' order by key loop
      _name := substr(_k, 16);
      -- التحقق قبل الحذف زي الدوال بالحرف: سياسة من إنشاء الحزمة لازم يكون معاها بصمتها،
      -- وتعريفها الحالي لازم يطابقها. مختلفة ⇒ وقف (والاستثناء جوّه المعاملة بيرجّع كل حاجة).
      select value into _fp from public.tenant_guard_config where key = 'fp:policy:' || _name;
      if _fp is null then
        raise exception 'ROLLBACK_OBJECT_MISMATCH: سياسة % من إنشاء الحزمة ومعندها بصمة محفوظة — مش بنمسح حاجة مش متأكدين منها', _name;
      end if;
      select md5(p.permissive || '|' || array_to_string(p.roles, ',') || '|' || p.cmd
                 || '|' || coalesce(p.qual, '') || '|' || coalesce(p.with_check, ''))
        into _live
        from pg_policies p
       where p.schemaname = 'public' and p.tablename = 'system_settings' and p.policyname = _name;
      if _live is null then
        raise notice 'ROLLBACK_POLICY_ALREADY_GONE=%: اتشالت قبل كده', _name;
        continue;
      end if;
      if _live <> _fp then
        raise exception 'ROLLBACK_OBJECT_MISMATCH: سياسة % اتغيّرت بعد الحزمة (live=% · stored=%) — وقف', _name, _live, _fp;
      end if;
      execute format('drop policy %I on public.system_settings', _name);
      _dropped := _dropped || _name;
    end loop;
    -- **بالأصل مش بالاسم (بند و):** العدّاد كان بيعدّ أي سياسة بالاسم ده، فسياسة الحزمة
    -- اللي **اتشالت** كانت بتتحسب «باقية» لو لسه موجودة في الكتالوج بلحظة القراءة، وسياسة
    -- بنفس الاسم عملها حد تاني كانت بتتحسب من غير ما تتفرّق. اللي بيفضل = اللي مش في `_dropped`.
    select count(*) into _kept from pg_policies
     where schemaname = 'public' and tablename = 'system_settings'
       and policyname like 'system_settings_tenant_restrict_%'
       and policyname <> all (coalesce(_dropped, array[]::text[]));
    update _rb_effect set policies = coalesce(array_length(_dropped, 1), 0);
    raise notice 'ROLLBACK_POLICIES_DROPPED=%', coalesce(nullif(array_to_string(_dropped, ','), ''), '(none)');
    raise notice 'ROLLBACK_POLICIES_KEPT=%: سياسة بنفس الاسم كانت موجودة قبل الحزمة وفضلت', _kept;
  end if;
end $$;

-- ٥) جدول الإعدادات آخر حاجة (بصمات الكائنات كانت لازمة للتحقق فوق)
--     قبل الحذف: هل الدور اللي هنشيله بعدين الحزمة هي اللي عملته؟
create temp table if not exists _rb_role(created boolean);
delete from _rb_role;
-- قاعدة لسه متركّبتش عليها الحزمة: الجدول مش موجود، وأي قراءة منه بترمي **قبل** أي فحص
-- (Postgres بيخطّط الجملة كلها، فـ`WHERE to_regclass(...) is not null` مش بيمنع الخطأ).
-- الحارس لازم يكون على شكل تفريع، وإلا الرجوع بيفشل بدل ما يطلع `ROLLBACK_NOTHING_TO_DO`.
do $$
begin
  if to_regclass('public.tenant_guard_config') is null then
    insert into _rb_role values (false);
  else
    insert into _rb_role
    select coalesce((select value = 't' from public.tenant_guard_config where key = 'ops_role_created'), false);
  end if;
end $$;
drop table if exists public.tenant_guard_config;

-- ٥-ب) دور التشغيل: بنشيله **بس** لو الحزمة هي اللي عملته (متماثل مع الإنشاء).
--     دور كان موجود قبلها مش بتاعنا، فمايتشالش.
do $$
declare _created boolean;
begin
  select created into _created from _rb_role;
  if coalesce(_created, false)
     and exists (select 1 from pg_roles where rolname = 'nazra_guard_ops') then
    begin
      execute 'revoke nazra_guard_ops from postgres';
      execute 'drop role nazra_guard_ops';
      update _rb_effect set role_dropped = true;
      raise notice 'ROLLBACK_OPS_ROLE_DROPPED';
    exception when others then
      raise exception 'ROLLBACK_OPS_ROLE_STUCK: الدور nazra_guard_ops اتعمل بالحزمة ومش عارف أشيله: %', sqlerrm;
    end;
  else
    raise notice 'ROLLBACK_OPS_ROLE_KEPT: مش من إنشاء الحزمة';
  end if;
end $$;

-- ٦) صف مفتاح التفعيل: الرجوع بيشيله. صف مقفول فاضل بعد الرجوع أثر بيوهم إن الحزمة لسه ليها وجود،
--    وإعادة التركيب بعدها بتقرا صف قديم بدل ما تبدأ نضيف.
do $$
declare _n int;
begin
  -- نفس هوية الشرط ٠ بالحرف: صف المفتاح بـtenant_id NULL.
  -- شرط أوسع كان بيمسح صفوف (نسخ شركات تانية للمفتاح) من غير ما حد يفحصها.
  delete from public.system_settings
   where setting_key = 'restore_import' and tenant_id is null;
  get diagnostics _n = row_count;
  update _rb_effect set activation_rows = _n;
  raise notice 'ROLLBACK_ACTIVATION_ROWS_DELETED=%', _n;
end $$;

-- ٦-ب) **كل الفحوص قبل الكوميت (جولة ٢٠٢٦-١٢-٢٩).** الفحص كان بعد `commit;`: رفض بعد
--      الكوميت مش بيرجّع الحذف ومش بيثبت إن الحالة اتعادت — بيسيب القاعدة نص مرجوعة ويقول
--      «رفض». دلوقتي أي باقي غير صفر **بيرمي قبل الكوميت**، فالمعاملة بترجع كلها.
--      ورسالة النجاح بتتطبع بعد الكوميت (رسالة نجاح قبل كوميت فاشل تبقى كذبة) — بس
--      **الحكم** بيتحسب هنا، والرسالة بتقراه.
do $$
declare _n int; _names text; _tbl boolean; _trg int; _rows int; _pol int; _role_dropped boolean; _act int;
        _left int := 0;
begin
  -- ٩ أسماء = ١٠ توقيعات (`fill_tenant_id` ليها توقيعين). العدّ بالأسماء، والفحص بيسأل:
  -- مفيش اسم منهم لسه موجود.
  select count(*), string_agg(x.name, ', ' order by x.name) into _n, _names
    from (values ('restore_import_tables'),('restore_table_contract'),
                 ('restore_reference_contract'),('prevent_tenant_reassignment'),
                 ('restore_import_readiness'),('restore_import_gate'),
                 ('fill_tenant_id'),('tenant_guard_ops_role'),
                 ('restore_import_warnings')) as x(name)
   where exists (select 1 from pg_proc p
                  where p.pronamespace = 'public'::regnamespace and p.proname = x.name);
  _tbl := to_regclass('public.tenant_guard_config') is not null;
  select count(*) into _trg from pg_trigger where tgname = 'zz_prevent_tenant_reassignment' and not tgisinternal;
  select count(*) into _rows from public.system_settings
   where setting_key = 'restore_import' and tenant_id is null;

  -- **أي باقي غير صفر يمنع النجاح صريحًا** — كان بيدخل `ROLLBACK_DONE` وهو بيقول «صفر».
  if _trg <> 0 then _left := _left + 1; raise exception 'ROLLBACK_INCOMPLETE: % تريجر zz_prevent_tenant_reassignment لسه موجود — الحذف ناقص، والمعاملة هترجع', _trg; end if;
  if _rows <> 0 then _left := _left + 1; raise exception 'ROLLBACK_INCOMPLETE: % صف تفعيل لسه موجود — المعاملة هترجع', _rows; end if;
  if _n > 0 then raise exception 'ROLLBACK_INCOMPLETE: % اسم دالة لسه موجود (%) — المعاملة هترجع', _n, coalesce(_names,'—'); end if;
  if _tbl then raise exception 'ROLLBACK_INCOMPLETE: جدول tenant_guard_config لسه موجود — المعاملة هترجع'; end if;

  -- الحكم: «مفيش حاجة كانت موجودة» ≠ «مسحت». والاتنين لازم يكونوا بصفر باقي.
  select policies, role_dropped, activation_rows into _pol, _role_dropped, _act from _rb_effect;
  create temp table if not exists _rb_verdict(v text);
  delete from _rb_verdict;
  if coalesce(_pol,0) = 0 and coalesce(_role_dropped,false) = false and coalesce(_act,0) = 0
     and coalesce((select not existed from _rb_state), true) then
    insert into _rb_verdict values ('NOTHING_TO_DO');
  else
    insert into _rb_verdict values ('DONE');
  end if;
  raise notice 'ROLLBACK_CHECKS_OK: صفر تريجر · صفر دالة · الجدول مشيل · صف التفعيل مشيل · سياسات مشالة=% · دور مشال=% · صفوف تفعيل ممسوحة=%',
    coalesce(_pol,0), coalesce(_role_dropped,false), coalesce(_act,0);
end $$;

COMMIT;

-- ٧) الرسالة بعد الكوميت — بتقرا الحكم اللي اتحسب قبل الكوميت.
do $$
declare _v text; _pol int; _role_dropped boolean; _act int;
begin
  -- المعاملة ممكن تكون اتقفلت (رفض مقصود أو خطأ). ساعتها الجداول المؤقتة مش موجودة،
  -- والرسالة لازم تقول كده — مش `relation does not exist` مبهمة وسط الملف.
  if to_regclass('pg_temp._rb_verdict') is null then
    raise notice 'ROLLBACK_ABORTED: المعاملة اتقفلت قبل الكوميت — صفر أثر. الحكم في سطر الخطأ اللي فوق.';
    return;
  end if;
  select v into _v from _rb_verdict;
  select policies, role_dropped, activation_rows into _pol, _role_dropped, _act from _rb_effect;
  if _v = 'NOTHING_TO_DO' then
    raise notice 'ROLLBACK_NOTHING_TO_DO: مفيش تريجر · مفيش دالة · جدول الإعدادات مش موجود · مفيش صف تفعيل · سياسات مشالة=0 · دور مشال=f · صفوف تفعيل ممسوحة=0';
  else
    raise notice 'ROLLBACK_DONE: صفر تريجر · صفر دالة · جدول الإعدادات مشيل · صف التفعيل مشيل · سياسات مشالة=% · دور مشال=% · صفوف تفعيل ممسوحة=%',
      coalesce(_pol,0), coalesce(_role_dropped,false), coalesce(_act,0);
  end if;
end $$;
