-- =====================================================================
-- قياس حزمة المرحلة ١ (إقفال التسجيل) — على قاعدة فيها نسخة مطابقة للمنشورة
--
-- الاستخدام:
--   psql "$DB" -f supabase/tests/measure_phase1_signup_lockdown.sql
--
-- السكربت كله في معاملة واحدة وبينتهي بـ ROLLBACK: القاعدة بتفضل زي ما هي.
-- بيطبع اسم القاعدة في أول سطر، وبيرفض يشتغل لو اسم القاعدة postgres
-- (اسم قاعدة المنشورة).
--
-- كل خطوة بتتسجل في m_res، وفي الآخر بيطلع جدول النتايج. أي خطوة ok=false
-- بتخلي السكربت يفشل. كل الأرقام فروق (قبل/بعد) عشان السكربت يقدر يشتغل
-- على قاعدة فيها بيانات.
-- =====================================================================
\set ON_ERROR_STOP on
\set QUIET on

-- القياس ده بيتعمل على بناء مؤقت (CI). قاعدة الـCI اسمها postgres، فالسكربت
-- بيرفضها إلا لما الـflag يتقال صريحًا:
--   psql -v measure_allow_postgres=1 -f supabase/tests/measure_phase1_signup_lockdown.sql
-- الضمان الحقيقي مش اسم القاعدة: كل الكتابة (INSERT/UPDATE/DELETE + الميجريشنز
-- والتراجعات اللي تحت) جوّه المعاملة اللي بتفتح تحت وبترجع في آخر الملف.
\if :{?measure_allow_postgres}
\else
\set measure_allow_postgres 0
\endif
select set_config('measure.allow_postgres', :'measure_allow_postgres', false) as measure_flag \gset

begin;

select set_config('m.db', current_database(), true);

do $head$
begin
  raise notice 'MEASURE db=% · server=%', current_database(), current_setting('server_version');
  if current_database() = 'postgres'
     and coalesce(current_setting('measure.allow_postgres', true), '0') <> '1' then
    raise exception 'MEASURE ABORTED: القاعدة دي اسمها postgres — دي المنشورة، والقياس بيتعمل على نسخة.';
  end if;
end
$head$;

create temp table m_res (step text, ok boolean, detail text);
grant all on m_res to public;

-- ---------------------------------------------------------------------
-- أ) حالة ما قبل الحزمة — بتبني نفسها، مش مفترضة
--
-- بناء من الصفر (زي قاعدة الـCI) بيطبّق كل الميجريشنات، فبيوصل للحالة النهائية
-- على طول: مفيش لحظة في البناء تكون فيها الحزمة غير مطبقة. والحالة المنشورة
-- (handle_new_user القديمة + كتابة المتصفح على tenants) مش موجودة في أي ميجريشن
-- في المستودع، هي موجودة في تراجع الحزمة نفسه بس.
--
-- فبنعيد بناءها هنا بتراجع 20270102173000: idempotent، وحارسه بيقبل بصمة الحزمة
-- (8f3ce1db) وبصمة المنشورة (672dc9c5). وده كمان بيقيس التراجع نفسه: لو مانفعش،
-- A1/A2/A3 هتفشل وتقول إن التراجع مش بيرجّع الحالة المنشورة، مش إن القياس غلط.
--
-- مقيس على بناء من الشجرة (PG 16.2): قبل التراجع functiondef=8f3ce1db (len 654)،
-- بعده 672dc9c5 (len 1192)، وصلاحيات tenants رجعت insert/update/delete=true.
-- ---------------------------------------------------------------------
\ir ../rollbacks/20270102173000_phase1_signup_lockdown.rollback.sql

-- ---------------------------------------------------------------------
-- أ) حالة ما قبل الحزمة
-- ---------------------------------------------------------------------
-- A1 and C1 measure what handle_new_user DOES, not which text it is. A pinned md5
-- passes only while the function is frozen: every legitimate change to it (a new column,
-- a new field) breaks the measurement and reads as a regression, which makes the check a
-- barrier to correct work instead of a guard. The behaviour that matters is stable: a
-- signup creates one profile, keeps an existing one, and creates no company and no
-- membership. The text is still printed, so a reader can see what was measured.
do $a1$
declare
  u uuid := gen_random_uuid();
  v_prof int;
  v_mem int;
  v_def text;
begin
  insert into auth.users (id, email, raw_user_meta_data)
  values (u, 'a1-before@example.test', '{"full_name":"A1 Before"}'::jsonb);

  select count(*) into v_prof from public.profiles where id = u;
  select count(*) into v_mem from public.user_tenants where user_id = u;
  v_def := lower(pg_get_functiondef('public.handle_new_user()'::regprocedure));

  -- At this point the rollback has put the published text back, and the published
  -- behaviour is the hole: a signup creates a profile AND a membership. The check states
  -- that in behaviour, not by matching a fingerprint.
  insert into m_res values (
    'A1 قبل الحزمة: التسجيل بيعمل بروفايل وعضوية (سلوك المنشورة، مش بصمة)',
    v_prof = 1 and v_mem >= 1
      and position('insert into public.profiles' in v_def) > 0,
    'profiles=' || v_prof || ' · memberships=' || v_mem || ' · len=' || length(v_def));
end
$a1$;

insert into m_res
select 'A2 قبل الحزمة: المتصفح عنده كتابة مباشرة على tenants',
       has_table_privilege('authenticated','public.tenants','INSERT')
         and has_table_privilege('authenticated','public.tenants','UPDATE')
         and has_table_privilege('authenticated','public.tenants','DELETE'),
       'insert=' || has_table_privilege('authenticated','public.tenants','INSERT') ||
       ' update=' || has_table_privilege('authenticated','public.tenants','UPDATE') ||
       ' delete=' || has_table_privilege('authenticated','public.tenants','DELETE') ||
       ' select=' || has_table_privilege('authenticated','public.tenants','SELECT');

-- أ٣) إعادة إنتاج العيب: التسجيل بيعمل شركة فاضية (بيتنفذ قبل تطبيق الحزمة)
do $pre$
declare
  v_id uuid := gen_random_uuid();
  v_tid uuid;
  v_accounts int;
  v_tenants int;
begin
  insert into auth.users (id, email, raw_user_meta_data)
  values (v_id, 'pre-signup@example.test', '{"full_name":"Pre Signup"}'::jsonb);

  select ut.tenant_id into v_tid from public.user_tenants ut where ut.user_id = v_id limit 1;
  select count(*) into v_accounts from public.chart_of_accounts c where c.tenant_id = v_tid;
  select count(*) into v_tenants from public.tenants where id = v_tid;

  insert into m_res values (
    'A3 قبل الحزمة: التسجيل بيعمل شركة',
    v_tenants = 1, 'tenants=' || v_tenants || ' · tenant=' || coalesce(v_tid::text,'(null)'));
  insert into m_res values (
    'A4 قبل الحزمة: الشركة اللي بتتولد فاضية — صفر دليل حسابات',
    v_accounts = 0, 'chart_of_accounts=' || v_accounts);

  insert into m_res values (
    'A5 قبل الحزمة (بعد #92): الدالة الصحية بتشوف ١٥ مفتاح منهم PURCHASE_DISCOUNT',
    (select count(*) from public.posting_map_health(v_tid) where problem = 'MISSING_KEY') = 15
      and exists (select 1 from public.posting_map_health(v_tid)
                   where problem = 'MISSING_KEY' and posting_key = 'PURCHASE_DISCOUNT'),
    'MISSING_KEY=' || (select count(*) from public.posting_map_health(v_tid) where problem = 'MISSING_KEY'));
end
$pre$;

