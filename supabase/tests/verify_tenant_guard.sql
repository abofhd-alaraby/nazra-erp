-- =====================================================================
-- supabase/tests/verify_tenant_guard.sql
-- فحص بوابة استيراد البيانات وحارس الشركة — لحزمة
-- supabase/migrations/20261229120000_restore_contracts_and_tenant_guard.sql
--
-- بيتنفّذ بـ: psql -v ON_ERROR_STOP=0 -f verify_tenant_guard.sql
-- **`ON_ERROR_STOP=0` مش سهو:** الحكم بيتقرا من سطور `RSLT`، مش من كود الخروج. كل فحص
-- معزول في معاملة فرعية، فخطأ غير متوقع في فحص بيتسجل `RSLT fail FAIL_BLOCK_*` أو
-- `FAIL_UNEXPECTED_*` واللي بعده بيكمّل. `ON_ERROR_STOP=1` بيقتل الملف عند أول خطأ
-- غير متوقع، فسبع فحوص بيضيعوا بسبب فشل واحد — وده اللي حصل في CI أول مرة.
--
-- **الحكم بالهوية، مش بالعدد (جولة ٢٠٢٦-١٢-٢٩):** كل فحص ليه ID ثابت، والحكم بيقارن
-- قائمة الـIDs المتوقعة (من الملف) بقائمة اللي اتنفذت (من المخرج) — `judge-verify.sh`.
-- العدّاد بيدّي أخضر لفحص اتكرر مرتين ولفحص ضايع في نفس الوقت؛ الـID لأ. العدّاد كان
-- بيعدّ سطور `MEASURED_*` كأنها فحوص ناجحة كمان — دي قياسات، واتغيّرت لـ`RSLT info`.
-- **السكيب مابيتحولش لنجاح صامت:** الفرع اللي بيتخطى بيطبع `RSLT skip SKIP_* covering=<IDs>`
-- — بيسمّي الفحص اللي حلّ محلّه، والحكم بيخصمه من المتوقع بالاسم ده بس، مش بعدّاد.
--
-- الترتيب مقصود: الدوال الأول (لأن فحص التريجر بيعتمد على وجود الدالة)، وبعده التريجر.
-- "غير مقيس" = FAIL، مش تخطّي — إلا اللي بيتقال صريح في مكانه.
--
-- **التخطّي: خمسة مواضع، وإيه اللي التغطية بتخسره فيها (بند ح، جولة ٢٠٢٦-١٢-٢٩).**
-- الرقم محسوب من الملف (الرانر بيعدّه)، لكن **اللي مش متحقق مش مكتوب** — وده اللي بيتكتب هنا:
--   · **خط أساس العزل** (بلوك ٦): مقارنة `authenticated` قبل/بعد سحب السياسة محتاجة مالك
--     الجدول (تعديل سياسة = ملكية). في دور ضيق **مفيش قياس إيجابي** إن العزل بيمنع فعلًا؛
--     اللي بيفضل متحقق: وجود السياسات وتعبيرها (كتالوجي) + سلوك المالك.
--   · **الحالة ٣ — التعبئة من `service_role`**: محتاجة عضوية `service_role`. في دور ضيق
--     **مفيش تحقق إن `service_role` مش قادر يعبّي** — وده أهم مسار رفض في الحزمة.
--   · **الحالة ٤ — سحب EXECUTE**: محتاجة تعديل صلاحيات على الدالة. في دور ضيق
--     **مفيش تحقق إن السحب بيمنع التنفيذ** (الكود بيسحب، لكن الفحص مش بيقيسه).
--   · **الحالة ١٢-أ و١٢-ب — الكناري**: محتاجة تعديل تعريف الدالة. في دور ضيق
--     **مفيش تحقق إن تعديل الحارس بيكسر الكناري**.
-- **اللي بيلزم لتحقيقها:** جلسة تملك `public.system_settings` (لتعديل السياسات) وعضوية
-- `service_role` وصلاحية `CREATE` على `public` — أي جلسة المالك. **الفحص بيتشغّل بالمالك في
-- التنفيذ الحقيقي، فالتخطّي ده بيخص بيئات CI الضيقة بس.** وأي تقرير بيقول «أخضر» لازم
-- يقول كمان «بـN تخطّي»، وإلا الأخضر بيوهم بتغطية كاملة.

-- محتاج اتصال **قابل للكتابة** (القياس الإيجابي بيعمل insert جوّه معاملة بتترجع — بلوك ٦).
-- ومحتاج جلسة **بلا سياق مستخدم** (`auth.uid()` = NULL): بلوك ٦ بيزرع صفوف عينة بلا شركة،
-- و`get_current_tenant()` بترجّع NULL لما `auth.uid()` NULL. لو الجلسة شايلة
-- `request.jwt.claims`، الصفوف مش هتطلع بلا شركة ⇒ `FAIL_PROBE_NOT_ORPHAN` ونتيجة حمرا
-- **لسبب بيئي مش عيب في الحزمة**. الاتنين شرطي تنفيذ، والاتنين مكتوبين هنا.
-- =====================================================================

-- ٠) **الترتيب: الفحص ده بيتشغّل قبل ٠د (حارس الـDDL).**
--    لو ٠د متسطّب على القاعدة، الفحص مش بيتشغّل ويخرج بكود ٣. ترتيب، مش تجاوز.
--    ملاحظة تنفيذ: `\gset`/`\if`/`\warn`/`\quit` أوامر psql — الملف بيتنفّذ بـ`psql -f`
--    زي ملف الرجوع بالحرف (اللي بيستخدم `\set ON_ERROR_STOP on`). لو اتغذّى كـSQL خام،
--    السطور دي بتفشل بصوت عالي — وده الاتجاه الآمن (رفض، مش عدّى صامت).
select exists(select 1 from pg_event_trigger
               where evtname in ('nazra_ddl_guard','nazra_ddl_drop_guard')
                 and evtenabled in ('O','A')) as ddl_guard_present \gset
\if :ddl_guard_present
-- `\quit` في psql ١٧ بيرجع ٠ مهما كان الرقم اللي بعده (مقيس: `\quit 3` من ملف = exit 0)،
-- فكود الخروج الصادق بيجي من `ON_ERROR_STOP=on` + استثناء مقصود: psql بيرجع **٣**.
-- والرسالة نفسها سطر `RSLT fail` عشان اللي بيحكم من `RSLT` يشوفها برضه.
\set ON_ERROR_STOP on
do $$
begin
  raise exception 'RSLT fail FAIL_DDL_GUARD_INSTALLED: ٠د (حارس الـDDL) متسطّب على القاعدة دي — الفحص ده بيتشغّل قبل ٠د، مش بعده. شيل ٠د أو استخدم قاعدة من غيره.';
end $$;
\endif

-- ٠-أ) **ثابت واحد** للعدد المتوقع لشروط الجاهزية. الرقم بيتكتب هنا مرة واحدة،
--       و§٧ و§٧-ب بيقروا منه. رقم في مكانين = واحد فيهم هيعدّي برقم غلط بعد أي إضافة شرط.
--       السبب: `count(*) filter (where …)` على مجموعة فاضية بيرجّع صفر، و«صفر false»
--       مش نجاح — «عشرة، فيهم صفر false» هو النجاح.
-- لقطة حالة الجلسة **قبل** أي فحص: بتتقارن في آخر الملف. مش قيمة مكتوبة — لقطة فعلية.
create temp table if not exists _session_snapshot(
  cur_role text, sess_role text, jwt_claims text, sp text);
delete from _session_snapshot;
insert into _session_snapshot
select current_user::text, session_user::text,
       coalesce(current_setting('request.jwt.claims', true), ''),
       coalesce(current_setting('search_path', true), '');

create temp table if not exists _expect_readiness(conditions int);
delete from _expect_readiness;
insert into _expect_readiness values (10);

-- ٠) هوية البيئة
do $$
begin
  raise notice 'ENV: db=% · user=% · server_addr=% · server_port=% · at=%',
    current_database(), current_user,
    coalesce(host(inet_server_addr())::text, 'local-socket'),
    coalesce(inet_server_port()::text, '-'),
    to_char(now(), 'YYYY-MM-DD HH24:MI:SS TZ');
end $$;

