-- =====================================================================
-- supabase/tests/verify_tenant_guard.sql
-- فحص بوابة استيراد البيانات وحارس الشركة — لحزمة
-- supabase/migrations/20261229120000_restore_contracts_and_tenant_guard.sql
--
-- بيتنفّذ بـ: psql -v ON_ERROR_STOP=1 -f verify_tenant_guard.sql
-- الفحص **بيرمي** على أي نقص، فالكود بيرجع غير صفر لوحده.
--
-- الترتيب مقصود: الدوال الأول (لأن فحص التريجر بيعتمد على وجود الدالة)، وبعده التريجر.
-- "غير مقيس" = FAIL، مش تخطّي — إلا اللي بيتقال صريح في مكانه.
-- محتاج اتصال **قابل للكتابة** (القياس الإيجابي بيعمل insert جوّه معاملة بتترجع — بلوك ٦).
-- =====================================================================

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
  select count(*), string_agg(x.sig, ', ' order by x.sig) into _n, _names
    from (values ('public.restore_import_tables()'),
                 ('public.restore_table_contract(text[])'),
                 ('public.restore_reference_contract(text[])'),
                 ('public.prevent_tenant_reassignment()'),
                 ('public.restore_import_gate()'),
                 ('public.restore_import_readiness()')) as x(sig)
   where to_regprocedure(x.sig) is null;
  if coalesce(_n, 0) > 0 then
    raise exception 'FAIL_MISSING_FUNCTION: % دالة ناقصة أو بتوقيع مختلف — %', _n, _names;
  end if;
  raise notice 'OK_MISSING_FUNCTION: الدوال الستة موجودة بتوقيعها الصحيح';
end $$;

-- ٢) المنح: service_role عنده الخمسة، وauthenticated/anon مالهمش حاجة من الستة
do $$
declare _g int; _t int; _bad text; _leak text;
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
               'public.restore_import_readiness()'
             ]) as sig
    ) s;
  if _g < _t then
    raise exception 'FAIL_MISSING_GRANT: service_role مش قادر ينفّذ % من % — %', _t - _g, _t, coalesce(_bad,'?');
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
    raise exception 'FAIL_EXCESS_GRANT: دوال مسار الاستيراد متاحة لدور غير مخوّل — %', _leak;
  end if;
  raise notice 'OK_GRANTS: service_role % من % · صفر منح لـauthenticated/anon', _g, _t;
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
  select string_agg(x, ', ' order by x) into _extra   from unnest(_db) x     where x <> all(_pinned);
  select string_agg(x, ', ' order by x) into _missing from unnest(_pinned) x where x <> all(_db);
  if _extra is not null or _missing is not null then
    raise exception 'FAIL_IMPORT_LIST_DRIFT: زايد في SQL [%] · ناقص من SQL [%]',
      coalesce(_extra,'-'), coalesce(_missing,'-');
  end if;
  raise notice 'OK_IMPORT_LIST: % جدول، مطابقة للقائمة المثبّتة', cardinality(_db);
end $$;

-- ٤) التريجر: موجود · مفعّل · BEFORE · ROW · UPDATE · على الدالة الصح · وبيغطي عمود tenant_id
--    (tgattr فاضي = التريجر على كل أعمدة UPDATE، وده بيغطي tenant_id كمان — مقبول)
do $$
declare _n int; _names text; _bad int; _bad_names text;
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
                and (t.tgattr::text = ''
                     or case when t.tgattr::text = '' then true
                             else w.attnum = any (string_to_array(t.tgattr::text, ' ')::int2[])
                        end)
           ) as has_guard
      from want w
  )
  select count(*) filter (where not has_guard),
         string_agg(relname, ', ' order by relname) filter (where not has_guard)
    into _n, _names
    from ok;
  if coalesce(_n, 0) > 0 then
    raise exception 'FAIL_MISSING_TRIGGER: % جدول بلا حارس فعّال (BEFORE ROW UPDATE على الدالة الصح) — %', _n, _names;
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
          or not (t.tgattr::text = ''
                  or case when t.tgattr::text = '' then true
                          else w.attnum = any (string_to_array(t.tgattr::text, ' ')::int2[])
                     end));
  if coalesce(_bad, 0) > 0 then
    raise exception 'FAIL_TRIGGER_SHAPE: % تريجر موجود بشكل غلط (معطّل/بعدي/جملة/دالة تانية/عمود غلط) — %', _bad, _bad_names;
  end if;
  raise notice 'OK_TRIGGER: كل جدول فيه tenant_id عليه حارس فعّال';