-- ---------------------------------------------------------------------
-- ب) تطبيق الحزمة
-- 059000 بقت جزء الحزمة: بتضمن القيد 15 مفتاح والدالة الصحية لو حزمة المصالحة مش
-- في البناء. على قاعدة فيها #92/#99 هي no-op (NOTICE بس) ومابتغيّرش أي خطوة.
-- ---------------------------------------------------------------------
\ir ../migrations/20270102163000_phase1a_reconciliation_prereqs.sql
\ir ../migrations/20270102173000_phase1_signup_lockdown.sql
\ir ../migrations/20270102183000_provisioning_tenant_context.sql
\ir ../migrations/20270102193000_company_tax_rate.sql
\ir ../migrations/20270102203000_fiscal_period_registration_year.sql

-- ---------------------------------------------------------------------
-- ج) حالة ما بعد الحزمة
-- ---------------------------------------------------------------------
do $c1$
declare
  u uuid := gen_random_uuid();
  v_prof int;
  v_mem int;
  v_def text;
begin
  insert into auth.users (id, email, raw_user_meta_data)
  values (u, 'c1-after@example.test', '{"full_name":"C1 After"}'::jsonb);

  select count(*) into v_prof from public.profiles where id = u;
  select count(*) into v_mem from public.user_tenants where user_id = u;
  v_def := lower(pg_get_functiondef('public.handle_new_user()'::regprocedure));

  insert into m_res values (
    'C1 بعد الحزمة: التسجيل بيعمل بروفايل بس ومابيعملش شركة ولا عضوية (سلوك)',
    v_prof = 1 and v_mem = 0
      and position('insert into public.profiles' in v_def) > 0
      and position('on conflict' in v_def) > 0
      and position('insert into public.tenants' in v_def) = 0
      and position('user_tenants' in v_def) = 0,
    'profiles=' || v_prof || ' · memberships=' || v_mem || ' · len=' || length(v_def));
end
$c1$;

insert into m_res
select 'C2 الكتابة المباشرة على tenants اتقفلت والمتصفح لسه بيقرأ',
       not has_table_privilege('authenticated','public.tenants','INSERT')
         and not has_table_privilege('authenticated','public.tenants','UPDATE')
         and not has_table_privilege('authenticated','public.tenants','DELETE')
         and has_table_privilege('authenticated','public.tenants','SELECT'),
       'insert=' || has_table_privilege('authenticated','public.tenants','INSERT') ||
       ' update=' || has_table_privilege('authenticated','public.tenants','UPDATE') ||
       ' delete=' || has_table_privilege('authenticated','public.tenants','DELETE') ||
       ' select=' || has_table_privilege('authenticated','public.tenants','SELECT');

insert into m_res
select 'C3 السبع دوال الجديدة موجودة',
       (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
         where n.nspname = 'public'
           and p.proname in ('account_identity','platform_create_tenant','platform_update_tenant',
                             'check_signup_rate_limit','record_signup_attempt','signup_gate',
                             'purge_unconfirmed_signups')) = 7,
       'عدد=' || (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                   where n.nspname = 'public'
                     and p.proname in ('account_identity','platform_create_tenant','platform_update_tenant',
                                       'check_signup_rate_limit','record_signup_attempt','signup_gate',
                                       'purge_unconfirmed_signups'));

insert into m_res
select 'C4 جدول signup_attempts موجود وRLS شغال ومفيش سياسات ولا قراءة للمتصفح',
       (select relrowsecurity from pg_class where oid = 'public.signup_attempts'::regclass)
         and (select count(*) from pg_policies where schemaname = 'public' and tablename = 'signup_attempts') = 0
         and not has_table_privilege('authenticated','public.signup_attempts','SELECT'),
       'rls=' || (select relrowsecurity from pg_class where oid = 'public.signup_attempts'::regclass) ||
       ' · policies=' || (select count(*) from pg_policies where schemaname = 'public' and tablename = 'signup_attempts') ||
       ' · authenticated_select=' || has_table_privilege('authenticated','public.signup_attempts','SELECT');

-- ---------------------------------------------------------------------
-- The posting-key guard, in either model.
--
-- Before #139 the rule was the CHECK constraint posting_account_map_key_chk;
-- #139 drops it and replaces it with private.posting_key_account + the trigger
-- trg_posting_key_guard. A measurement that only looks for the constraint reads
-- "missing" on a database where the rule is in place and stronger, and a NULL
-- from a missing constraint used to fall through both counters. This answers the
-- question both ways, and it is a temp function so nothing is left behind.
create or replace function pg_temp.posting_guard_ok() returns boolean
language plpgsql as $guard$
declare
  v_old boolean;
  v_new boolean := false;
begin
  select coalesce(position('PURCHASE_DISCOUNT' in pg_get_constraintdef(c.oid)) > 0, false)
    into v_old
    from pg_constraint c
   where c.conrelid = 'public.posting_account_map'::regclass
     and c.conname = 'posting_account_map_key_chk';

  if to_regclass('private.posting_key_account') is not null then
    execute 'select exists (select 1 from private.posting_key_account where posting_key = ''PURCHASE_DISCOUNT'')'
      into v_new;
    v_new := coalesce(v_new, false)
      and exists (select 1 from pg_trigger
                   where tgrelid = 'public.posting_account_map'::regclass
                     and tgname = 'trg_posting_key_guard');
  end if;

  return coalesce(v_old, false) or coalesce(v_new, false);
end
$guard$;

insert into m_res
select 'C5 قيد مفاتيح الترحيل فيه PURCHASE_DISCOUNT (ملك حزمة المصالحة #92، مش من الحزمة دي)',
       pg_temp.posting_guard_ok(),
       'constraint=' || coalesce((select md5(pg_get_constraintdef(oid)) from pg_constraint
         where conname = 'posting_account_map_key_chk' and conrelid = 'public.posting_account_map'::regclass), '(dropped)')
       || ' · guard_trigger=' || (select count(*) from pg_trigger
         where tgrelid = 'public.posting_account_map'::regclass and tgname = 'trg_posting_key_guard');

insert into m_res
select 'C6 الدالة الصحية شايفة PURCHASE_DISCOUNT (نصها ملك #92)',
       position('PURCHASE_DISCOUNT' in pg_get_functiondef('public.posting_map_health(uuid)'::regprocedure)) > 0,
       'md5=' || md5(pg_get_functiondef('public.posting_map_health(uuid)'::regprocedure));

-- ---------------------------------------------------------------------
-- د) سلوك التسجيل: حساب بس، صفر شركات (فروق قبل/بعد)
-- ---------------------------------------------------------------------
do $signup$
declare
  v1 uuid := gen_random_uuid();
  v2 uuid := gen_random_uuid();
  p_before int; t_before int; m_before int; r_before int;
  p_after int; t_after int; m_after int; r_after int;
  v_name text;
begin
  select count(*) into p_before from public.profiles;
  select count(*) into t_before from public.tenants;
  select count(*) into m_before from public.user_tenants;
  select count(*) into r_before from public.user_roles;

  insert into auth.users (id, email, raw_user_meta_data)
  values (v1, 'fresh-one@example.test', '{"full_name":"Fresh One"}'::jsonb);
  insert into auth.users (id, email, raw_user_meta_data)
  values (v2, 'fresh-two@example.test', null);

  select count(*) into p_after from public.profiles;
  select count(*) into t_after from public.tenants;
  select count(*) into m_after from public.user_tenants;
  select count(*) into r_after from public.user_roles;
  select full_name into v_name from public.profiles where id = v2;

  insert into m_res values ('D1 التسجيل بيعمل بروفايل لكل حساب جديد', p_after - p_before = 2,
    'profiles delta=' || (p_after - p_before));
  insert into m_res values ('D2 التسجيل مابيعملش أي شركة', t_after - t_before = 0,
    'tenants delta=' || (t_after - t_before));
  insert into m_res values ('D3 التسجيل مابيعملش عضوية شركة', m_after - m_before = 0,
    'user_tenants delta=' || (m_after - m_before));
  insert into m_res values ('D4 التسجيل مابيسندش دور', r_after - r_before = 0,
    'user_roles delta=' || (r_after - r_before));
  insert into m_res values ('D5 الاسم بيرجع لبريد لو مفيش full_name', v_name = 'fresh-two',
    'full_name=' || coalesce(v_name,'(null)'));