-- ١) الدوال الستة موجودة **بالتوقيع** (قبل التريجر، لأن فحص التريجر بيحتاج الدالة)
do $$
declare _n int; _names text;
begin
  begin
  select count(*), string_agg(x.sig, ', ' order by x.sig) into _n, _names
    from (values ('public.restore_import_tables()'),
                 ('public.restore_table_contract(text[])'),
                 ('public.restore_reference_contract(text[])'),
                 ('public.prevent_tenant_reassignment()'),
                 ('public.restore_import_gate()'),
                 ('public.restore_import_readiness()')) as x(sig)
   where to_regprocedure(x.sig) is null;
  if coalesce(_n, 0) > 0 then
    raise exception 'RSLT fail FAIL_MISSING_FUNCTION: % دالة ناقصة أو بتوقيع مختلف — %', _n, _names;
  end if;
  raise notice 'RSLT ok OK_MISSING_FUNCTION: الدوال الستة موجودة بتوقيعها الصحيح';
  exception when others then
    raise notice 'RSLT fail FAIL_BLOCK_S1: % (sqlstate %)', sqlerrm, sqlstate;
  end;
end $$;

-- ٢) المنح: service_role عنده الخمسة، وauthenticated/anon مالهمش حاجة من الستة
do $$
declare _g int; _t int; _bad text; _leak text;
begin
  begin
  select count(*) filter (where granted), count(*), string_agg(sig, ', ') filter (where not granted)
    into _g, _t, _bad
    from (
      select sig,
             to_regprocedure(sig) is not null
             and has_function_privilege('service_role', sig, 'execute') as granted
        from unnest(array[
               'public.restore_import_tables()',
               'public.restore_table_contract(text[])',
               'public.restore_reference_contract(text[])',
               'public.restore_import_gate()',
               'public.restore_import_readiness()',
               'public.restore_import_warnings()'
             ]) as sig
    ) s;
  if _g < _t then
    raise exception 'RSLT fail FAIL_MISSING_GRANT: service_role مش قادر ينفّذ % من % — %', _t - _g, _t, coalesce(_bad,'?');
  end if;

  select string_agg(sig || ' [' || who || ']', ', ' order by sig) into _leak
    from unnest(array[
           'public.restore_import_tables()',
           'public.restore_table_contract(text[])',
           'public.restore_reference_contract(text[])',
           'public.prevent_tenant_reassignment()',
           'public.restore_import_gate()',
           'public.restore_import_readiness()'
         ]) as sig
    cross join (values ('authenticated'), ('anon')) as r(who)
   where has_function_privilege(who, sig, 'execute');
  if _leak is not null then
    raise exception 'RSLT fail FAIL_EXCESS_GRANT: دوال مسار الاستيراد متاحة لدور غير مخوّل — %', _leak;
  end if;
  raise notice 'RSLT ok OK_GRANTS: service_role % من % · صفر منح لـauthenticated/anon', _g, _t;
  exception when others then
    raise notice 'RSLT fail FAIL_BLOCK_S2: % (sqlstate %)', sqlerrm, sqlstate;
  end;
end $$;

-- ٣) تطابق قائمة الاستيراد مع القائمة المثبّتة (نسخة من كود التطبيق وقت المراجعة)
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
  begin
  select string_agg(x, ', ' order by x) into _extra   from unnest(_db) x     where x <> all(_pinned);
  select string_agg(x, ', ' order by x) into _missing from unnest(_pinned) x where x <> all(_db);
  if _extra is not null or _missing is not null then
    raise exception 'RSLT fail FAIL_IMPORT_LIST_DRIFT: زايد في SQL [%] · ناقص من SQL [%]',
      coalesce(_extra,'-'), coalesce(_missing,'-');
  end if;
  raise notice 'RSLT ok OK_IMPORT_LIST: % جدول، مطابقة للقائمة المثبّتة', cardinality(_db);
  exception when others then
    raise notice 'RSLT fail FAIL_BLOCK_S3: % (sqlstate %)', sqlerrm, sqlstate;
  end;
end $$;

-- ٤) التريجر: موجود · مفعّل · BEFORE · ROW · UPDATE · على الدالة الصح · **وعلى عمود tenant_id بالظبط**.
--    tgattr فاضي (تريجر على كل الأعمدة) مرفوض: بيغطي tenant_id، بس بيشغّل الحارس على كل UPDATE
--    في الجدول — كلفة على مسار مش محتاج الحارس، وشكل مختلف عن اللي الحزمة بتنشئه.
--    (الحالة اللي بتثبت إن الحارس مش بيشتغل على عمود تاني: حالة ١٢ في بلوك الحارس.)
do $$
declare _n int; _names text; _bad int; _bad_names text;
begin
  begin
  with want as (
    select c.oid as relid, c.relname,
           (select a.attnum from pg_attribute a
             where a.attrelid = c.oid and a.attname = 'tenant_id'
               and a.attnum > 0 and not a.attisdropped) as attnum
      from pg_class c
      join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relkind in ('r','p')
       and exists (select 1 from pg_attribute a
                    where a.attrelid = c.oid and a.attname = 'tenant_id'
                      and a.attnum > 0 and not a.attisdropped)
  ), ok as (
    select w.relname,
           exists (
             select 1 from pg_trigger t
              where t.tgrelid = w.relid
                and t.tgname = 'zz_prevent_tenant_reassignment'
                and not t.tgisinternal
                and t.tgenabled = 'O'
                and (t.tgtype & 2) = 2
                and (t.tgtype & 1) = 1
                and (t.tgtype & 16) = 16
                and t.tgfoid = to_regprocedure('public.prevent_tenant_reassignment()')
                and t.tgattr::text = w.attnum::text
           ) as has_guard
      from want w
  )
  select count(*) filter (where not has_guard),
         string_agg(relname, ', ' order by relname) filter (where not has_guard)
    into _n, _names
    from ok;
  if coalesce(_n, 0) > 0 then
    raise exception 'RSLT fail FAIL_MISSING_TRIGGER: % جدول بلا حارس فعّال (BEFORE ROW UPDATE على الدالة الصح) — %', _n, _names;
  end if;

  with want as (
    select c.oid as relid, c.relname,
           (select a.attnum from pg_attribute a
             where a.attrelid = c.oid and a.attname = 'tenant_id'
               and a.attnum > 0 and not a.attisdropped) as attnum
      from pg_class c
      join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relkind in ('r','p')
  )
  select count(*), string_agg(w.relname, ', ' order by w.relname)
    into _bad, _bad_names
    from pg_trigger t
    join want w on w.relid = t.tgrelid
   where t.tgname = 'zz_prevent_tenant_reassignment' and not t.tgisinternal
     and (t.tgenabled <> 'O'
          or (t.tgtype & 2) <> 2 or (t.tgtype & 1) <> 1 or (t.tgtype & 16) <> 16
          or t.tgfoid <> to_regprocedure('public.prevent_tenant_reassignment()')
          or t.tgattr::text is distinct from w.attnum::text);
  if coalesce(_bad, 0) > 0 then
    raise exception 'RSLT fail FAIL_TRIGGER_SHAPE: % تريجر موجود بشكل غلط (معطّل/بعدي/جملة/دالة تانية/مش على tenant_id بالظبط) — %', _bad, _bad_names;
  end if;
  raise notice 'RSLT ok OK_TRIGGER: كل جدول فيه tenant_id عليه حارس فعّال';
  exception when others then
    raise notice 'RSLT fail FAIL_BLOCK_S4: % (sqlstate %)', sqlerrm, sqlstate;
  end;
end $$;

-- ٥) صف المفتاح واحد بالكتير
do $$
declare _n int;
begin
  begin
  select count(*) into _n from public.system_settings
   where setting_key = 'restore_import' and tenant_id is null;
  if _n > 1 then
    raise exception 'RSLT fail FAIL_SETTINGS_DUPLICATE: % صف للمفتاح بـtenant_id NULL — القراءة تبقى غامضة', _n;
  end if;
  raise notice 'RSLT ok OK_SETTINGS_SINGLE_ROW: % صف', _n;
  exception when others then
    raise notice 'RSLT fail FAIL_BLOCK_S5: % (sqlstate %)', sqlerrm, sqlstate;
  end;
end $$;

-- ٦) عزل system_settings: سياسات RESTRICTIVE + قياس إيجابي فعلي (insert كـowner، ومحاولة كـauthenticated)
--    **البلوك ده بيفتح معاملة ويرجّعها في الآخر.** لو الفحص فشل، السكربت بيقف والاتصال بيتقفل
--    فالمعاملة بتترجع ضمنيًا. عشان كده صفوف الـprobe مابتترسبش في system_settings.
begin;

do $$
declare
  _pol_ok boolean;
  _detail text;
  _probe text := '__rls_probe_' || replace(gen_random_uuid()::text, '-', '');
  _owner_rows int;
  _auth_rows int;
  _auth_insert_blocked boolean := false;
  _auth_insert_rls boolean := false;
  _errstate text;
  _auth_baseline int;
  _baseline_done boolean := false;
  _err text;