end $$;

-- ٥) صف المفتاح واحد بالكتير
do $$
declare _n int;
begin
  select count(*) into _n from public.system_settings
   where setting_key = 'restore_import' and tenant_id is null;
  if _n > 1 then
    raise exception 'FAIL_SETTINGS_DUPLICATE: % صف للمفتاح بـtenant_id NULL — القراءة تبقى غامضة', _n;
  end if;
  raise notice 'OK_SETTINGS_SINGLE_ROW: % صف', _n;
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
  _err text;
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
                            or coalesce(with_check,'') ilike '%tenant_id%')) >= 1,
    format('insert=%s · update=%s',
           count(*) filter (where permissive = 'RESTRICTIVE'
                              and ('authenticated' = any(roles) or 'public' = any(roles))
                              and cmd in ('INSERT','ALL')),
           count(*) filter (where permissive = 'RESTRICTIVE'
                              and ('authenticated' = any(roles) or 'public' = any(roles))
                              and cmd in ('UPDATE','ALL')))
    into _pol_ok, _detail
    from pg_policies
   where schemaname = 'public' and tablename = 'system_settings';
  if not coalesce(_pol_ok, false) then
    raise exception 'FAIL_SETTINGS_POLICY: سياسات RESTRICTIVE ناقصة أو بلا شرط tenant_id — %', _detail;
  end if;

  -- القياس الإيجابي: صف بلا شركة، كـowner، ثم هل authenticated يشوفه؟ ثم هل يقدر يزرع مثله؟
  begin
    insert into public.system_settings(setting_key, setting_value, category, description)
    values (_probe, '{}'::jsonb, 'probe', 'rls probe — يُرجَع');
    select count(*) into _owner_rows from public.system_settings where setting_key = _probe;

    set local role authenticated;
    select count(*) into _auth_rows from public.system_settings where setting_key = _probe;
    reset role;

    begin
      set local role authenticated;
      insert into public.system_settings(setting_key, setting_value, category, description)
      values (_probe || '_x', '{}'::jsonb, 'probe', 'rls probe — يُرجَع');
      reset role;
    exception when others then
      begin reset role; exception when others then null; end;
      _auth_insert_blocked := true;
      _err := sqlerrm;
    end;
  exception when others then
    begin reset role; exception when others then null; end;
    raise exception 'FAIL_SETTINGS_ISOLATION_UNMEASURED: القياس الإيجابي مش ممكن في الاتصال ده (محتاج اتصال قابل للكتابة) — %', sqlerrm;
  end;

  if coalesce(_owner_rows, 0) < 1 then
    raise exception 'FAIL_SETTINGS_ISOLATION_UNMEASURED: المالك مش شايف الصف اللي زرعه — القياس مش صالح';
  end if;
  if coalesce(_auth_rows, 0) > 0 then
    raise exception 'FAIL_SETTINGS_ISOLATION: authenticated شايف % صف بلا شركة', _auth_rows;
  end if;
  if not _auth_insert_blocked then
    raise exception 'FAIL_SETTINGS_ISOLATION: authenticated قدر يزرع صف tenant_id NULL — البوابة مكشوفة';
  end if;

  raise notice 'OK_SETTINGS_ISOLATION: المالك شاف ١ · authenticated شاف ٠ · insert اتمنع (%)', left(_err, 60);
end $$;

rollback;  -- صفوف الـprobe ماتترسبش