end
$signup$;

-- ---------------------------------------------------------------------
-- هـ) account_identity — الخمس حالات
-- ---------------------------------------------------------------------
do $identity$
declare
  v_new uuid := gen_random_uuid();
  v_inv uuid := gen_random_uuid();
  v_mem uuid := gen_random_uuid();
  v_adm uuid := gen_random_uuid();
  v_sus uuid := gen_random_uuid();
  v_tid uuid;
  v_state text;
begin
  insert into auth.users (id, email, raw_user_meta_data) values
    (v_new, 'id-new@example.test', '{"full_name":"New"}'::jsonb),
    (v_inv, 'id-inv@example.test', '{"full_name":"Inv"}'::jsonb),
    (v_mem, 'id-mem@example.test', '{"full_name":"Mem"}'::jsonb),
    (v_adm, 'id-adm@example.test', '{"full_name":"Adm"}'::jsonb),
    (v_sus, 'id-sus@example.test', '{"full_name":"Sus"}'::jsonb);

  insert into public.tenants (name, slug) values ('Identity Co', 'identity-co') returning id into v_tid;

  insert into public.invites (tenant_id, email, role, token_hash, invited_by, expires_at)
  values (v_tid, 'id-inv@example.test', 'sales', md5('measure-invite'), v_mem, now() + interval '7 days');

  insert into public.user_tenants (user_id, tenant_id, role, is_default)
  values (v_mem, v_tid, 'member', true);

  insert into public.platform_admins (user_id, role, is_active) values (v_adm, 'super_admin', true);

  update public.profiles set is_active = false where id = v_sus;

  execute 'set local role authenticated';

  perform set_config('request.jwt.claim.sub', v_new::text, true);
  select state into v_state from public.account_identity();
  insert into m_res values ('E1 جديد', v_state = 'new', 'state=' || coalesce(v_state,'(null)'));

  perform set_config('request.jwt.claim.sub', v_inv::text, true);
  select state into v_state from public.account_identity();
  insert into m_res values ('E2 مدعو', v_state = 'invited', 'state=' || coalesce(v_state,'(null)'));

  perform set_config('request.jwt.claim.sub', v_mem::text, true);
  select state into v_state from public.account_identity();
  insert into m_res values ('E3 عضو في شركة', v_state = 'member', 'state=' || coalesce(v_state,'(null)'));

  perform set_config('request.jwt.claim.sub', v_adm::text, true);
  select state into v_state from public.account_identity();
  insert into m_res values ('E4 مالك منصة', v_state = 'platform_admin', 'state=' || coalesce(v_state,'(null)'));

  perform set_config('request.jwt.claim.sub', v_sus::text, true);
  select state into v_state from public.account_identity();
  insert into m_res values ('E5 موقوف', v_state = 'suspended', 'state=' || coalesce(v_state,'(null)'));

  perform set_config('request.jwt.claim.sub', '', true);
  select state into v_state from public.account_identity();
  insert into m_res values ('E6 زائر من غير توكن = جديد', v_state = 'new', 'state=' || coalesce(v_state,'(null)'));

  execute 'reset role';

  -- شركة موقوفة: العضو بيبان موقوف
  update public.tenants set is_active = false where id = v_tid;
  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', v_mem::text, true);
  select state into v_state from public.account_identity();
  insert into m_res values ('E7 شركة موقوفة = موقوف', v_state = 'suspended', 'state=' || coalesce(v_state,'(null)'));
  execute 'reset role';
  update public.tenants set is_active = true where id = v_tid;
end
$identity$;

-- ---------------------------------------------------------------------
-- و) الكتابة المباشرة على tenants من المتصفح — مرفوضة، والقراءة شغالة
-- ---------------------------------------------------------------------
do $write$
declare
  v_uid uuid := gen_random_uuid();
  v_ok boolean;
  v_detail text;
  v_sel int;
begin
  insert into auth.users (id, email, raw_user_meta_data) values (v_uid, 'w-mem@example.test', '{"full_name":"W"}'::jsonb);

  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', v_uid::text, true);

  v_ok := false; v_detail := 'نجح — مش المفروض';
  begin
    insert into public.tenants (name, slug) values ('Rogue Co', 'rogue-co');
  exception when insufficient_privilege then v_ok := true; v_detail := 'SQLSTATE ' || sqlstate;
  end;
  insert into m_res values ('F1 إدخال شركة من المتصفح مرفوض', v_ok, v_detail);

  v_ok := false; v_detail := 'نجح — مش المفروض';
  begin
    update public.tenants set subscription_tier = 'enterprise' where true;
  exception when insufficient_privilege then v_ok := true; v_detail := 'SQLSTATE ' || sqlstate;
  end;
  insert into m_res values ('F2 تعديل شركة من المتصفح مرفوض', v_ok, v_detail);

  v_ok := false; v_detail := 'نجح — مش المفروض';
  begin
    delete from public.tenants where true;
  exception when insufficient_privilege then v_ok := true; v_detail := 'SQLSTATE ' || sqlstate;
  end;
  insert into m_res values ('F3 حذف شركة من المتصفح مرفوض', v_ok, v_detail);

  begin
    select count(*) into v_sel from public.tenants;
    insert into m_res values ('F4 القراءة من المتصفح مسموحة', true, 'صفوف مقروءة=' || v_sel);
  exception when others then
    insert into m_res values ('F4 القراءة من المتصفح مسموحة', false, sqlstate || ' ' || sqlerrm);
  end;

  execute 'reset role';
end
$write$;

-- ---------------------------------------------------------------------
-- ز) مسار الإنشاء والتعديل المحمي: دور المنصة بس
-- ---------------------------------------------------------------------
do $platform$
declare
  v_adm uuid := gen_random_uuid();
  v_plain uuid := gen_random_uuid();
  v_tid uuid;
  v_ok boolean;
  v_detail text;
  v_roles int;
  v_periods int;
  v_tier text;
begin
  insert into auth.users (id, email, raw_user_meta_data) values
    (v_adm, 'adm2@example.test', '{"full_name":"Adm2"}'::jsonb),
    (v_plain, 'plain@example.test', '{"full_name":"Plain"}'::jsonb);
  insert into public.platform_admins (user_id, role, is_active) values (v_adm, 'super_admin', true);

  execute 'set local role authenticated';

  perform set_config('request.jwt.claim.sub', v_plain::text, true);
  v_ok := false; v_detail := 'نجح — مش المفروض';
  begin
    perform public.platform_create_tenant('Rogue Co', 'rogue-co-2');
  exception when insufficient_privilege then v_ok := true; v_detail := 'SQLSTATE ' || sqlstate;
  end;
  insert into m_res values ('G1 مستخدم عادي مايقدرش ينشئ شركة', v_ok, v_detail);

  perform set_config('request.jwt.claim.sub', v_adm::text, true);
  v_ok := false; v_detail := null;
  begin
    v_tid := public.platform_create_tenant('Platform Co', 'platform-co');
    v_ok := v_tid is not null;
    v_detail := 'tenant=' || coalesce(v_tid::text, '(null)');
  exception when others then
    v_detail := sqlstate || ' ' || sqlerrm;
  end;
  insert into m_res values ('G2 مالك المنصة ينشئ شركة من المسار المحمي', v_ok, coalesce(v_detail, ''));

  execute 'reset role';

  if v_tid is not null then
    select count(*) into v_roles from public.custom_roles where tenant_id = v_tid and is_system;
    select count(*) into v_periods from public.fiscal_periods where tenant_id = v_tid;
    insert into m_res values ('G3 الشركة الجديدة بتتزرع أدوارها وفتراتها',
      v_roles > 0 and v_periods > 0, 'custom_roles=' || v_roles || ' · fiscal_periods=' || v_periods);

    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub', v_adm::text, true);
    v_ok := false; v_detail := null;
    begin
      perform public.platform_update_tenant(v_tid, p_tier => 'pro');
    exception when others then
      v_detail := sqlstate || ' ' || sqlerrm;
    end;
    execute 'reset role';
    select subscription_tier into v_tier from public.tenants where id = v_tid;
    v_ok := (v_detail is null) and v_tier = 'pro';
    v_detail := coalesce(v_detail, 'tier=' || coalesce(v_tier, '(null)'));
    insert into m_res values ('G4 تعديل الباقة من المسار المحمي', v_ok, v_detail);
  end if;