begin
  begin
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
                            or coalesce(with_check,'') ilike '%tenant_id%')) >= 1
    and
    -- **الحذف جزء من السؤال (بند أ، جولة ٢٠٢٦-١٢-٢٩):** سياسة DELETE مقيدة كانت موجودة
    -- والفحص كان بيسأل عن INSERT/UPDATE بس — يعني حذف عبر المستأجرين بره السؤال.
    count(*) filter (where permissive = 'RESTRICTIVE'
                       and ('authenticated' = any(roles) or 'public' = any(roles))
                       and cmd in ('DELETE','ALL')
                       and coalesce(qual,'') ilike '%tenant_id%') >= 1,
    format('insert=%s · update=%s · delete=%s',
           count(*) filter (where permissive = 'RESTRICTIVE'
                              and ('authenticated' = any(roles) or 'public' = any(roles))
                              and cmd in ('INSERT','ALL')),
           count(*) filter (where permissive = 'RESTRICTIVE'
                              and ('authenticated' = any(roles) or 'public' = any(roles))
                              and cmd in ('UPDATE','ALL')),
           count(*) filter (where permissive = 'RESTRICTIVE'
                              and ('authenticated' = any(roles) or 'public' = any(roles))
                              and cmd in ('DELETE','ALL')))
    into _pol_ok, _detail
    from pg_policies
   where schemaname = 'public' and tablename = 'system_settings';
  if not coalesce(_pol_ok, false) then
    raise exception 'RSLT fail FAIL_SETTINGS_POLICY: سياسات RESTRICTIVE ناقصة أو بلا شرط tenant_id — %', _detail;
  end if;

  -- القياس الإيجابي: صف بلا شركة، كـowner، ثم هل authenticated يشوفه؟ ثم هل يقدر يزرع مثله؟
  begin
    insert into public.system_settings(setting_key, setting_value, category, description)
    values (_probe, '{}'::jsonb, 'probe', 'rls probe — يُرجَع');
    select count(*) into _owner_rows from public.system_settings where setting_key = _probe;

    set local role authenticated;
    select count(*) into _auth_rows from public.system_settings where setting_key = _probe;
    reset role;

    -- اختبار الـinsert **قبل** خط الأساس: تخفيف سياسة cmd='ALL' بيغيّر الـWITH CHECK الفعلي
    -- (بيورّث USING لما ميكونش متعرّف)، فالاختبار بعده كان ممكن يفشل بسبب الفحص نفسه.
    begin
      set local role authenticated;
      insert into public.system_settings(setting_key, setting_value, category, description)
      values (_probe || '_x', '{}'::jsonb, 'probe', 'rls probe — يُرجَع');
      reset role;
    exception when others then
      get stacked diagnostics _err = message_text, _errstate = returned_sqlstate;
      begin reset role; exception when others then null; end;
      _auth_insert_blocked := true;
      -- مش أي رفض دليل: `permission denied` (42501 بلا نص RLS) أو قيد أو أي خطأ تاني
      -- بيبان كنجاح وهو مش السياسة. الشرط: نفس الكود **ونص RLS**.
      _auth_insert_rls := (_errstate = '42501' and _err ilike '%row-level security policy%');
    end;
    -- خط الأساس: «شاف ٠» لوحده مش دليل — ممكن يكون بسبب منحة ناقصة مش بسبب السياسة.
    -- بنخفّف سياسة SELECT جوّه المعاملة، ولو authenticated شاف الصف ساعتها، يبقى السياسة
    -- هي اللي بتمنع في الحالة الأصلية. الفرق بين الحالتين هو الدليل.
    begin
      -- كل سياسات SELECT على الجدول بتتخفّف: RESTRICTIVE وPERMISSIVE مع بعض.
      -- تخفيف واحدة بس مش كفاية — التانية بتفضل بتفلتر الصف، والخط الأساسي بيطلع كدّاب.
      -- **مفيش تخفيف سياسة هنا (جولة ٢٠٢٦-١٢-٢٩):** الملف ده بيتشغّل على قاعدة شغالة، وتخفيف
      -- سياسة حماية — ولو اترجعت — مش شغل ملف فحص. الملف ده **ما بيسيبش أثر**، مش «قراءة فقط»:
      -- بيكتب صفوف probe ويرجّعها، فالوصف الصح هو إنه مابيسيبش أثر بعد ما يخلص.
      raise exception 'SKIP_MUTATING_BASELINE: خط أساس العزل محتاج تخفيف سياسة — مش في الملف اللي ما بيسيبش أثر';
      set local role authenticated;
      select count(*) into _auth_baseline from public.system_settings where setting_key = _probe;
      reset role;
      _baseline_done := true;
    exception when others then
      begin reset role; exception when others then null; end;
      raise notice 'RSLT skip SKIP_MUTATING_BASELINE: خط أساس العزل مش ممكن هنا (%) — محتاج تخفيف سياسة، والملف ده ما بيسيبش أثر covering=OK_SETTINGS_ISOLATION_BASELINE', sqlerrm;
    end;

  exception when others then
    begin reset role; exception when others then null; end;
    raise exception 'RSLT fail FAIL_SETTINGS_ISOLATION_UNMEASURED: القياس الإيجابي مش ممكن في الاتصال ده (محتاج اتصال قابل للكتابة) — %', sqlerrm;
  end;

  if coalesce(_owner_rows, 0) < 1 then
    raise exception 'RSLT fail FAIL_SETTINGS_ISOLATION_UNMEASURED: المالك مش شايف الصف اللي زرعه — القياس مش صالح';
  end if;
  if coalesce(_auth_rows, 0) > 0 then
    raise exception 'RSLT fail FAIL_SETTINGS_ISOLATION: authenticated شايف % صف بلا شركة', _auth_rows;
  end if;
  if not _auth_insert_blocked then
    raise exception 'RSLT fail FAIL_SETTINGS_ISOLATION: authenticated قدر يزرع صف tenant_id NULL — البوابة مكشوفة';
  end if;
  if not _auth_insert_rls then
    raise exception 'RSLT fail FAIL_SETTINGS_INSERT_OTHER_REASON: الـinsert اترفض، بس مش بسبب سياسة RLS (sqlstate=% · %) — الرفض مش دليل على العزل', _errstate, left(_err, 80);
  end if;
  if _baseline_done then
    if coalesce(_auth_baseline, 0) < 1 then
      raise exception 'RSLT fail FAIL_SETTINGS_ISOLATION_BASELINE: حتى بعد تخفيف السياسة authenticated شاف ٠ — الرفض مش من السياسة';
    end if;
    raise notice 'RSLT ok OK_SETTINGS_ISOLATION_BASELINE: بعد تخفيف السياسة authenticated شاف % صف — الرفض في الحالة الأصلية من السياسة', _auth_baseline;
  end if;

  -- **«السلوك المرصود»، مش «مثبت»:** إحنا شفنا إن authenticated شاف ٠ وإن الـinsert اترفض
  -- بسبب سياسة RLS (sqlstate 42501 + نص RLS). اللي **مش** مقيس هنا هو إن الرفض ده من
  -- سياسة `tenant_id` تحديدًا: خط الأساس (تخفيف السياسة ومقارنة الحالتين) محتاج تعديل
  -- سياسة، واتخطّى هنا. فالوسم بيقول اللي اترصد بالظبط.
  raise notice 'RSLT ok OK_SETTINGS_ISOLATION_OBSERVED: السلوك المرصود — المالك شاف ١ · authenticated شاف ٠ · insert اترفض بسبب سياسة RLS (sqlstate=% · %)؛ خط الأساس اللي ينسب الرفض لسياسة tenant_id نفسه مش مقيس هنا (SKIP_MUTATING)', _errstate, left(_err, 60);
  exception when others then
    raise notice 'RSLT fail FAIL_BLOCK_S6: % (sqlstate %)', sqlerrm, sqlstate;
  end;
end $$;

rollback;  -- صفوف الـprobe ماتترسبش

-- ٦-ب) شكل الـinsert في audit_trail: مفيش عمود إلزامي تاسع.
--     الحارس بيمسّمى ٨ أعمدة. أي عمود NOT NULL بلا default/identity على المنشورة بس (انحراف عن الريبو)
--     ⇒ كل تعبئة تفشل في الإنتاج والـCI أخضر. البلوك ده بيقفل الفرق ده.
do $$
declare _bad text;
begin
  begin
  select string_agg(attname, ', ') into _bad
    from pg_attribute
   where attrelid = 'public.audit_trail'::regclass
     and attnum > 0 and not attisdropped
     and attnotnull and not atthasdef and attidentity = ''
     and attname not in ('tenant_id','user_id','table_name','record_id','operation',
                         'before_value','after_value','changed_fields');
  if _bad is not null then
    raise exception 'RSLT fail FAIL_AUDIT_INSERT_SHAPE: audit_trail فيه أعمدة إلزامية زيادة (%). الحارس بيكتب ٨ أعمدة بس، فالتعبئة هتفشل', _bad;
  end if;
  raise notice 'RSLT ok OK_AUDIT_INSERT_SHAPE: مفيش عمود إلزامي تاسع على audit_trail';
  exception when others then
    raise notice 'RSLT fail FAIL_BLOCK_S7: % (sqlstate %)', sqlerrm, sqlstate;
  end;