-- ٦-ب) شكل الـinsert في audit_trail: مفيش عمود إلزامي تاسع.
--     الحارس بيمسّمى ٨ أعمدة. أي عمود NOT NULL بلا default/identity على المنشورة بس (انحراف عن الريبو)
--     ⇒ كل تعبئة تفشل في الإنتاج والـCI أخضر. البلوك ده بيقفل الفرق ده.
do $$
declare _bad text;
begin
  select string_agg(attname, ', ') into _bad
    from pg_attribute
   where attrelid = 'public.audit_trail'::regclass
     and attnum > 0 and not attisdropped
     and attnotnull and not atthasdef and attidentity = ''
     and attname not in ('tenant_id','user_id','table_name','record_id','operation',
                         'before_value','after_value','changed_fields');
  if _bad is not null then
    raise exception 'FAIL_AUDIT_INSERT_SHAPE: audit_trail فيه أعمدة إلزامية زيادة (%). الحارس بيكتب ٨ أعمدة بس، فالتعبئة هتفشل', _bad;
  end if;
  raise notice 'OK_AUDIT_INSERT_SHAPE: مفيش عمود إلزامي تاسع على audit_trail';
end $$;

-- ٧) سلوك الحارس — خمس حالات، جوّه معاملة بتترجع. شرط التعبئة محمي باختبار، مش بس بسطر في دالة.
begin;
do $$
declare
  _t uuid := 'a0000000-0000-0000-0000-000000000001';
  _u uuid := 'b0000000-0000-0000-0000-000000000002';
  _probe  text := '__guard_probe_'  || replace(gen_random_uuid()::text, '-', '');
  _probe2 text := '__guard_probe2_' || replace(gen_random_uuid()::text, '-', '');
  _rid uuid := gen_random_uuid();
  _ok boolean;
  _uid uuid;