end
$platform$;

-- مدير الشركة بيعدّل بيانات شركته، وغير المدير ممنوع
do $owntenant$
declare
  v_admin uuid := gen_random_uuid();
  v_plain uuid := gen_random_uuid();
  v_tid uuid;
  v_name text;
  v_ok boolean;
  v_detail text;
begin
  insert into auth.users (id, email, raw_user_meta_data) values
    (v_admin, 'own-admin@example.test', '{"full_name":"Own Admin"}'::jsonb),
    (v_plain, 'own-plain@example.test', '{"full_name":"Own Plain"}'::jsonb);

  insert into public.tenants (name, slug) values ('Own Co', 'own-co') returning id into v_tid;
  insert into public.user_tenants (user_id, tenant_id, role, is_default) values
    (v_admin, v_tid, 'admin', true),
    (v_plain, v_tid, 'member', true);
  insert into public.user_roles (user_id, role, tenant_id) values (v_admin, 'admin', v_tid);

  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', v_admin::text, true);
  begin
    perform public.update_own_tenant(p_name => 'Own Co Renamed', p_slug => 'own-co');
    v_detail := null;
  exception when others then
    v_detail := sqlstate || ' ' || sqlerrm;
  end;
  execute 'reset role';

  select name into v_name from public.tenants where id = v_tid;
  insert into m_res values ('J3 مدير الشركة بيعدّل اسم شركته من المسار المحمي',
    v_detail is null and v_name = 'Own Co Renamed', 'name=' || coalesce(v_name,'(null)') ||
    coalesce(' · ' || v_detail, ''));

  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', v_plain::text, true);
  v_ok := false; v_detail := 'نجح — مش المفروض';
  begin
    perform public.update_own_tenant(p_name => 'Hacked');
  exception when insufficient_privilege then v_ok := true; v_detail := 'SQLSTATE ' || sqlstate;
  end;
  execute 'reset role';
  insert into m_res values ('J4 عضو عادي مايعدّلش بيانات الشركة', v_ok, v_detail);

  -- والباقة مااتغيرتش من المسار ده أصلًا (مفيش بارامتر ليها)
  insert into m_res values ('J5 الباقة مااتلمستش من مسار مدير الشركة',
    (select subscription_tier from public.tenants where id = v_tid) = 'free',
    'tier=' || (select subscription_tier from public.tenants where id = v_tid));
end
$owntenant$;

-- ---------------------------------------------------------------------
-- ح) حدود محاولات التسجيل — لكل بريد ولكل IP
-- ---------------------------------------------------------------------
do $limits$
declare
  v jsonb;
  v_allowed_1_3 boolean := true;
  v_blocked_4 boolean;
  v_reason text;
  v_other_email_allowed boolean;
  v_ip_blocked boolean;
  i int;
begin
  for i in 1..3 loop
    v := public.signup_gate('limit-same@example.test', '198.51.100.7'::inet);
    v_allowed_1_3 := v_allowed_1_3 and (v ->> 'allowed')::boolean;
  end loop;
  v := public.signup_gate('limit-same@example.test', '198.51.100.7'::inet);
  v_blocked_4 := not (v ->> 'allowed')::boolean;
  v_reason := v ->> 'reason';

  insert into m_res values ('H1 بريد: أول ٣ محاولات مسموحة', v_allowed_1_3, 'allowed=true ×3');
  insert into m_res values ('H2 بريد: الرابعة في الساعة مرفوضة', v_blocked_4, 'reason=' || coalesce(v_reason,'(null)'));

  v := public.signup_gate('limit-other@example.test', '198.51.100.7'::inet);
  v_other_email_allowed := (v ->> 'allowed')::boolean;
  insert into m_res values ('H3 بريد تاني من نفس الـIP لسه مسموح', v_other_email_allowed,
    'reason=' || coalesce(v ->> 'reason','(null)'));

  for i in 1..12 loop
    v := public.signup_gate('ip-flood-' || i || '@example.test', '198.51.100.9'::inet);
  end loop;
  v_ip_blocked := not (v ->> 'allowed')::boolean;
  insert into m_res values ('H4 IP: بعد ١٠ محاولات في الساعة بيتقفل', v_ip_blocked,
    'reason=' || coalesce(v ->> 'reason','(null)') || ' · ip_1h=' || coalesce(v ->> 'ip_1h','?'));

  insert into m_res values ('H5 المحاولات بتتسجل في signup_attempts',
    (select count(*) from public.signup_attempts where lower(email) = 'limit-same@example.test') = 4,
    'rows=' || (select count(*) from public.signup_attempts where lower(email) = 'limit-same@example.test'));

  v := public.signup_gate('brand-new@example.test', '203.0.113.44'::inet);
  insert into m_res values ('H6 بريد جديد مسموح', (v ->> 'allowed')::boolean,
    'reason=' || coalesce(v ->> 'reason','(null)'));
end
$limits$;

-- المتصفح: نفس البوابة من غير ما العميل يبعت IP — البوابة بتقراه من الهيدر
do $publicgate$
declare
  v jsonb;
  v_ip inet;
  i int;
begin
  perform set_config('request.headers', '{"x-forwarded-for":"198.51.100.55"}', true);
  execute 'set local role anon';

  v := public.signup_gate_public('anon-gate@example.test');
  insert into m_res values ('H7 بوابة التسجيل شغالة من غير تسجيل دخول',
    (v ->> 'allowed')::boolean, 'reason=' || coalesce(v ->> 'reason','(null)'));

  for i in 1..10 loop
    v := public.signup_gate_public('anon-flood-' || i || '@example.test');
  end loop;
  execute 'reset role';

  select ip into v_ip from public.signup_attempts where email = 'anon-gate@example.test' limit 1;
  insert into m_res values ('H8 الـIP بيتقرا من هيدر البوابة', v_ip = '198.51.100.55'::inet,
    'ip=' || coalesce(v_ip::text, '(null)'));
  insert into m_res values ('H9 نفس الـIP بيتقفل بعد ١٠ محاولات',
    not (v ->> 'allowed')::boolean, 'reason=' || coalesce(v ->> 'reason','(null)') ||
    ' · ip_1h=' || coalesce(v ->> 'ip_1h','?'));
end
$publicgate$;

-- ---------------------------------------------------------------------
-- ط) تنظيف الحسابات غير المؤكدة
-- ---------------------------------------------------------------------
do $purge$
declare
  v_old uuid := gen_random_uuid();
  v_recent uuid := gen_random_uuid();
  v_confirmed uuid := gen_random_uuid();
  r record;
  v_dry bigint;
  v_del bigint;
  v_left int;
begin
  insert into auth.users (id, email, created_at, email_confirmed_at) values
    (v_old, 'stale@example.test', now() - interval '30 days', null),
    (v_recent, 'recent@example.test', now() - interval '1 day', null),
    (v_confirmed, 'confirmed@example.test', now() - interval '30 days', now() - interval '29 days');

  select * into r from public.purge_unconfirmed_signups(7, true, 500);
  v_dry := r.candidates;

  select * into r from public.purge_unconfirmed_signups(7, false, 500);
  v_del := r.deleted;

  select count(*) into v_left from auth.users where id in (v_old, v_recent, v_confirmed);

  insert into m_res values ('I1 التجربة الجافة بتشوف واحد بس', v_dry = 1, 'candidates=' || v_dry);
  insert into m_res values ('I2 التنفيذ بيحذف واحد بس', v_del = 1, 'deleted=' || v_del);
  insert into m_res values ('I3 المؤكد والحديث فضلوا', v_left = 2, 'remaining=' || v_left);
  insert into m_res values ('I4 بروفايل المحذوف اتشال معاه',
    not exists (select 1 from public.profiles where id = v_old),
    'profiles_of_deleted=' || (select count(*) from public.profiles where id = v_old));