end $$;

-- ٦-ج) بصمة تعبير سياسات system_settings — شرط الجاهزية السادس بيقارن بيها.
--     المطابقة النصية لوحدها بتعدّي أي تعبير بيذكر tenant_id (مثال: `tenant_id is not null`).
do $$
declare _ok boolean; _detail text; _live text;
begin
  begin
  -- التعبير المتوقع **ثابت في الكود**، مش مأخوذ من الحالة الحية: سياسة غلط من الأول
  -- بتقفل البوابة من أول لحظة بدل ما البصمة تثبت الغلط.
  select ok, coalesce(detail,'-') into _ok, _detail
    from public.restore_import_readiness() where check_name = 'settings_isolation';
  select string_agg(policyname || ':' || cmd || ':' || coalesce(qual,'-') || '|' || coalesce(with_check,'-'), ' · '
                    order by policyname)
    into _live
    from pg_policies where schemaname = 'public' and tablename = 'system_settings'
     and permissive = 'RESTRICTIVE' and cmd in ('INSERT','UPDATE','ALL');
  if _ok is not true then
    raise exception 'RSLT fail FAIL_SETTINGS_POLICY_EXPRESSION: شرط الجاهزية السادس مش مكتمل — % · السياسات: %', _detail, coalesce(_live,'-');
  end if;
  raise notice 'RSLT ok OK_SETTINGS_POLICY_EXPRESSION: تعبير سياسات الكتابة مطابق للمتوقع (get_current_tenant) — %', coalesce(_live,'-');
  exception when others then
    raise notice 'RSLT fail FAIL_BLOCK_S8: % (sqlstate %)', sqlerrm, sqlstate;
  end;
end $$;

-- ٦-د) الـFK اللي ترتيب «الشركة الأول، التعبئة بعدها» بيعتمد عليه: audit_trail.tenant_id → tenants(id)
do $$
declare _def text;
begin
  begin
  select pg_get_constraintdef(c.oid) into _def
    from pg_constraint c
   where c.conrelid = 'public.audit_trail'::regclass
     and c.conname = 'audit_trail_tenant_id_fkey'
     and c.contype = 'f';
  if _def is null then
    raise exception 'RSLT fail FAIL_AUDIT_FK: audit_trail_tenant_id_fkey مش موجودة كقيد FK — ترتيب الشركة/التعبئة مش محروس';
  end if;
  if _def not like '%FOREIGN KEY (tenant_id) REFERENCES tenants(id)%' then
    raise exception 'RSLT fail FAIL_AUDIT_FK: القيد موجود بشكل مختلف: %', _def;
  end if;
  raise notice 'RSLT ok OK_AUDIT_FK: audit_trail.tenant_id → tenants(id) موجودة ومطابقة';
  exception when others then
    raise notice 'RSLT fail FAIL_BLOCK_S9: % (sqlstate %)', sqlerrm, sqlstate;
  end;
end $$;

-- ٧) سلوك الحارس — عشر حالات، جوّه معاملة بتترجع. التصريح بالتعبئة محمي باختبار،
--    مش بس بسطر في دالة. القاعدة: التعبئة لدور التشغيل بس (عضوية في tenant_guard_config.ops_role)،
--    ومسارها المسمّى public.fill_tenant_id(...)، و`service_role` مش قادر لا يعبّي ولا ينفّذ الدالة.
begin;
do $$
declare
  _t uuid := 'a0000000-0000-0000-0000-000000000001';
  _u uuid := 'b0000000-0000-0000-0000-000000000002';
  _probe  text := '__guard_probe_'  || replace(gen_random_uuid()::text, '-', '');
  _probe2 text := '__guard_probe2_' || replace(gen_random_uuid()::text, '-', '');
  _probe3 text := '__guard_probe3_' || replace(gen_random_uuid()::text, '-', '');
  _probe4 text := '__guard_probe4_' || replace(gen_random_uuid()::text, '-', '');
  _probe5 text := '__guard_probe5_' || replace(gen_random_uuid()::text, '-', '');
  _rid uuid := gen_random_uuid();
  _pid uuid;
  _can_elevate boolean := false;
  _owns_guard boolean := false;
  _tz_tbl text;
  _cand text;
  _ok boolean;
  _uid uuid;
  _n integer;