begin
  -- تجهيز: صفّين بلا شركة، بتخطي التريجرز
  set local session_replication_role = replica;
  insert into public.system_settings(setting_key, setting_value, category, description)
  values (_probe, '{}'::jsonb, 'probe', 'guard test'), (_probe2, '{}'::jsonb, 'probe', 'guard test');
  set local session_replication_role = origin;

  -- ١) NULL -> قيمة: لازم يعدّي، ويكتب سطر في audit_trail (مش activity_logs)
  update public.system_settings set tenant_id = _t where setting_key = _probe and tenant_id is null;
  select count(*) = 1 into _ok
    from public.audit_trail
   where table_name = 'system_settings' and operation = 'UPDATE'
     and after_value ->> 'tenant_id' = _t::text
     and changed_fields @> array['tenant_id']
     and user_id is null
     and after_value ->> 'db_role' is not null
     and record_id = (select id from public.system_settings where setting_key = _probe);
  if not _ok then
    raise exception 'FAIL_GUARD_FILL_LOG: التعبئة عدّت بلا سطر audit_trail صحيح (changed_fields={tenant_id}، user_id NULL، db_role)';
  end if;
  select count(*) = 0 into _ok
    from public.activity_logs
   where entity_type = 'system_settings' and action = 'tenant_fill';
  if not _ok then
    raise exception 'FAIL_GUARD_FILL_LOG_PLACE: الحارس لسه بيكتب في activity_logs';
  end if;
  raise notice 'OK_GUARD_FILL: NULL -> قيمة عدّى + سطر audit_trail (changed_fields={tenant_id}، user_id NULL)';

  -- ٢) قيمة -> قيمة: لازم يرمي 42501
  begin
    update public.system_settings set tenant_id = _u where setting_key = _probe;
    raise exception 'FAIL_GUARD_REASSIGN: قيمة -> قيمة عدّت';
  exception when sqlstate '42501' then null;
  end;
  raise notice 'OK_GUARD_REASSIGN: قيمة -> قيمة اترفضت';

  -- ٣) قيمة -> NULL: لازم يرمي 42501
  begin
    update public.system_settings set tenant_id = null where setting_key = _probe;
    raise exception 'FAIL_GUARD_CLEAR: قيمة -> NULL عدّت';
  exception when sqlstate '42501' then null;
  end;
  raise notice 'OK_GUARD_CLEAR: قيمة -> NULL اترفضت';

  -- ٤) NULL -> NULL: لازم يعدّي
  update public.system_settings set tenant_id = null where setting_key = _probe2;
  raise notice 'OK_GUARD_NULL_NULL: NULL -> NULL عدّى';

  -- ٥) تعبئة بمستخدم تطبيق (auth.uid() مليان): لازم تترفض
  perform set_config('request.jwt.claims',
                     json_build_object('sub', _u::text, 'role', 'authenticated')::text, true);
  select auth.uid() into _uid;
  if _uid is null then
    raise exception 'FAIL_FILL_AUTH_UNMEASURED: auth.uid() مش بتقرا JWT في البيئة دي — التصريح بالتعبئة مش مقيس';
  end if;
  begin
    update public.system_settings set tenant_id = _t where setting_key = _probe2 and tenant_id is null;
    raise exception 'FAIL_GUARD_FILL_APP_USER: تعبئة من مستخدم تطبيق عدّت';
  exception when sqlstate '42501' then null;
  end;
  raise notice 'OK_GUARD_FILL_APP_USER: تعبئة بـauth.uid() اترفضت';

  -- ٦) السجل لو فشل، التعبئة تفشل. تريجر مؤقت بيرمي على audit_trail، وجوّه المعاملة دي بس.
  perform set_config('request.jwt.claims', '', true);
  create or replace function public.__verify_block_audit() returns trigger language plpgsql as
    $fn$ begin raise exception 'LOG_DOWN'; end $fn$;
  create trigger __verify_block_audit before insert on public.audit_trail
    for each row execute function public.__verify_block_audit();
  begin
    update public.system_settings set tenant_id = _t where setting_key = _probe2 and tenant_id is null;
    raise exception 'FAIL_GUARD_LOG_PROPAGATION: التعبئة عدّت رغم إن السجل فشل';
  exception when sqlstate 'P0001' then
    if sqlerrm like 'FAIL_GUARD_LOG_PROPAGATION%' then raise; end if;
    raise notice 'OK_GUARD_LOG_PROPAGATION: التعبئة اترفضت لأن السجل فشل (%)', sqlerrm;
  end;
  drop trigger __verify_block_audit on public.audit_trail;
  drop function public.__verify_block_audit();

  -- ٧) الحارس ميسيبش أثر على توقيت معاملة المتصل.
  --    لازم نمرّ على مسار البصمة، أي على جدول مفتاحه مش `id uuid`: `system_settings` مفتاحه `id`،
  --    فالتوقيت مش بيتلمس أصلًا والاختبار عليه بيعدّي حتى لو الرجوع مش موجود.
  --    `_backfill_20261205_sales_role` مفتاحه `user_role_id` ⇒ بيدخل مسار الهاش.
  set local session_replication_role = replica;
  insert into public._backfill_20261205_sales_role(user_role_id, tenant_id) values (_rid, null);
  set local session_replication_role = origin;
  perform set_config('timezone', 'Africa/Cairo', true);
  update public._backfill_20261205_sales_role set tenant_id = _t where user_role_id = _rid;
  if current_setting('TimeZone') <> 'Africa/Cairo' then
    raise exception 'FAIL_GUARD_TZ_LEAK: الحارس ساب التوقيت % بدل Africa/Cairo بعد التعبئة', current_setting('TimeZone');
  end if;
  raise notice 'OK_GUARD_TZ_RESTORED: التوقيت رجع Africa/Cairo بعد التعبئة (مسار البصمة)';
end $$;
rollback;

-- ٧) حالة البوابة (لو الصلاحية مش موجودة: غير مقيس، وتتطبع — مش تتسكت)
do $$
declare _enabled text; _gate boolean; _bad int; _detail text; _why text := '';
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
  select count(*) filter (where not ok), string_agg(check_name || '=' || coalesce(ok::text,'null'), ', ' order by check_name)
    into _bad, _detail
    from public.restore_import_readiness();
  raise notice 'INFO_GATE_STATE: enabled=% · gate=% · شروط غير مكتملة=% · [%]%',
    coalesce(_enabled,'(المفتاح غير مزروع)'), coalesce(_gate::text,'غير مقيس'), coalesce(_bad,0), coalesce(_detail,'-'), _why;
end $$;

-- ٨) مفاتيح أجنبية مركّبة بين جداول الاستيراد → **فشل** (الدالة بتبلّغ الأحادية بس)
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
  if coalesce(_n, 0) > 0 then
    raise exception 'FAIL_COMPOSITE_FK: % مفتاح مركّب مش مغطّى بتحقق المراجع — %', _n, _names;
  end if;
  raise notice 'OK_COMPOSITE_FK: صفر مفتاح مركّب';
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