end
$purge$;

-- ---------------------------------------------------------------------
-- ي) التحكم الإيجابي: المسار العادي (شركة + عضوية) لسه شغال زي ما هو
-- ---------------------------------------------------------------------
do $normal$
declare
  v_uid uuid := gen_random_uuid();
  v_tid uuid;
  v_roles int;
  v_periods int;
  v_state text;
  v_rows int;
  v_ok boolean;
  v_detail text;
begin
  insert into auth.users (id, email, raw_user_meta_data)
  values (v_uid, 'normal-flow@example.test', '{"full_name":"Normal Flow"}'::jsonb);

  insert into public.tenants (name, slug) values ('Normal Co', 'normal-co') returning id into v_tid;
  insert into public.user_tenants (user_id, tenant_id, role, is_default)
  values (v_uid, v_tid, 'owner', true);

  select count(*) into v_roles from public.custom_roles where tenant_id = v_tid and is_system;
  select count(*) into v_periods from public.fiscal_periods where tenant_id = v_tid;
  insert into m_res values ('J1 الشركة العادية بتتزرع أدوارها وفتراتها',
    v_roles > 0 and v_periods > 0, 'custom_roles=' || v_roles || ' · fiscal_periods=' || v_periods);

  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', v_uid::text, true);
  select state into v_state from public.account_identity();
  select count(*) into v_rows from public.tenants;
  v_ok := false; v_detail := 'نجح — مش المفروض';
  begin
    update public.tenants set subscription_tier = 'enterprise' where id = v_tid;
  exception when insufficient_privilege then v_ok := true; v_detail := 'SQLSTATE ' || sqlstate;
  end;
  execute 'reset role';

  insert into m_res values ('J2 العضو بيقرأ شركته بس مايعدلهاش',
    v_state = 'member' and v_rows = 1 and v_ok,
    'state=' || coalesce(v_state,'(null)') || ' · صفوف مقروءة=' || v_rows || ' · تعديل: ' || v_detail);
end
$normal$;

-- ---------------------------------------------------------------------
-- ي٢) التحكم الإيجابي على محرّك التجهيز: الحالة السليمة لازم تنجح
--     (ده اللي موافقة المرحلة ٢ هتنادي عليه) — من مسار الخادم، لأن المتصفح
--     مقفول بالقصد بعد 20270102213000، وقياس الإغلاق نفسه في
--     measure_phase1a_client_provisioning.sql
-- ---------------------------------------------------------------------
do $prov$
declare
  v_uid uuid := gen_random_uuid();
  v_json jsonb;
  v_tid uuid;
  v_accounts int;
  v_periods int;
  v_keys int;
  v_members int;
  v_state text;
  v_err text;
  v_missing_codes text;
  v_extra_codes text;
begin
  insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
  values (v_uid, 'provision-me@example.test', now(), '{"full_name":"Provision Me"}'::jsonb);

  -- التجهيز نفسه بقى مسار الخادم بعد 20270102213000: المتصفح ممنوع بالقصد،
  -- والقياس بتاع ده في measure_phase1a_client_provisioning.sql (قسم ج).
  -- هنا النداء محتاج شركة موجودة عشان N2–N4 تقيس محرّك التجهيز نفسه، فبينده
  -- private.provision_tenant_core مباشرة بصلاحية المالك (نفس اللي بيشغّل الميجريشنز)،
  -- بنفس الـclaim بتاع المستخدم زي الأول.
  perform set_config('request.jwt.claim.sub', v_uid::text, true);
  begin
    v_json := private.provision_tenant_core(v_uid, 'شركة القياس', 'مالك القياس', null, 14);
    v_tid := (v_json ->> 'tenant_id')::uuid;
  exception when others then
    v_err := sqlstate || ' ' || sqlerrm;
  end;

  insert into m_res values ('N1 التجهيز الكامل لمستخدم جديد شغال من مسار الخادم',
    v_err is null and v_tid is not null, coalesce(v_err, 'tenant=' || coalesce(v_tid::text,'(null)')));

  -- حالة المالك بتتقاس كالمستخدم نفسه (نفس اللي كان بيحصل قبل الإغلاق).
  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', v_uid::text, true);
  select state into v_state from public.account_identity();
  execute 'reset role';

  if v_tid is not null then
    select count(*) into v_accounts from public.chart_of_accounts where tenant_id = v_tid;
    select count(*) into v_periods from public.fiscal_periods where tenant_id = v_tid;
    select count(*) into v_keys from public.posting_account_map where tenant_id = v_tid;
    select count(*) into v_members from public.user_tenants where user_id = v_uid and tenant_id = v_tid;

    -- N2 بالاسم مش بالعدد: العدد لوحده بيعدّي حتى لو الأعضاء نفسهم غلط.
    -- القائمة متجمّعة من مصادرها في المستودع، مش من مخرَج قياس:
    --   ٢٧ كود من 20261230021000_h01a_provisioning_foundation.sql سطور ٦٩٤–٧٢٠
    --   + 1.1.6 · 2.1.5 · 4.2.2 من نفس الملف سطور ٧٤٣–٧٤٦
    --   + 4110 من private.seed_posting_accounts (20270101211500 سطر ٦٢)
    --   + 4120 «مرتجع مبيعات» من الحارس الجديد (20270102150000، posting_accounts_chart)
    -- الكودان 1.1.4 و4120 مسموحين مع بعض ومش مطلوبين مع بعض: الشجرة قبل الحارس
    -- الجديد كان فيها 1.1.4 (حساب مخزون تاني) ومفيش 4120؛ وبعده فيها 4120 ومفيش
    -- 1.1.4. القياس بيمشي على الاتنين، وبيسمّي اللي موجود بدل ما يخفيه ورا عدد.
    select string_agg(c, ' ' order by c) into v_missing_codes
      from unnest(array['1000','1100','1110','1120','1130','1140','1150',
                        '2000','2100','2110','2120','2130','3000','3100','3200',
                        '4000','4100','4200','4900','5000','5100','5200','5300',
                        '5400','5500','5600','5900',
                        '1.1.6','2.1.5','4.2.2','4110']) c
     where not exists (select 1 from public.chart_of_accounts a
                        where a.tenant_id = v_tid and a.code = c);
    select string_agg(a.code, ' ' order by a.code) into v_extra_codes
      from public.chart_of_accounts a
     where a.tenant_id = v_tid
       and a.code <> all (array['1000','1100','1110','1120','1130','1140','1150',
                               '2000','2100','2110','2120','2130','3000','3100','3200',
                               '4000','4100','4200','4900','5000','5100','5200','5300',
                               '5400','5500','5600','5900',
                               '1.1.4','4120','1.1.6','2.1.5','4.2.2','4110']);
    insert into m_res values ('N2 دليل الحسابات بالأسماء — الأساسي كامل، ومفيش كود غريب',
      v_missing_codes is null and v_extra_codes is null,
      'n=' || v_accounts || ' · ناقص: ' || coalesce(v_missing_codes,'(مفيش)') ||
      ' · زايد: ' || coalesce(v_extra_codes,'(مفيش)'));
    insert into m_res values ('N3 الخريطة الكاملة ١٥ مفتاح والفترات اتزرعت', v_periods > 0 and v_keys = 15,
      'fiscal_periods=' || v_periods || ' · posting_account_map=' || v_keys);
    insert into m_res values ('N4 المالك بقى عضو وحالته member', v_members = 1 and v_state = 'member',
      'user_tenants=' || v_members || ' · state=' || coalesce(v_state,'(null)'));
  end if;