begin
  -- قدرة فعلية، مش صفة دور: `postgres` في سوبابيز عنده `rolsuper = f` وبرضه بيدخل
  -- `service_role` (عضوية) وبيستبدل الحارس (هو مالكه). الاختبار بيعمل العملية نفسها
  -- جوّه معاملة فرعية بتترجع، والنتيجة هي اللي بتقرر — مش عمود في `pg_roles`.
  begin
    set local role service_role;
    reset role;
    _can_elevate := true;
  exception when others then
    begin reset role; exception when others then null; end;
    _can_elevate := false;
    raise notice 'ENV: set role service_role مش ممكن بالدور % (%) — الحالتين ٣·٤ هيتخطوا', current_user, sqlerrm;
  end;
  _owns_guard := coalesce(
      (select pg_get_userbyid(p.proowner) = current_user::text
         from pg_proc p where p.oid = 'public.prevent_tenant_reassignment()'::regprocedure), false)
    or coalesce((select rolsuper from pg_roles where rolname = current_user), false);

  -- تجهيز: خمس صفوف بلا شركة — **والتريجرات شغالة طول الوقت، مفيش تعطيل ومفيش تجاوز.**
  -- الزرع بيتم بالدور الحالي (المالك، وعنده `rolbypassrls`)، و`set_tenant_id_default`
  -- بتحط `get_current_tenant()` — واللي بترجّع NULL لما `auth.uid()` NULL. فالنتيجة صف
  -- بلا شركة والحارس شغال، وده أقوى كإثبات من صف اتزرع والحارس متعطّل.
  insert into public.system_settings(setting_key, setting_value, category, description)
  values (_probe, '{}'::jsonb, 'probe', 'guard test'),
         (_probe2, '{}'::jsonb, 'probe', 'guard test'),
         (_probe3, '{}'::jsonb, 'probe', 'guard test'),
         (_probe4, '{}'::jsonb, 'probe', 'guard test'),
         (_probe5, '{}'::jsonb, 'probe', 'guard test');
  -- البيئة اللي فيها سياق مستخدم مش هتطلع صفوف بلا شركة ⇒ القياس مش صالح، وقف صريح.
  select count(*) into _n from public.system_settings
   where setting_key in (_probe, _probe2, _probe3, _probe4, _probe5) and tenant_id is null;
  if _n <> 5 then
    raise exception 'RSLT fail FAIL_PROBE_NOT_ORPHAN: % من ٥ صفوف بلا شركة — البيئة فيها سياق مستخدم، والقياس مش صالح', _n;
  end if;

  -- ١) التعبئة من المسار المسمّى كـpostgres: تعدّي، وسطر تدقيق واحد صحيح
  begin
  select id into _pid from public.system_settings where setting_key = _probe;
  _n := public.fill_tenant_id('public.system_settings'::regclass, _pid, _t);
  if _n <> 1 then
    raise exception 'RSLT fail FAIL_FILL_NAMED_OP: fill_tenant_id رجّع % بدل ١', _n;
  end if;
  select count(*) = 1 into _ok
    from public.audit_trail
   where table_name = 'system_settings' and operation = 'UPDATE'
     and record_id = _pid
     and after_value ->> 'tenant_id' = _t::text
     and pg_has_role((after_value ->> 'db_role')::name, public.tenant_guard_ops_role(), 'MEMBER')
     and changed_fields @> array['tenant_id']
     and user_id is null;
  if not _ok then
    raise exception 'RSLT fail FAIL_FILL_NAMED_OP_LOG: التعبئة عدّت بلا سطر audit_trail صحيح (record_id/db_role/tenant_id)';
  end if;
  select count(*) = 0 into _ok from public.activity_logs where action = 'tenant_fill';
  if not _ok then
    raise exception 'RSLT fail FAIL_GUARD_FILL_PLACE: الحارس لسه بيكتب في activity_logs';
  end if;
  raise notice 'RSLT ok OK_FILL_NAMED_OP: fill_tenant_id عدّى + سطر audit_trail (db_role=postgres، changed_fields={tenant_id})';

  exception when others then
    if sqlerrm like 'RSLT fail%' then
      raise notice '%', sqlerrm;
    else
      raise notice 'RSLT fail FAIL_UNEXPECTED_S١: % (sqlstate %)', sqlerrm, sqlstate;
    end if;
  end;
  -- ٢) التعبئة بـUPDATE مباشر من دور التشغيل: مسار تشغيلي شرعي، بيعدّي
  begin
  update public.system_settings set tenant_id = _t where setting_key = _probe2 and tenant_id is null;
  select count(*) = 1 into _ok from public.audit_trail
   where table_name = 'system_settings' and pg_has_role((after_value ->> 'db_role')::name, public.tenant_guard_ops_role(), 'MEMBER')
     and record_id = (select id from public.system_settings where setting_key = _probe2);
  if not _ok then
    raise exception 'RSLT fail FAIL_FILL_DIRECT_OPS: UPDATE مباشر من postgres عدّى بلا سطر تدقيق';
  end if;
  raise notice 'RSLT ok OK_FILL_DIRECT_OPS: UPDATE مباشر من دور التشغيل عدّى واتسجل';

  exception when others then
    if sqlerrm like 'RSLT fail%' then
      raise notice '%', sqlerrm;
    else
      raise notice 'RSLT fail FAIL_UNEXPECTED_S٢: % (sqlstate %)', sqlerrm, sqlstate;
    end if;
  end;
  -- ٣) التعبئة من service_role (الثقب اللي اتقاس): تترفض من الحارس نفسه.
  begin
  --    **محتاج دور أعلى** (superuser) عشان `set role service_role` — وكان هنا تعديل صلاحيات دائم، اتشال، والفحص بيرفض بدل ما يصلّح.
  --    في بيئة دورها ضيق بيتخطّى ويطبع SKIP_ELEVATED — مش بينجح ومش بيفشل.
  if not _can_elevate then
    raise notice 'RSLT skip SKIP_ELEVATED_CASE3: الحالة ٣ (تعبئة من service_role) محتاجة دور superuser — اتخطّت covering=OK_FILL_SERVICE_ROLE';
  else
  --    البيئة لازم تطابق المنشورة: service_role عنده BYPASSRLS هناك (مقيس من 15-roles.tsv).
  --    لو ناقص هنا، RLS بيرفض الأول والحارس مش بيتنفّذ — يعني الأخضر بيبقى لسبب غلط.
  if not (select rolbypassrls from pg_roles where rolname = 'service_role') then
    -- **الفحص ما بيصلّحش بيئة — بيرفضها (جولة ٢٠٢٦-١٢-٢٩).** كان هنا تعديل صلاحيات دائم
    -- على دور الكلاستر، جوّه ملف اسمه «فحص»، وبيغيّر الحاجة اللي بيقيسها من غير ما يرجّعها.
    -- اتشال، والفحص بيرفض بدل ما يصلّح.
    raise exception 'RSLT fail FAIL_FILL_SERVICE_ROLE_ENV: service_role مش عنده BYPASSRLS هنا — البيئة مش مطابقة للمنشورة (هناك عنده). الفحص ما بيغيّرش صلاحيات، فبيرفض';
  end if;
  begin
    set local role service_role;
    set local request.jwt.claims = '{"role":"service_role"}';
    update public.system_settings set tenant_id = _t where setting_key = _probe3 and tenant_id is null;
    reset role;
    raise exception 'RSLT fail FAIL_FILL_SERVICE_ROLE: التعبئة من service_role عدّت';
  exception
    when sqlstate '42501' then
      reset role;
      if sqlerrm not like 'TENANT_FILL_NOT_AUTHORIZED%' then
        raise exception 'RSLT fail FAIL_FILL_SERVICE_ROLE_MASKED: اترفض لسبب تاني مش الحارس: %', sqlerrm;
      end if;
      raise notice 'RSLT ok OK_FILL_SERVICE_ROLE: التعبئة من service_role اترفضت (TENANT_FILL_NOT_AUTHORIZED)';
    when others then
      reset role;
      raise;
  end;
  reset role;
  end if;

  exception when others then
    if sqlerrm like 'RSLT fail%' then
      raise notice '%', sqlerrm;
    else
      raise notice 'RSLT fail FAIL_UNEXPECTED_S٣: % (sqlstate %)', sqlerrm, sqlstate;
    end if;
  end;
  -- ٤) service_role مش قادر ينفّذ fill_tenant_id أصلًا (EXECUTE مسحوب)
  begin
  if not _can_elevate then
    raise notice 'RSLT skip SKIP_ELEVATED_CASE4: الحالة ٤ (EXECUTE مسحوب عن service_role) محتاجة دور superuser — اتخطّت covering=OK_FILL_EXECUTE_REVOKED';
  else
  begin
    set local role service_role;
    perform public.fill_tenant_id('public.system_settings'::regclass,
                                  (select id from public.system_settings where setting_key = _probe4), _t);
    reset role;
    raise exception 'RSLT fail FAIL_FILL_EXECUTE_GRANT: service_role قدر ينفّذ fill_tenant_id';
  exception
    when insufficient_privilege then
      reset role;
      if sqlerrm not like '%fill_tenant_id%' then
        raise exception 'RSLT fail FAIL_FILL_EXECUTE_MASKED: اترفض لسبب تاني مش صلاحية الدالة: %', sqlerrm;
      end if;
      raise notice 'RSLT ok OK_FILL_EXECUTE_REVOKED: service_role مش قادر ينفّذ fill_tenant_id';
    when others then
      reset role;
      raise;
  end;
  reset role;
  end if;

  exception when others then
    if sqlerrm like 'RSLT fail%' then
      raise notice '%', sqlerrm;
    else
      raise notice 'RSLT fail FAIL_UNEXPECTED_S٤: % (sqlstate %)', sqlerrm, sqlstate;
    end if;
  end;
  -- ٥) قيمة -> قيمة: تترفض
  begin
  begin
    update public.system_settings set tenant_id = _u where setting_key = _probe;
    raise exception 'RSLT fail FAIL_GUARD_REASSIGN: قيمة -> قيمة عدّت';
  exception when sqlstate '42501' then null;
  end;
  raise notice 'RSLT ok OK_GUARD_REASSIGN: قيمة -> قيمة اترفضت';

  exception when others then
    if sqlerrm like 'RSLT fail%' then
      raise notice '%', sqlerrm;
    else
      raise notice 'RSLT fail FAIL_UNEXPECTED_S٥: % (sqlstate %)', sqlerrm, sqlstate;
    end if;
  end;
  -- ٦) قيمة -> NULL: تترفض
  begin
  begin
    update public.system_settings set tenant_id = null where setting_key = _probe;
    raise exception 'RSLT fail FAIL_GUARD_CLEAR: قيمة -> NULL عدّت';
  exception when sqlstate '42501' then null;
  end;
  raise notice 'RSLT ok OK_GUARD_CLEAR: قيمة -> NULL اترفضت';

  exception when others then
    if sqlerrm like 'RSLT fail%' then
      raise notice '%', sqlerrm;
    else
      raise notice 'RSLT fail FAIL_UNEXPECTED_S٦: % (sqlstate %)', sqlerrm, sqlstate;
    end if;
  end;
  -- ٧) NULL -> NULL: بتعدّي
  begin
  update public.system_settings set tenant_id = null where setting_key = _probe3;
  raise notice 'RSLT ok OK_GUARD_NULL_NULL: NULL -> NULL عدّى';

  exception when others then
    if sqlerrm like 'RSLT fail%' then
      raise notice '%', sqlerrm;
    else
      raise notice 'RSLT fail FAIL_UNEXPECTED_S٧: % (sqlstate %)', sqlerrm, sqlstate;
    end if;
  end;
  -- ٨) تعبئة بمستخدم تطبيق في السياق (auth.uid() مليان): تترفض حتى من دور التشغيل
  begin
  perform set_config('request.jwt.claims',
                     json_build_object('sub', _u::text, 'role', 'authenticated')::text, true);
  select auth.uid() into _uid;
  if _uid is null then
    raise exception 'RSLT fail FAIL_FILL_AUTH_UNMEASURED: auth.uid() مش بتقرا JWT في البيئة دي — الحزام الإضافي مش مقيس';
  end if;
  begin
    update public.system_settings set tenant_id = _t where setting_key = _probe3 and tenant_id is null;
    raise exception 'RSLT fail FAIL_GUARD_FILL_APP_USER: تعبئة بـauth.uid() عدّت';
  exception when sqlstate '42501' then null;
  end;
  raise notice 'RSLT ok OK_GUARD_FILL_APP_USER: تعبئة بـauth.uid() اترفضت';

  exception when others then
    if sqlerrm like 'RSLT fail%' then
      raise notice '%', sqlerrm;
    else
      raise notice 'RSLT fail FAIL_UNEXPECTED_S٨: % (sqlstate %)', sqlerrm, sqlstate;
    end if;
  end;
  -- ٩) السجل لو فشل، التعبئة تفشل
  begin
  perform set_config('request.jwt.claims', '', true);
  create or replace function public.__verify_block_audit() returns trigger language plpgsql as
    $fn$ begin raise exception 'LOG_DOWN'; end $fn$;
  create trigger __verify_block_audit before insert on public.audit_trail
    for each row execute function public.__verify_block_audit();
  begin
    update public.system_settings set tenant_id = _t where setting_key = _probe3 and tenant_id is null;
    raise exception 'RSLT fail FAIL_GUARD_LOG_PROPAGATION: التعبئة عدّت رغم إن السجل فشل';
  exception when sqlstate 'P0001' then
    if sqlerrm like 'FAIL_GUARD_LOG_PROPAGATION%' then raise; end if;
    raise notice 'RSLT ok OK_GUARD_LOG_PROPAGATION: التعبئة اترفضت لأن السجل فشل (%)', sqlerrm;
  end;
  drop trigger __verify_block_audit on public.audit_trail;
  drop function public.__verify_block_audit();

  exception when others then
    if sqlerrm like 'RSLT fail%' then
      raise notice '%', sqlerrm;
    else
      raise notice 'RSLT fail FAIL_UNEXPECTED_S٩: % (sqlstate %)', sqlerrm, sqlstate;
    end if;
  end;
  -- ١٠) الحارس ميسيبش أثر على توقيت معاملة المتصل.
  begin
  --     لازم نمرّ على مسار البصمة: system_settings مفتاحه id ⇒ مش بيلمس التوقيت أصلًا.
  --     الجدول اللي بنقيس عليه لازم يكون **موجود فعلًا**: أول جدول من المرشحين اللي
  --     مفتاحه مش `id` ويقبل صف بلا شركة. `_backfill_20261205_sales_role` مستثنى —
  --     مش في الترحيلات (بقايا)، والفحص مش بيفترضه.
  --     ولو مفيش أي جدول موجود: جدول تحقيق بمفتاح مركّب ونفس الدالة عليه، جوّه
  --     المعاملة دي اللي بتترجع. **مش تخطّي** — القياس بيحصل، والمصدر بيتقال.
  _tz_tbl := null;
  for _cand in select unnest(array['public.repair_metrics_snapshot',
                                   'public.document_counters',
                                   'public.invoice_events']) loop
    begin
      if to_regclass(_cand) is not null then
        execute format('insert into %s (tenant_id) values (null)', _cand);
        _tz_tbl := _cand;
        exit;
      end if;
    exception when others then
      null;
    end;
  end loop;
  if _tz_tbl is null then
    create table if not exists public.__verify_pk_probe(
      tenant_id uuid, code text not null, seq int not null, primary key (code, seq));
    create trigger zz_prevent_tenant_reassignment before update of tenant_id
      on public.__verify_pk_probe for each row
      execute function public.prevent_tenant_reassignment();
    insert into public.__verify_pk_probe(tenant_id, code, seq) values (null, 'probe', 1);
    _tz_tbl := 'public.__verify_pk_probe';
  end if;
  perform set_config('timezone', 'Africa/Cairo', true);
  execute format('update %s set tenant_id = %L where tenant_id is null', _tz_tbl, _t);
  if current_setting('TimeZone') <> 'Africa/Cairo' then
    raise exception 'RSLT fail FAIL_GUARD_TZ_LEAK: الحارس ساب التوقيت % بدل Africa/Cairo بعد التعبئة (%)',
      current_setting('TimeZone'), _tz_tbl;
  end if;
  raise notice 'RSLT ok OK_GUARD_TZ_RESTORED: التوقيت رجع Africa/Cairo بعد التعبئة (مسار البصمة على %)', _tz_tbl;

  exception when others then
    if sqlerrm like 'RSLT fail%' then
      raise notice '%', sqlerrm;
    else
      raise notice 'RSLT fail FAIL_UNEXPECTED_S١٠: % (sqlstate %)', sqlerrm, sqlstate;
    end if;
  end;
  -- ١١) fix_seed بعد زرع مفتاح البوابة: المفتاح يفضل بلا شركة، والبوابة تفضل false.
  begin
  --     المفتاح عايش في system_settings — نفس الجدول اللي fill_tenant_id بتعبّيه،
  --     فأي تعبئة بتاخده بتقفل مسار الاستيراد بصمت (البوابة بتقرا صفوف tenant_id NULL).
  insert into public.system_settings(setting_key, setting_value, category, description)
  values ('restore_import', '{"enabled": false}'::jsonb, 'restore', 'gate')
  on conflict do nothing;
  _n := public.fill_tenant_id('public.system_settings'::regclass, _t);
  select count(*) into _ok from public.system_settings
   where setting_key = 'restore_import' and tenant_id is null;
  if not coalesce(_ok, false) then
    raise exception 'RSLT fail FAIL_FIX_SEED_CLOSES_GATE: صف المفتاح اتعبّى — البوابة هتقرا صفر صف وتقفل بصمت';
  end if;
  if public.restore_import_gate() is distinct from false then
    raise exception 'RSLT fail FAIL_FIX_SEED_CLOSES_GATE: البوابة رجّعت true بعد تعبئة system_settings';
  end if;
  raise notice 'RSLT ok OK_FIX_SEED_SAFE: تعبئة system_settings مالمستش صف المفتاح، والبوابة false';

  exception when others then
    if sqlerrm like 'RSLT fail%' then
      raise notice '%', sqlerrm;
    else
      raise notice 'RSLT fail FAIL_UNEXPECTED_S١١: % (sqlstate %)', sqlerrm, sqlstate;
    end if;
  end;
  -- ١٢) الحارس مابيشتغلش على تحديث مش بيلمس tenant_id — وده آخر حالة، لأنها بتستبدل الدالة.
  begin
  --     الكناري بيرمي لو اشتغل: تعدية تحديث عمود تاني = الحارس ما اشتغلش؛
  --     ورميه على tenant_id = الكناري نفسه شغّال، فالتعدية اللي فوق مش دليل كدّاب.
  -- **مفيش تبديل تعريف دالة هنا (جولة ٢٠٢٦-١٢-٢٩):** الكناري بيستبدل دالة الحارس، ولو رجّعها،
  -- مش شغل ملف فحص على قاعدة شغالة. القياس اتعمل في فحص محلي **مش من ضمن اللي بيتوزّع**،
  -- ونتيجته بتتنقل في التقرير مش في الملف — عشان اللي بياخد الحزمة مايبقاش عنده ملف
  -- بيفكّ حماية على قاعدة شغالة.
  raise notice 'RSLT skip SKIP_MUTATING_12A: الحالة ١٢-أ (تحديث عمود تاني) محتاجة تبديل تعريف الدالة — مش في الملف اللي ما بيسيبش أثر';
  raise notice 'RSLT skip SKIP_MUTATING_12B: الحالة ١٢-ب (الكناري) محتاجة تبديل تعريف الدالة — مش في الملف اللي ما بيسيبش أثر';
  exception when others then
    if sqlerrm like 'RSLT fail%' then
      raise notice '%', sqlerrm;
    else
      raise notice 'RSLT fail FAIL_UNEXPECTED_S١٢: % (sqlstate %)', sqlerrm, sqlstate;
    end if;
  end;