end
$prov$;

-- ---------------------------------------------------------------------
-- ن) جرد مفاتيح الترحيل: الشركة المتجهزة ناقصة كام مفتاح، وإيه اللي بيحصل
--    لما نحاول نرحّل مستند محتاج مفتاح مش موجود.
-- ---------------------------------------------------------------------
do $mapinv$
declare
  v_uid uuid := gen_random_uuid();
  v_tid uuid;
  v_missing int;
  v_keys text;
  v_err text;
  v_acct uuid;
  v_cust uuid;
  v_prod uuid;
  v_inv uuid;
  v_journal uuid;
  v_before int;
  v_after int;
begin
  insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
  values (v_uid, 'map-inventory@example.test', now(), '{"full_name":"Map Inventory"}'::jsonb);

  -- تجهيز بيانات للقياس (شركة نجرد عليها خريطة الترحيل)، مش قياس التجهيز
  -- الذاتي: ده بيتقاس في measure_phase1a_client_provisioning.sql. فبينده مسار
  -- الخادم مباشرة، بنفس الـclaim بتاع المستخدم.
  perform set_config('request.jwt.claim.sub', v_uid::text, true);
  begin
    v_tid := ((private.provision_tenant_core(v_uid, 'شركة الجرد', 'مالك الجرد', null, 14)) ->> 'tenant_id')::uuid;
  exception when others then
    v_tid := null;
    insert into m_res values ('P1 تجهيز شركة للجرد', false, sqlstate || ' ' || sqlerrm);
  end;

  if v_tid is not null then
    select count(*), string_agg(posting_key, ', ' order by posting_key)
      into v_missing, v_keys
      from public.posting_map_health(v_tid) where problem = 'MISSING_KEY';

    insert into m_res values ('P1 شركة متجهزة وفيها ١٥ مفتاح',
      (select count(*) from public.posting_account_map where tenant_id = v_tid) = 15,
      'mapped=' || (select count(*) from public.posting_account_map where tenant_id = v_tid));
    insert into m_res values ('P2 posting_map_health خضرا — صفر مشاكل',
      v_missing = 0 and (select count(*) from public.posting_map_health(v_tid)) = 0,
      'missing=' || v_missing || ' · كل الصفوف=' || (select count(*) from public.posting_map_health(v_tid)));
    insert into m_res values ('P2b مفيش حساب مكرر غير المسموح',
      not exists (select 1 from public.posting_map_health(v_tid) where problem = 'DUPLICATE_ACCOUNT'),
      'duplicates=0');
    -- تحكم: 4100 مسموح لـREVENUE+SALES_RETURNS بس. لو SALES_DISCOUNT نزل عليه كمان،
    -- المجموعة بقت تلاتة — مش ⊆ المجموعة المسموحة — فالحارس لازم يمسكها.
    update public.posting_account_map
       set account_id = (select id from public.chart_of_accounts where tenant_id = v_tid and code = '4100')
     where tenant_id = v_tid and posting_key = 'SALES_DISCOUNT';
    insert into m_res values ('P2d لو SALES_DISCOUNT نزل 4100 الحارس المكرر بيمسكه',
      exists (select 1 from public.posting_map_health(v_tid) where problem = 'DUPLICATE_ACCOUNT'),
      'duplicate_rows=' || (select count(*) from public.posting_map_health(v_tid) where problem = 'DUPLICATE_ACCOUNT'));

    update public.posting_account_map
       set account_id = (select id from public.chart_of_accounts where tenant_id = v_tid and code = '4110')
     where tenant_id = v_tid and posting_key = 'SALES_DISCOUNT';
    insert into m_res values ('P2e ورجّعناه 4110 والحارس ساكت',
      not exists (select 1 from public.posting_map_health(v_tid) where problem = 'DUPLICATE_ACCOUNT'),
      'duplicate_rows=' || (select count(*) from public.posting_map_health(v_tid) where problem = 'DUPLICATE_ACCOUNT'));

    insert into m_res values ('P2c الحسابات الأربعة اللي seed_posting_accounts بتضمنهم موجودة بالاسم',
      (select count(*) from public.chart_of_accounts where tenant_id = v_tid
        and code in ('1.1.6','2.1.5','4.2.2','4110')) = 4,
      'accounts=' || (select count(*) from public.chart_of_accounts where tenant_id = v_tid));

    -- ١) نداء مباشر لمرجع الحساب: AR بقى موصول بـ1130
    v_err := null;
    begin
      v_acct := public.resolve_posting_account(v_tid, 'AR');
    exception when others then
      v_err := sqlstate || ' ' || sqlerrm;
    end;
    insert into m_res values ('P3 resolve_posting_account(AR) بيرجع 1130',
      v_err is null and (select code from public.chart_of_accounts where id = v_acct) = '1130',
      coalesce(v_err, 'code=' || coalesce((select code from public.chart_of_accounts where id = v_acct), '(null)')));

    -- ٢) محاولة ترحيل مستند حقيقي: فاتورة بيع
    --    (نسبة الضريبة بتتحدد الأول — الحارس بيرفض أي ضريبة على شركة بلا نسبة)
    insert into public.company_settings (tenant_id, company_name, tax_rate)
    values (v_tid, 'شركة الجرد', 14) on conflict (tenant_id) do update set tax_rate = 14;

    insert into public.customers (tenant_id, name) values (v_tid, 'عميل الجرد') returning id into v_cust;
    insert into public.products (tenant_id, name) values (v_tid, 'منتج الجرد') returning id into v_prod;
    insert into public.invoices (tenant_id, invoice_number, customer_id, created_by, status, approval_status, total_amount, subtotal, tax_amount)
    values (v_tid, 'INV-MAP-1', v_cust, v_uid, 'draft', 'pending', 100, 100, 0) returning id into v_inv;
    insert into public.invoice_items (tenant_id, invoice_id, product_id, quantity, unit_price, total_price)
    values (v_tid, v_inv, v_prod, 1, 100, 100);

    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub', v_uid::text, true);
    v_err := null;
    begin
      v_journal := public.approve_invoice_posted(v_inv);
    exception when others then
      v_err := sqlstate || ' ' || sqlerrm;
    end;
    execute 'reset role';

    insert into m_res values ('P4 فاتورة بيع بترحّل فعلًا',
      v_err is null and v_journal is not null,
      coalesce(v_err, 'journal=' || coalesce(v_journal::text, '(null)')));
    if v_journal is not null then
      insert into m_res values ('P4b القيد اتكتب بسطور متوازنة',
        (select count(*) from public.journals j where j.id = v_journal) = 1
          and (select count(*) from public.journal_entries je where je.journal_id = v_journal) >= 2
          and (select coalesce(sum(je.debit_amount),0) = coalesce(sum(je.credit_amount),0)
                 from public.journal_entries je where je.journal_id = v_journal)
          and (select coalesce(sum(je.debit_amount),0)
                 from public.journal_entries je where je.journal_id = v_journal)
              = (select j.total_debit from public.journals j where j.id = v_journal),
        'lines=' || (select count(*) from public.journal_entries je where je.journal_id = v_journal) ||
        ' · total=' || coalesce((select j.total_debit::text from public.journals j where j.id = v_journal), '(null)'));
    end if;

    -- ٣) المسار التاني: زر «إعداد حسابات الترحيل» في شاشة سجل الترحيل
    select count(*) into v_before from public.posting_account_map where tenant_id = v_tid;
    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub', v_uid::text, true);
    v_err := null;
    begin
      perform public.ensure_logistics_posting_accounts();
    exception when others then
      v_err := sqlstate || ' ' || sqlerrm;
    end;
    execute 'reset role';
    select count(*) into v_after from public.posting_account_map where tenant_id = v_tid;

    insert into m_res values ('P5 زر الإعداد اليدوي بقى مايضيفش حاجة — الخريطة كاملة',
      v_after = v_before and v_after = 15,
      'mapped ' || v_before || ' → ' || v_after || coalesce(' · ' || v_err, ''));
    insert into m_res values ('P6 مفيش مفتاح ناقص بعد التجهيز',
      (select count(*) from public.posting_map_health(v_tid) where problem = 'MISSING_KEY') = 0,
      'missing=' || (select count(*) from public.posting_map_health(v_tid) where problem = 'MISSING_KEY'));
  end if;
end
$mapinv$;

-- بعد الإصلاح: لو المفتاح ضاع، الدالة الصحية بتبلّغ عنه
do $healthfix$
declare
  v_tid uuid;
  v_n int;
begin
  select tenant_id into v_tid from public.posting_account_map
   where posting_key = 'PURCHASE_DISCOUNT' limit 1;

  if v_tid is null then
    insert into m_res values ('Q1 الدالة الصحية بتبلّغ عن PURCHASE_DISCOUNT لو ضاع', false, 'مفيش شركة متجهزة');
    return;
  end if;

  delete from public.posting_account_map where tenant_id = v_tid and posting_key = 'PURCHASE_DISCOUNT';

  select count(*) into v_n from public.posting_map_health(v_tid)
   where problem = 'MISSING_KEY' and posting_key = 'PURCHASE_DISCOUNT';
  insert into m_res values ('Q1 الدالة الصحية بتبلّغ عن PURCHASE_DISCOUNT لو ضاع', v_n = 1, 'rows=' || v_n);

  select count(*) into v_n from public.posting_map_health(v_tid) where problem = 'MISSING_KEY';
  insert into m_res values ('Q2 المتوقع بقى ١٥ مفتاح', v_n = 1, 'MISSING_KEY=' || v_n || ' (المفتاح اللي شلناه)');
end
$healthfix$;

-- ---------------------------------------------------------------------
-- ر) نسبة الضريبة: عمود بلا افتراضي، حفظ مرفوض بضريبة بلا نسبة، وترحيل مرفوض
-- ---------------------------------------------------------------------
do $taxrate$
declare
  v_uid uuid := gen_random_uuid();
  v_tid uuid;
  v_cust uuid;
  v_inv uuid;
  v_rate numeric;
  v_ok boolean;
  v_err text;
  v_tax numeric;
begin
  insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
  values (v_uid, 'tax-rate@example.test', now(), '{"full_name":"Tax Rate"}'::jsonb);

  -- تجهيز بيانات للقياس (شركة نحسب عليها الضريبة)، مش قياس التجهيز الذاتي.
  perform set_config('request.jwt.claim.sub', v_uid::text, true);
  v_tid := ((private.provision_tenant_core(v_uid, 'شركة الضريبة', 'مالك الضريبة', null, 14)) ->> 'tenant_id')::uuid;

  select tax_rate into v_rate from public.company_settings where tenant_id = v_tid;
  insert into m_res values ('R1 الشركة الجديدة بلا نسبة ضريبة (مفيش افتراضي)',
    v_rate is null and public.company_tax_rate(v_tid) is null,
    'tax_rate=' || coalesce(v_rate::text, '(null)'));

  insert into public.customers (tenant_id, name) values (v_tid, 'عميل الضريبة') returning id into v_cust;

  -- حفظ فاتورة بضريبة والنسبة مش محددة = مرفوض
  v_ok := false; v_err := null;
  begin
    insert into public.invoices (tenant_id, invoice_number, customer_id, status, approval_status, subtotal, tax_amount, total_amount)
    values (v_tid, 'INV-TAX-1', v_cust, 'draft', 'pending', 100, 14, 114);
  exception when insufficient_privilege then v_ok := true; v_err := sqlstate || ' ' || sqlerrm;
  end;
  insert into m_res values ('R2 فاتورة بضريبة ونسبة غير محددة = مرفوضة',
    v_ok and v_err like '%TAX_RATE_UNDEFINED%', coalesce(v_err, 'اتحفظت — مش المفروض'));

  -- حفظ بدون ضريبة = مسموح
  v_ok := false; v_err := null;
  begin
    insert into public.invoices (tenant_id, invoice_number, customer_id, status, approval_status, subtotal, tax_amount, total_amount)
    values (v_tid, 'INV-TAX-0', v_cust, 'draft', 'pending', 100, 0, 100) returning id into v_inv;
    v_ok := true;
  exception when others then v_err := sqlstate || ' ' || sqlerrm;
  end;
  insert into m_res values ('R3 فاتورة بدون ضريبة = مسموحة', v_ok, coalesce(v_err, 'invoice=' || coalesce(v_inv::text,'(null)')));

  -- ترحيل سطر ضريبة والنسبة مش محددة = مرفوض
  v_ok := false; v_err := null;
  begin
    insert into public.journals (tenant_id, journal_number, journal_date, description, is_posted, fiscal_period_id)
    select v_tid, 'J-TAX-1', current_date, 'اختبار حارس الضريبة', false, fp.id
      from public.fiscal_periods fp
     where fp.tenant_id = v_tid and current_date between fp.start_date and fp.end_date
     limit 1
    returning id into v_inv;

    insert into public.journal_entries (journal_id, account_id, debit_amount, credit_amount, tenant_id)
    values (v_inv, (select id from public.chart_of_accounts where tenant_id = v_tid and code = '2120'), 0, 14, v_tid);
  exception when insufficient_privilege then v_ok := true; v_err := sqlstate || ' ' || sqlerrm;
  end;
  insert into m_res values ('R4 ترحيل سطر ضريبة بلا نسبة = مرفوض',
    v_ok and v_err like '%TAX_RATE_UNDEFINED%', coalesce(v_err, 'اترحّل — مش المفروض'));

  -- بعد تحديد النسبة: الحفظ بضريبة مسموح
  update public.company_settings set tax_rate = 14 where tenant_id = v_tid;
  v_ok := false; v_err := null;
  begin
    insert into public.invoices (tenant_id, invoice_number, customer_id, status, approval_status, subtotal, tax_amount, total_amount)
    values (v_tid, 'INV-TAX-2', v_cust, 'draft', 'pending', 100, 14, 114) returning id into v_inv;
    v_ok := true;
  exception when others then v_err := sqlstate || ' ' || sqlerrm;
  end;
  insert into m_res values ('R5 بعد تحديد النسبة: فاتورة بضريبة مسموحة', v_ok, coalesce(v_err, 'ok'));

  -- تحكم موجب: تعديل عمود مش ضريبي على فاتورة قديمة مايفعّلش الحارس
  update public.company_settings set tax_rate = null where tenant_id = v_tid;
  v_ok := false; v_err := null;
  begin
    update public.invoices set notes = 'تعديل مش ضريبي' where id = v_inv;
    v_ok := true;
  exception when others then v_err := sqlstate || ' ' || sqlerrm;
  end;
  insert into m_res values ('R6 تعديل غير ضريبي على فاتورة قديمة مايتوقفش', v_ok, coalesce(v_err, 'ok'));

  update public.company_settings set tax_rate = 14 where tenant_id = v_tid;
end
$taxrate$;

-- ---------------------------------------------------------------------
-- ز٢) سنة التسجيل: مسار إنشاء الشركة يفتح السنة الحالية كمان
-- ---------------------------------------------------------------------
do $fiscalyear$
declare
  v_tid uuid;
  v_cur int := extract(year from (now() at time zone 'Africa/Cairo'))::int;
  v_years int[];
  v_n int;