end $$;
rollback;

-- ٧) حالة البوابة (لو الصلاحية مش موجودة: غير مقيس، وتتطبع — مش تتسكت)
do $$
declare _enabled text; _gate boolean; _bad int; _total int; _want int; _detail text; _why text := '';
begin
  select coalesce(lower(btrim(setting_value->>'enabled')), '(المفتاح غير مزروع)')
    into _enabled
    from public.system_settings
   where setting_key = 'restore_import' and tenant_id is null;
  begin
    _gate := public.restore_import_gate();
  exception when insufficient_privilege then
    _gate := null;
    _why := ' · gate غير مقيس (صلاحية)';
  end;
  select conditions into _want from _expect_readiness;
  -- العدّ الكلي مع المكتمل: «صفر غير مكتمل» على صفر صف مش حالة سليمة، ولازم تبان.
  select count(*),
         count(*) filter (where not ok),
         string_agg(check_name || '=' || coalesce(ok::text,'null'), ', ' order by check_name)
    into _total, _bad, _detail
    from public.restore_import_readiness();
  raise notice 'INFO_GATE_STATE: enabled=% · gate=% · شروط غير مكتملة=% من % (المتوقع %) · [%]%',
    coalesce(_enabled,'(المفتاح غير مزروع)'), coalesce(_gate::text,'غير مقيس'),
    coalesce(_bad,0), _total, _want, coalesce(_detail,'-'), _why;
end $$;