begin
  insert into public.tenants (name, slug) values ('Fiscal Co', 'fiscal-co') returning id into v_tid;

  select array_agg(distinct extract(year from start_date)::int order by extract(year from start_date)::int)
    into v_years
    from public.fiscal_periods where tenant_id = v_tid;

  insert into m_res values ('S1 شركة جديدة بتفتح سنة التسجيل مع التريجر',
    v_cur = any (v_years), 'السنة=' || v_cur || ' · الفترات=' || coalesce(v_years::text, '(null)'));

  insert into m_res values ('S2 و٢٠٢٧ و٢٠٢٨ لسه بيتفتحوا',
    2027 = any (v_years) and 2028 = any (v_years), 'الفترات=' || coalesce(v_years::text,'(null)'));

  -- تحكم موجب: إعادة التشغيل مايفتحش فترات مكررة
  v_n := private.ensure_fiscal_periods(v_tid, gen_random_uuid());
  insert into m_res values ('S3 إعادة الفحص مابتفتحش فترات مكررة', v_n = 0, 'created=' || v_n);
end
$fiscalyear$;

-- تنظيف المفتاح الموسّع قبل اختبار التراجع (في قاعدة حقيقية التراجع بيرفض
-- بدل ما يمسح بيانات — وده اللي بنقيسه في K5)
-- ملاحظة: تراجع 059000 مش بيتشغل هنا بقصد. هو بيضيّق القيد لـ14 لما مفيش صفوف
-- PURCHASE_DISCOUNT، والقياس ده بيقيس الخمس ملفات 100000–100500 وتراجعها (100300 اتشال:
-- التجهيز الكامل ملك 20270102090000).
delete from public.posting_account_map where posting_key = 'PURCHASE_DISCOUNT';

-- ---------------------------------------------------------------------
-- ك) التراجع: طبّق، تراجع، أعد التطبيق
-- ---------------------------------------------------------------------
\ir ../rollbacks/20270102203000_fiscal_period_registration_year.rollback.sql
update public.company_settings set tax_rate = null where tax_rate is not null;
\ir ../rollbacks/20270102193000_company_tax_rate.rollback.sql
\ir ../rollbacks/20270102183000_provisioning_tenant_context.rollback.sql
\ir ../rollbacks/20270102173000_phase1_signup_lockdown.rollback.sql

insert into m_res
select 'K1 بعد التراجع: handle_new_user رجعت لنص المنشورة',
       md5(pg_get_functiondef('public.handle_new_user()'::regprocedure)) = '672dc9c51f15e54770de0a4b42e91b7e',
       'md5=' || md5(pg_get_functiondef('public.handle_new_user()'::regprocedure));

insert into m_res
select 'K2 بعد التراجع: الكتابة المباشرة على tenants رجعت',
       has_table_privilege('authenticated','public.tenants','INSERT')
         and has_table_privilege('authenticated','public.tenants','UPDATE')
         and has_table_privilege('authenticated','public.tenants','DELETE'),
       'insert=' || has_table_privilege('authenticated','public.tenants','INSERT') ||
       ' update=' || has_table_privilege('authenticated','public.tenants','UPDATE');

insert into m_res
select 'K3 بعد التراجع: كائنات الحزمة اتشالت',
       to_regprocedure('public.account_identity()') is null
         and to_regprocedure('public.platform_create_tenant(text,text,text,text)') is null
         and to_regprocedure('public.signup_gate(text,inet)') is null
         and to_regprocedure('public.purge_unconfirmed_signups(integer,boolean,integer)') is null
         and to_regclass('public.signup_attempts') is null,
       'account_identity=' || coalesce(to_regprocedure('public.account_identity()')::text,'(null)') ||
       ' · signup_attempts=' || coalesce(to_regclass('public.signup_attempts')::text,'(null)');

insert into m_res
select 'K4 بعد التراجع: set_tenant_id_default رجعت لنص المنشورة',
       md5(pg_get_functiondef('public.set_tenant_id_default()'::regprocedure)) = 'b4e6e3919b604fe53f513c3c38639a3a',
       'md5=' || md5(pg_get_functiondef('public.set_tenant_id_default()'::regprocedure));

insert into m_res
select 'K5 بعد التراجع: الحارس فضل شايف ١٥ مفتاح (الحزمة دي مابتلمسوش)',
       pg_temp.posting_guard_ok(),
       'guard=' || pg_temp.posting_guard_ok()::text;

insert into m_res
select 'K6 بعد التراجع: الدالة الصحية فضلت ١٥ مفتاح (ملك #92، الحزمة مالمستوش)',
       position('PURCHASE_DISCOUNT' in pg_get_functiondef('public.posting_map_health(uuid)'::regprocedure)) > 0,
       'md5=' || md5(pg_get_functiondef('public.posting_map_health(uuid)'::regprocedure));

insert into m_res
select 'K7 بعد التراجع: عمود نسبة الضريبة والحارسين اتشالوا',
       not exists (select 1 from information_schema.columns
                    where table_schema='public' and table_name='company_settings' and column_name='tax_rate')
         and to_regprocedure('public.company_tax_rate(uuid)') is null
         and not exists (select 1 from pg_trigger where tgname = 'trg_journal_entries_vat_rate'),
       'column/function/trigger removed';

insert into m_res
select 'K8 بعد التراجع: ensure_fiscal_periods رجعت لنص المنشورة',
       md5(pg_get_functiondef('private.ensure_fiscal_periods(uuid,uuid)'::regprocedure)) = 'acb4338b6d7bba3a8745ed89d362a585',
       'md5=' || md5(pg_get_functiondef('private.ensure_fiscal_periods(uuid,uuid)'::regprocedure));

-- إعادة التطبيق
\ir ../migrations/20270102173000_phase1_signup_lockdown.sql
\ir ../migrations/20270102183000_provisioning_tenant_context.sql

insert into m_res
select 'L1 إعادة التطبيق: النسخة الجديدة رجعت',
       md5(pg_get_functiondef('public.handle_new_user()'::regprocedure)) = '8f3ce1db88da13ad3cec09116968cf03'
         and not has_table_privilege('authenticated','public.tenants','INSERT'),
       'md5=' || md5(pg_get_functiondef('public.handle_new_user()'::regprocedure)) ||
       ' · insert=' || has_table_privilege('authenticated','public.tenants','INSERT');

do $l3$
declare
  v_def text;
begin
  select pg_get_constraintdef(oid) into v_def from pg_constraint
   where conname = 'posting_account_map_key_chk' and conrelid = 'public.posting_account_map'::regclass;
  insert into m_res values ('L3 بعد إعادة التطبيق: الحارس فيه PURCHASE_DISCOUNT تاني',
    pg_temp.posting_guard_ok(), 'constraint_def=' || coalesce(left(v_def,60), '(dropped)'));
end
$l3$;

do $reapply$
declare
  t_before int;
  t_after int;
begin
  select count(*) into t_before from public.tenants;
  insert into auth.users (id, email, raw_user_meta_data)
  values (gen_random_uuid(), 'after-reapply@example.test', '{"full_name":"After"}'::jsonb);
  select count(*) into t_after from public.tenants;
  insert into m_res values ('L2 بعد إعادة التطبيق: التسجيل لسه بيعمل حساب بس', t_after = t_before,
    'tenants delta=' || (t_after - t_before));
end
$reapply$;

-- ---------------------------------------------------------------------
-- النتيجة
-- ---------------------------------------------------------------------
\echo ''
\echo '=== نتائج القياس ==='
select step, case when ok is true then 'PASS' when ok is false then 'FAIL' else 'NO RESULT' end as result, detail from m_res order by step;

select count(*) as total,
       count(*) filter (where ok) as passed,
       count(*) filter (where ok is not true) as failed
  from m_res;

do $verdict$
declare
  v_failed int;
  v_list text;
begin
  select count(*), string_agg(step, ' | ') into v_failed, v_list from m_res where ok is not true;
  if v_failed > 0 then
    raise exception 'MEASURE: % خطوة مش ناجحة (فاشلة أو بلا نتيجة) — %', v_failed, v_list;
  end if;
  raise notice 'MEASURE: كل الخطوات نجحت (% خطوة)', (select count(*) from m_res);
end
$verdict$;

rollback;