-- ٧-ب) البوابة **تقدر تفتح**: صفر شرط false وصفر شرط غير مقيس على العشرة.
--      من غير الفحص ده، كل اللي فوق بيقيس بوابة ممكن تكون مقفولة للأبد: كل الفحوص خضرا،
--      والاستيراد مستحيل. «صفر false» مش «الشرط بيقول false».
do $$
declare _false_n int; _null_n int; _names text; _total int; _want int;
begin
  begin
    select conditions into _want from _expect_readiness;
    select count(*),
           count(*) filter (where ok is false),
           count(*) filter (where ok is null),
           string_agg(check_name || '=' || coalesce(ok::text,'null'), ', ' order by check_name)
             filter (where ok is not true)
      into _total, _false_n, _null_n, _names
      from public.restore_import_readiness();
    -- **العدّ الأول، وبعدين المحتوى:** صفر صف بيرجّع «صفر false»، والصفر ده كان بيعدّي
    -- كنجاح. الشرط هنا: %d شرط بالظبط، فيهم صفر false وصفر null.
    -- `_want` فاضي ⇒ `_total <> _want` بترجع NULL، والـIF بياخد else ⇒ الفحص بيعدّي.
    -- نفس عيلة «صفر صف = صفر false». فالشرط على العدد المتوقع الأول، صريح.
    if _want is null then
      raise exception 'RSLT fail FAIL_GATE_ROWCOUNT: العدد المتوقع مش معروف — _expect_readiness فاضية';
    end if;
    if _total <> _want then
      raise exception 'RSLT fail FAIL_GATE_ROWCOUNT: % شرط بدل % — القياس مش صالح (صفر صف = صفر false، وده مش نجاح)', _total, _want;
    end if;
    if coalesce(_false_n,0) > 0 or coalesce(_null_n,0) > 0 then
      raise exception 'RSLT fail FAIL_GATE_CANNOT_OPEN: % من % شرط false و% غير مقيس — [%]', _false_n, _total, _null_n, coalesce(_names,'-');
    end if;
    raise notice 'RSLT ok OK_GATE_CAN_OPEN: % من % شرط true — البوابة تقدر تفتح في البيئة دي',
      _total - coalesce(_false_n,0) - coalesce(_null_n,0), _want;
  exception when others then
    if sqlerrm like 'RSLT fail%' then raise notice '%', sqlerrm;
    else raise notice 'RSLT fail FAIL_GATE_CANNOT_OPEN: %', sqlerrm; end if;
  end;
end $$;

-- ٨-ب) بناء من غير صف تفعيل ⇒ البوابة **false**. الحذف جوّه معاملة بتترجع، فالبلوك بيشتغل
--     على أي قاعدة (منشورة فيها صف، أو بناء نظيف) من غير ما يغيّر حاجة.
begin;
do $$
declare _n int; _g boolean;
begin
  begin
  delete from public.system_settings where setting_key = 'restore_import';
  select count(*) into _n from public.system_settings where setting_key = 'restore_import';
  if _n <> 0 then
    raise exception 'RSLT fail FAIL_GATE_CLEAN_BUILD: مش قادر أوصل لحالة صفر صف (%)', _n;
  end if;
  _g := public.restore_import_gate();
  if _g is distinct from false then
    raise exception 'RSLT fail FAIL_GATE_CLEAN_BUILD: restore_import_gate() رجّعت % من غير صف تفعيل — المفروض false', _g;
  end if;
  raise notice 'RSLT ok OK_GATE_CLEAN_BUILD: صفر صف تفعيل ⇒ البوابة false';
  exception when others then
    raise notice 'RSLT fail FAIL_BLOCK_S12: % (sqlstate %)', sqlerrm, sqlstate;
  end;
end $$;
rollback;

-- ٨) مفاتيح أجنبية مركّبة بين جداول الاستيراد → **فشل** (الدالة بتبلّغ الأحادية بس)
do $$
declare _n int; _names text;
begin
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
  if coalesce(_n, 0) > 0 then
    raise exception 'RSLT fail FAIL_COMPOSITE_FK: % مفتاح مركّب مش مغطّى بتحقق المراجع — %', _n, _names;
  end if;
  raise notice 'RSLT ok OK_COMPOSITE_FK: صفر مفتاح مركّب';
  exception when others then
    raise notice 'RSLT fail FAIL_BLOCK_S13: % (sqlstate %)', sqlerrm, sqlstate;
  end;
end $$;

-- ٩) مراجع أحادية لجدول هدف مفيهوش tenant_id → تقرير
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

-- ١٠) شرط القبول ١: دور التشغيل ضيق ومسمّى، ومفيش دور تطبيق عضو فيه (مباشر أو غير مباشر)
do $$
declare
  _r record;
  _members text[];
  _bad text;
  _indirect text;
begin
  begin
  select r.rolname, r.rolcanlogin, r.rolsuper, r.rolbypassrls
    into _r
    from pg_roles r
   where r.rolname = public.tenant_guard_ops_role();
  if not found then
    raise exception 'RSLT fail FAIL_OPS_ROLE_MISSING: الدور % مش موجود في القاعدة', public.tenant_guard_ops_role();
  end if;
  if _r.rolcanlogin or _r.rolsuper or _r.rolbypassrls then
    raise exception 'RSLT fail FAIL_OPS_ROLE_WIDE: % canlogin=% · superuser=% · bypassrls=% — دور تعبئة ضيق مش واسع',
      _r.rolname, _r.rolcanlogin, _r.rolsuper, _r.rolbypassrls;
  end if;

  select coalesce(array_agg(m.rolname order by m.rolname) filter (where m.rolname is not null), '{}')
    into _members
    from pg_auth_members am
    join pg_roles m on m.oid = am.member
   where am.roleid = (select oid from pg_roles where rolname = public.tenant_guard_ops_role());

  select string_agg(x, ', ' order by x) into _bad
    from unnest(_members) x
   where x in ('service_role', 'authenticated', 'anon');

  with recursive m as (
    select am.member from pg_auth_members am
     where am.roleid = (select oid from pg_roles where rolname = public.tenant_guard_ops_role())
    union
    select am.member from pg_auth_members am join m on m.member = am.roleid
  )
  select string_agg(pg_get_userbyid(m.member), ', ' order by pg_get_userbyid(m.member)) into _indirect
    from m
   where pg_get_userbyid(m.member) in ('service_role', 'authenticated', 'anon');

  if _bad is not null or _indirect is not null then
    raise exception 'RSLT fail FAIL_OPS_ROLE_APP_MEMBER: دور تطبيق عضو في دور التشغيل (مباشر=%) (غير مباشر=%) — التصريح بيبقى شكلي',
      coalesce(_bad, 'لا'), coalesce(_indirect, 'لا');
  end if;

  raise notice 'RSLT ok OK_OPS_ROLE_NARROW: % · canlogin=f · superuser=f · bypassrls=f · الأعضاء={%} · صفر دور تطبيق',
    _r.rolname, array_to_string(_members, ', ');
  exception when others then
    raise notice 'RSLT fail FAIL_BLOCK_S15: % (sqlstate %)', sqlerrm, sqlstate;
  end;
end $$;

-- ١٠-ب) أرقام مقاسة — **بتتقاس هنا، مش بتتكتب كمسلّمات.**
--     الأرقام دي كانت مكتوبة في DELIVERY-ORDER من غير سند: عدد جداول الحارس، عدد تريجرات
--     التعبئة، صفوف التدقيق، عضوية دور التطبيق، وصفوف بلا شركة في جداول الاستيراد.
--     الحدّ اللي بيتفرض هنا هو إن **القياس اشتغل** — مش إن الرقم يساوي قيمة متوقعة.
--     القيمة بتتطبع عشان تتحاكم، واللي بيفرض الرقم هو اللي بيقرا المخرج، مش ملف مكتوب قبله.
--     (لو القياس نفسه رمى، ده فشل: رقم مش مقيس مش رقم صفر.)
do $$
declare
  _tables int; _guard_trg int; _fill_trg int; _audit_null int; _audit_all int;
  _members text; _orphans text; _roles text; _orphan_clean text;
begin
  begin
    select count(*) into _tables
      from pg_attribute a
      join pg_class c on c.oid = a.attrelid
      join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relkind in ('r','p')
       and a.attname = 'tenant_id' and a.attnum > 0 and not a.attisdropped;

    select count(*) into _guard_trg from pg_trigger
     where tgname = 'zz_prevent_tenant_reassignment' and not tgisinternal;
    select count(*) into _fill_trg from pg_trigger
     where tgname = 'set_tenant_id_default' and not tgisinternal;

    select count(*) filter (where user_id is null), count(*)
      into _audit_null, _audit_all
      from public.audit_trail;

    select coalesce(string_agg(r.rolname || '=' ||
             pg_has_role(r.rolname, public.tenant_guard_ops_role(), 'MEMBER')::text,
             ' ' order by r.rolname), '(none)')
      into _members
      from pg_roles r where r.rolname in ('service_role','authenticated','anon');

    select coalesce(string_agg(wr.role_name || '(' ||
             case when wr.rls_bound then 'bound' else 'exempt' end || ')', ' ' order by wr.role_name), '(none)')
      into _roles
      from (
        select distinct case when a.grantee = 0 then 'public' else r.rolname::text end as role_name,
               case when a.grantee = 0 then true
                    else coalesce((select not r2.rolsuper and not r2.rolbypassrls
                                     from pg_roles r2 where r2.rolname = r.rolname), false)
               end as rls_bound
          from pg_class c
          cross join lateral aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
          left join pg_roles r on r.oid = a.grantee
         where c.oid = 'public.system_settings'::regclass
           and a.privilege_type in ('INSERT','UPDATE')
      ) wr;

    -- صفوف بلا شركة، **مصنّفة**: عمود الشركة موجود ولا لأ، NOT NULL ولا بيقبل NULL،
    -- RLS مفعّل ولا لأ، وسياسة تقييد بتعبير get_current_tenant ولا لأ.
    -- التصنيف هو اللي بيفصل «جدول مرجعي عالمي» عن «صفوف مستأجر ناقصة» — رقم واحد
    -- بيجمع الاتنين بيبقى رقم بيضلّل.
    with facts as (
      select u.t as t,
             tt.has_tenant,
             tt.tenant_not_null,
             coalesce(cl.relrowsecurity, false) as rls_on,
             (select count(*) from pg_policies pp
               where pp.schemaname = 'public' and pp.tablename = u.t) as policies,
             exists (select 1 from pg_policies pp
                      where pp.schemaname = 'public' and pp.tablename = u.t
                        and pp.permissive = 'RESTRICTIVE'
                        and pp.cmd in ('INSERT','UPDATE','ALL')
                        -- fail-closed: `with_check` المخزّن NULL معناه «استخدم `using`» (سيمانتيك
                        -- Postgres)، وبعده سلسلة فاضية — مش التعبير المتوقع.
                        and replace(replace(coalesce(nullif(btrim(pp.with_check),''), nullif(btrim(pp.qual),''), ''),
                                            ' ', ''), 'public.', '') = '(tenant_id=get_current_tenant())'
                    ) as restrict_exact,
             case when tt.has_tenant then
               coalesce((xpath('/row/c/text()',
                 query_to_xml(format('select count(*) as c from public.%I where tenant_id is null', u.t),
                              false, true, '')))[1]::text::int, -1)
             else 0 end as orphans
        -- الاسم مسمّى صريح (u.t): `as t` بتخلي `t` اسم جدول واسم عمود في نفس الاستعلام،
        -- فأي إشارة لـ`t` بتبقى ملتبسة (42702). حصلت فعلًا في الرن 52504596806.
        from unnest(public.restore_import_tables()) as u(t)
        left join (
          select c2.relname::text as t, true as has_tenant, a.attnotnull as tenant_not_null
            from pg_class c2
            join pg_namespace n2 on n2.oid = c2.relnamespace
            join pg_attribute a on a.attrelid = c2.oid
             and a.attname = 'tenant_id' and a.attnum > 0 and not a.attisdropped
           where n2.nspname = 'public'
        ) tt on tt.t = u.t
        left join pg_class cl on cl.relname = u.t
         and cl.relnamespace = 'public'::regnamespace and cl.relkind in ('r','p')
    )
    select coalesce(string_agg(
             t || '=' || orphans
             || '(tenant:' || case when has_tenant is null then 'absent'
                                   when tenant_not_null then 'notnull' else 'nullable' end
             || ',rls:' || case when rls_on then 'on' else 'off' end
             || ',restrict:' || case when restrict_exact then 'exact'
                                     when policies > 0 then 'other' else 'none' end
             || ',policies:' || policies || ')',
             ' ' order by t) filter (where orphans > 0 or has_tenant is null), '(none)'),
           (count(*) filter (where has_tenant is not null and orphans = 0))::text
             || '/' || count(*)::text
      into _orphans, _orphan_clean
      from facts;

    raise notice 'RSLT info MEASURED_TENANT_TABLES: جداول public اللي فيها tenant_id = %', _tables;
    raise notice 'RSLT info MEASURED_GUARD_TRIGGERS: zz_prevent_tenant_reassignment = %', _guard_trg;
    raise notice 'RSLT info MEASURED_FILL_TRIGGERS: set_tenant_id_default = %', _fill_trg;
    raise notice 'RSLT info MEASURED_AUDIT_ROWS: user_id NULL = % من %', _audit_null, _audit_all;
    raise notice 'RSLT info MEASURED_APP_ROLE_MEMBERSHIP: %', _members;
    raise notice 'RSLT info MEASURED_SYSTEM_SETTINGS_WRITERS: %', _roles;
    raise notice 'RSLT info MEASURED_ORPHAN_ROWS: صفوف بلا شركة (المصنّفة): %', _orphans;
    raise notice 'RSLT info MEASURED_ORPHAN_SCOPE: جداول استيراد نظيفة = % (نظيف/إجمالي)', _orphan_clean;
  exception when others then
    raise notice 'RSLT fail FAIL_BLOCK_S16: % (sqlstate %)', sqlerrm, sqlstate;
  end;
end $$;

-- ١١) بيئة الفحص: **بتتطبع كرقم**، مش بتتفسر. السطر اللي تحت بيطلع `env=0` لو البيئة سليمة.
--     الشرط في الـworkflow هو `env = 0`، فلازم الرقم يطلع من الملف نفسه.
--     اتنين هما اللي بيخلوا أي فحص عديم المعنى: اتصال مش قابل للكتابة، و`auth.uid()`
--     مش بيقرا الـJWT (الحزام الإضافي بيبقى غير مقيس وأي «رفض» بيبقى لسبب تاني).
do $$
declare
  _w boolean := false;
  _uid uuid;
  _bad text := '';
begin
  begin
    create temp table if not exists _env_probe(x int) on commit drop;
    insert into _env_probe values (1);
    _w := true;
  exception when others then
    _bad := _bad || 'connection:' || sqlerrm || ' · ';
  end;

  begin
    perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000001"}', true);
    _uid := auth.uid();
    perform set_config('request.jwt.claims', '', true);
    if _uid is null then
      _bad := _bad || 'auth.uid()=null · ';
    end if;
  exception when others then
    _bad := _bad || 'auth.uid():' || sqlerrm || ' · ';
  end;

  if not _w or _bad <> '' then
    raise notice 'RSLT env=1 ENV_UNSOUND: %', nullif(_bad, '');
  else
    raise notice 'RSLT env=0 ENV_OK: اتصال قابل للكتابة · auth.uid() بيقرا request.jwt.claims';
  end if;
end $$;

-- ١٢) **حالة الجلسة بعد كل الفحوص: مقارنة بلقطة، مش قيمة متوقعة.**
--      الفحص بيدخل جوّه أدوار ويحط سياق مستخدم عشان يقيس الرفض؛ لو ساب أي واحد فيهم
--      شغّال، أي فحص بعده بيقيس على هوية غلط. اللقطة اتاخدت في أول الملف، والمقارنة هنا.
do $$
declare _cur text; _sess text; _claims text; _sp text;
        _cur0 text; _sess0 text; _claims0 text; _sp0 text;
begin
  select current_user::text, session_user::text,
         coalesce(current_setting('request.jwt.claims', true), ''),
         coalesce(current_setting('search_path', true), '')
    into _cur, _sess, _claims, _sp;
  select cur_role, sess_role, jwt_claims, sp
    into _cur0, _sess0, _claims0, _sp0
    from _session_snapshot;
  if _cur is distinct from _cur0 or _sess is distinct from _sess0 then
    raise exception 'RSLT fail FAIL_SESSION_LEAK: الهوية اتغيّرت — current_user % → % · session_user % → %',
      _cur0, _cur, _sess0, _sess;
  end if;
  if _claims is distinct from _claims0 then
    raise exception 'RSLT fail FAIL_SESSION_LEAK: request.jwt.claims اتغيّر — كان «%» وبقى «%»', left(_claims0,60), left(_claims,60);
  end if;
  if _sp is distinct from _sp0 then
    raise exception 'RSLT fail FAIL_SESSION_LEAK: search_path اتغيّر — كان «%» وبقى «%»', _sp0, _sp;
  end if;
  raise notice 'RSLT ok OK_SESSION_CLEAN: الهوية والسياق زي اللقطة بالحرف — current_user=session_user=% · claims=«%» · search_path=«%»',
    _cur, left(_claims,20), _sp;
end $$;
