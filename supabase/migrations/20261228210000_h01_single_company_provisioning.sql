-- =====================================================================
-- runner     : أي رانر (الملف بيملك المعاملة — begin; أول عبارة وcommit; آخر سطر)
-- H01 — «سياق شركة واحد» (4.7 · 4.22) + تجهيز الشركة الجديدة ذرّيًا
--        + دورة حياة الاشتراك (تجربة ← نشِط ← سماح ← قراءة فقط) + مالك المنصة برّه الشركات
-- package id : H01-v1
-- built on   : main كما أعاده GitHub في ٢٨ ديسمبر ٢٠٢٦ ٥:١٥ م — ملفات H04 (20261228160000) ظاهرة
--              في الشجرة، وhandle_new_user الحالي فيها بروفايل فقط (بلا شركة ولا عضوية)
-- المرجع    : قرار محمد ٢٨ ديسمبر ٥:١٣ م (app chat) + todo-01MAYKE81R8TFEVSDJFKX628VY
--             + todo-01M9AX82G4VCMBDT7W6GPYQGEV (التلات فجوات المقيسة)
-- read from  : src/integrations/supabase/types.ts · 20260203063444 (دليل الحسابات المزروع)
--              20260207003356 (platform_admins / is_platform_admin) · 20261205180300 (الفهارس)
--              20261204074000 (role_section_baseline) · 20261216120000 (فترات المستأجر)
--              20261228160000 (H04: invites / redeem_invite / handle_new_user)
-- scope      : user_tenants (قيد + حارس) · tenants (أعمدة اشتراك) · provision_tenant (جديد)
--              · tenant_subscription_state / tenant_is_writable · guard_tenant_write + تريجراته
--              · platform_admins (حارس عدم العضوية) · platform_tenants_overview /
--              platform_set_subscription / platform_grant_admin / platform_revoke_admin
-- ⚠ حدّ الانفجار — اقرأه قبل أي دمج:
-- ALSO REPLACES (مسار التسجيل — ده مش «ملامسة عابرة»):
--              · public.handle_new_user()  → بروفايل فقط، مفيش شركة
--              · public.auto_assign_default_tenant() → بتحترم بس شركة معلنة في بيانات المستخدم
--              · تريجر on_profile_created_assign_tenant على public.profiles (يتشال — بيولّع)
--              · تريجر zz_auto_assign_default_tenant على **auth.users** (يتشال — بيحط العضو
--                في شركة مش بتاعته، وبعدها provision_tenant بيرفضه). ده DDL على auth:
--                لو الدور مش مسموح له، الحزمة بتقف بـraise صريح ومبتكملش.
--              · public.assign_new_user_role() → بحث بالاسم مقيّد بالشركة
--              (create_invite وswitch_user_tenant وrecompute_* مش بتلمس هنا — شوف
--               ميجريشن الانحراف 20261228205000: المنشورة هي الحقيقة، والريبو بيتقى عليها.)
-- does NOT touch: أي عمود مبالغ · أي دالة ترحيل (post_document_atomic وأخواتها) · redeem_invite
--              · get_current_tenant · جداول/أعمدة/سياسات auth (auth.users
--              بيتلمس في نقطة واحدة بس: إسقاط التريجر المذكور فوق)
-- ALSO CREATES: private.demo_seed (علامة البيانات التجريبية) · بيانات تجريبية مع كل
--              تجهيز (عميل · منتج · فاتورة **مسودة**، بلا قيد وبلا ترقيم حقيقي).
-- CHANGES GRANTS (مش «مفيش منح»): بيسحب insert/update/delete على tenants وuser_tenants
--              من authenticated وanon، وبيسيب select. الرجوع بيرجّع الكتابة — فالمنح
--              جزء من الحزمة ومكتوبة هنا بدل ما تتفهم غلط.
-- ملاحظة: مفيش begin/commit هنا. التنفيذ بـ psql -1 (معاملة واحدة) أو من داخل معاملة الاختبار.
--
-- ⚠ اللي بيمنع سباق «عضويتين في نفس اللحظة» هو الفهرس الفريد
--   ux_user_tenants_one_per_user. التريجر بيدي الرسالة العربية بس — هو مش
--   الضمانة. ممنوع يتشال الفهرس يومًا ما بحجة إن «فيه تريجر».
--
-- ⚠ حارس القراءة فقط بيغطي insert/update/delete/truncate. التغطية بتتحقق
--   لكل جدول في آخر الملف، وأي جدول شركة جديد من غير حارس بيوقف الترحيل.
-- =====================================================================

-- كل بلوك في الملف ده بيعمل raise (٦٥ raise في ١٧٤٨ سطر). مع ON_ERROR_STOP=off
-- الـraise بيوقف البلوك بس والرانر بيكمّل اللي بعده — يعني الحزمة بتفشل وبتطبّق
-- نصّها. الضمانة دلوقتي من الملف نفسه: begin; هنا وcommit; آخر سطر، فكل raise
-- بيرجّع الصفر. ومفيش أوامر psql في الملف: مسار بناء القاعدة في الـCI مش psql،
-- و`\set` بتوصل لبارسر SQL (اتقاست في الـCI: syntax error at or near "\" · 42601).
begin;

-- ---------------------------------------------------------------------
-- 0) فحص مسبق: قيد «مستخدم واحد = شركة واحدة» مش بينفع يتفرض على بيانات فيها
--    مستخدم في أكتر من شركة. بنقف ونقول الأسماء، مش بنختار بدل حد.
-- ---------------------------------------------------------------------
do $pre$
declare
  _n    int;
  _list text;
  _n2   int;
  _list2 text;
  _base_fp  text;
  _base_n   int;
  _base_cur int;
begin
  select count(*), string_agg(x.user_id::text || ' (' || x.c || ' شركات)', ', ')
    into _n, _list
    from (select ut.user_id, count(*) as c
            from public.user_tenants ut
           group by ut.user_id
          having count(*) > 1) x;

  if _n > 0 then
    raise exception 'H01 ABORTED: % مستخدم تابع لأكتر من شركة (%). القيد مش هيتفرض والقرار لمين يفضل مع مين. مفيش أي تغيير اتعمل.',
      _n, _list;
  end if;

  raise notice 'H01 preflight: صفر مستخدم في أكتر من شركة — القيد آمن.';

  -- «مفيش مسار» ≠ «مفيش صف». حارس §6 بيمنع الكتابة الجديدة بس؛ صف مالك منصة موجود
  -- من قبل الحارس بيفضل زي ما هو. لو فيه مالك منصة نشط عضو شركة، الـinvariant اللي
  -- §6 كله مبني عليه مكسور من أول يوم، والحزمة بتعدّي وهي فاكرة إنها حمته.
  select count(*), string_agg(pa.user_id::text, ', ')
    into _n2, _list2
    from public.platform_admins pa
    join public.user_tenants ut on ut.user_id = pa.user_id
   where pa.is_active;

  if _n2 > 0 then
    raise exception 'H01 ABORTED: % مالك منصة نشط عضو في شركة (%). الحارس بيمنع الكتابة الجديدة ومش بيصلّح صفوف قديمة — القرار قبل التنفيذ.',
      _n2, _list2;
  end if;

  raise notice 'H01 preflight: صفر مالك منصة نشط عضو في شركة — الحارس مش بيحمي صف مكسور من الأول.';

  -- خط أساس السياسات: الرجوع بيمقارن بيه، فلو مش موجود الرجوع مش هيقدر يثبت إن
  -- الحالة اللي سابها هي الأصل. الحزمة مش بتسجّله بنفسها — التسجيل قبلها هو اللي
  -- بيدّي معنى للمقارنة. البريفلايت: 20261228205900_h01_policy_baseline_preflight.sql
  if to_regclass('private.policy_baseline_meta') is null
     or to_regclass('private.policy_baseline') is null then
    raise exception 'H01 ABORTED: مفيش خط أساس سياسات (private.policy_baseline). شغّل البريفلايت 20261228205900_h01_policy_baseline_preflight.sql قبل الحزمة. مفيش أي تغيير اتعمل.';
  end if;

  select m.fingerprint, m.row_count into _base_fp, _base_n
    from private.policy_baseline_meta m where m.id = 1;

  if _base_fp is null then
    raise exception 'H01 ABORTED: جدول خط الأساس موجود وبلا بصمة — البريفلايت ما خلّصش. مفيش أي تغيير اتعمل.';
  end if;

  select count(*) into _base_cur from private.policy_baseline;
  if _base_cur <> _base_n then
    raise exception 'H01 ABORTED: خط الأساس ناقص — البصمة بتقول % صف والجدول فيه %. أعد تشغيل البريفلايت بعد مراجعة الجدول.',
      _base_n, _base_cur;
  end if;

  raise notice 'H01 preflight: خط أساس السياسات موجود (بصمة % · % صف).', _base_fp, _base_n;
end
$pre$;

-- ---------------------------------------------------------------------
-- 1) القيد في القاعدة: صف عضوية واحد لكل مستخدم
-- ---------------------------------------------------------------------
-- `create unique index if not exists` بيعدّي بصمت لو فيه فهرس بالاسم بتعريف
-- تاني (مش unique، أو على عمود تاني) — والفحص الذاتي بعدين بيعدّ بالاسم فيقول
-- أخضر على أهم قيد في الحزمة. بنفحص التعريف مش الاسم.
do $idx$
declare
  _def text;
begin
  select pg_get_indexdef(c.oid) into _def
    from pg_class c
   where c.relnamespace = 'public'::regnamespace
     and c.relname = 'ux_user_tenants_one_per_user'
     and c.relkind = 'i';

  if _def is null then
    execute 'create unique index ux_user_tenants_one_per_user on public.user_tenants (user_id)';
  elsif _def not ilike '%unique%' or _def not ilike '%(user_id)%' then
    raise exception 'H01 ABORTED: فهرس ux_user_tenants_one_per_user موجود بتعريف تاني — مش هعدّي وأنا فاكر إن القيد متفرض. التعريف: %', _def;
  end if;
end
$idx$;

comment on index public.ux_user_tenants_one_per_user is
  'H01: مستخدم واحد = شركة واحدة. قرار محمد ٢٠٢٦-١٢-٢٨. القيد في القاعدة، مش اتفاق في الكود.';

-- حارس بيقول السبب بالعربي-الكودي بدل خطأ فهرس جاف، وبيثبّت is_default = true
-- (عضوية واحدة يعنى هي الافتراضية دايمًا، فمفيش حالة «صفين، واحد مش افتراضي»).
create or replace function public.guard_user_tenants_single_company()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _other uuid;
begin
  if exists (select 1 from public.platform_admins pa
              where pa.user_id = NEW.user_id and pa.is_active) then
    raise exception 'PLATFORM_ADMIN_IS_NOT_A_TENANT: المستخدم % مالك منصة، ومينفعش يكون عضو في شركة', NEW.user_id
      using errcode = '42501';
  end if;

  if TG_OP = 'INSERT' then
    select ut.tenant_id into _other
      from public.user_tenants ut
     where ut.user_id = NEW.user_id
     limit 1;
  else
    select ut.tenant_id into _other
      from public.user_tenants ut
     where ut.user_id = NEW.user_id and ut.id <> NEW.id
     limit 1;
  end if;

  if _other is not null then
    raise exception 'ONE_COMPANY_PER_USER: المستخدم % عضو بالفعل في شركة % — ممنوع عضوية تانية', NEW.user_id, _other
      using errcode = '23505',
            hint = 'كل شركة مستخدميها لوحدها. حساب جديد = شركة جديدة، مش عضوية زيادة.';
  end if;

  NEW.is_default := true;
  return NEW;
end
$fn$;

revoke all on function public.guard_user_tenants_single_company() from public, anon, authenticated;

drop trigger if exists trg_user_tenants_single_company on public.user_tenants;
create trigger trg_user_tenants_single_company
  before insert or update of user_id on public.user_tenants
  for each row execute function public.guard_user_tenants_single_company();

-- ---------------------------------------------------------------------
-- 2) مفيش مسار عميل بيكتب العضوية ولا الشركة مباشرة.
--    الإنشاء بقى من provision_tenant() بس، والتعديل من دوال المنصة بس.
-- ---------------------------------------------------------------------
do $pol$
declare
  r record;
  _dropped int := 0;
  _kept    int := 0;
  _open    text;
  _noselect text;
begin
  -- ⚠ سياسة `ALL` بتغطي SELECT كمان. إسقاطها بياخد معاه الرؤية وبيسيب القايمة
  -- فاضية بصمت (RLS شغال + صفر سياسة قراءة = صفر صفوف). والكتابة مش محتاجة
  -- إسقاطها: المنح بتتسحب تحت، وسياسة ALL بلا منحة كتابة زخرفية. فبنسقط
  -- INSERT/UPDATE/DELETE بس، وبنسيب ALL مكانه.
  for r in
    select tablename, policyname from pg_policies
     where schemaname = 'public'
       and tablename in ('user_tenants', 'tenants')
       and cmd in ('INSERT', 'UPDATE', 'DELETE')
  loop
    execute format('drop policy if exists %I on public.%I', r.policyname, r.tablename);
    _dropped := _dropped + 1;
  end loop;

  select count(*) into _kept from pg_policies
   where schemaname = 'public' and tablename in ('user_tenants', 'tenants')
     and cmd in ('SELECT', 'ALL');

  -- شرطان قبل أي منحة قراءة: RLS شغال، وسياسة بتغطي SELECT موجودة.
  -- RLS مقفول ⇒ كل مستخدم مسجّل بيقرا كل العضويات وكل الشركات.
  select string_agg(c.relname, ' · ') into _open
    from pg_class c
   where c.relnamespace = 'public'::regnamespace
     and c.relname in ('user_tenants', 'tenants')
     and not c.relrowsecurity;
  if _open is not null then
    raise exception 'H01 ABORTED: RLS مش مفعّل على % — منحة SELECT هتفتح كل الصفوف. مفيش تغيير اتعمل.', _open;
  end if;

  select string_agg(x.tbl, ' · ') into _noselect
    from (values ('user_tenants'), ('tenants')) x(tbl)
   where not exists (
     select 1 from pg_policies p
      where p.schemaname = 'public' and p.tablename = x.tbl
        and p.cmd in ('SELECT', 'ALL'));
  if _noselect is not null then
    raise exception 'H01 ABORTED: مفيش سياسة بتغطي SELECT على % — القايمة هتفضى بصمت بعد المنحة.', _noselect;
  end if;

  raise notice 'H01 §2: أسقطت % سياسة كتابة · سبت % سياسة بتغطي SELECT · RLS شغال على الجدولين', _dropped, _kept;
end
$pol$;

revoke insert, update, delete on public.user_tenants from authenticated, anon;
revoke insert, update, delete on public.tenants      from authenticated, anon;
grant select on public.user_tenants to authenticated;
grant select on public.tenants      to authenticated;

-- switch_user_tenant: **مش بتلمس هنا.** النسخة المنشورة فيها فحص auth.uid()
-- (مقيس على المنشورة ٢٩ ديسمبر)، وميجريشن الانحراف 20261228205000 هو اللي بيحطها
-- في الريبو. الحزمة دي مش بتكتبها ولا بترجّعها — عشان مايبقاش فيه نسختين بيتنافسوا.

-- ---------------------------------------------------------------------
-- 3) دورة حياة الاشتراك: تجربة ١٤ يوم ← نشِط ← سماح ← قراءة فقط.
--    الحالة مش عمود بيتحدّث بمهمة مجدولة — دالة بتشتقها من التواريخ، عشان مفيش
--    شركة تفضل «نشطة» لأن محدش شغّل الـjob. العمود subscription_status هو تدخّل
--    إداري (comp / read_only / إيقاف يدوي)، والتواريخ هي الحقيقة.
-- ---------------------------------------------------------------------
alter table public.tenants
  add column if not exists subscription_status text not null default 'trial',
  add column if not exists trial_ends_at       timestamptz,
  add column if not exists paid_until          timestamptz,
  add column if not exists grace_days          int not null default 7,
  add column if not exists suspended_at        timestamptz;

do $ck$
begin
  if not exists (select 1 from pg_constraint
                  where conname = 'tenants_subscription_status_ck'
                    and conrelid = 'public.tenants'::regclass) then
    alter table public.tenants
      add constraint tenants_subscription_status_ck
      check (subscription_status in ('trial', 'active', 'comp', 'read_only', 'suspended'));
  end if;
  if not exists (select 1 from pg_constraint
                  where conname = 'tenants_grace_days_ck'
                    and conrelid = 'public.tenants'::regclass) then
    alter table public.tenants
      add constraint tenants_grace_days_ck check (grace_days between 0 and 90);
  end if;
end
$ck$;

-- الشركات الموجودة قبل الحزمة: comp — مش تجربة ومش هتتقفل. القرار ده محتاج
-- تثبيت من محمد؛ الحزمة بتحافظ على الوضع الحالي بدل ما تفتح اشتراك لحد.
update public.tenants
   set subscription_status = 'comp'
 where subscription_status = 'trial'
   and trial_ends_at is null
   and paid_until is null;

comment on column public.tenants.subscription_status is
  'H01: تدخّل إداري (trial/active/comp/read_only/suspended). الحالة الفعلية من tenant_subscription_state().';

create or replace function public.tenant_subscription_state(_tenant_id uuid)
returns text
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _t public.tenants;
begin
  if _tenant_id is null then
    return null;
  end if;

  -- H01: الدالتان ممنوحتان لـauthenticated. قبل كده أي مستخدم مسجّل كان يقدر
  -- يسأل عن حالة اشتراك **أي شركة** بالـUUID. الشرط هنا: عضوية في الشركة، أو
  -- مالك منصة، أو نداء داخلي بلا JWT (service role، الحارس، التجهيز، التشغيل).
  -- الحارس بينادي `tenant_is_writable(get_current_tenant())` من جلسة العضو نفسه،
  -- فالعضوية موجودة والفحص مش بيكسره — ده مقيس في القبول.
  if auth.uid() is not null
     and not exists (select 1 from public.user_tenants ut
                      where ut.tenant_id = _tenant_id
                        and ut.user_id = auth.uid())
     and not coalesce(public.is_platform_admin(auth.uid()), false) then
    raise exception 'TENANT_STATE_FORBIDDEN: مش عضو في الشركة دي.'
      using errcode = '42501';
  end if;

  select * into _t from public.tenants where id = _tenant_id;
  if _t.id is null then
    return null;
  end if;

  if not coalesce(_t.is_active, true) or _t.subscription_status = 'suspended' then
    return 'suspended';
  end if;
  if _t.subscription_status = 'comp' then
    return 'active';
  end if;
  if _t.subscription_status = 'read_only' then
    return 'read_only';
  end if;

  if _t.subscription_status = 'trial' then
    if _t.trial_ends_at is null then
      return 'trial';
    end if;
    return case when now() < _t.trial_ends_at then 'trial' else 'read_only' end;
  end if;

  -- active
  if _t.paid_until is null then
    return 'active';
  end if;
  if now() < _t.paid_until then
    return 'active';
  end if;
  if now() < _t.paid_until + make_interval(days => greatest(coalesce(_t.grace_days, 7), 0)) then
    return 'grace';
  end if;
  return 'read_only';
end
$fn$;

revoke all on function public.tenant_subscription_state(uuid) from public, anon;
grant execute on function public.tenant_subscription_state(uuid) to authenticated;

create or replace function public.tenant_is_writable(_tenant_id uuid default public.get_current_tenant())
returns boolean
language sql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
  -- 'grace' مكتوبة عن قصد: العميل المتأخر يوم واحد مش بيتقطع، والـ٧ أيام
  -- اللي الحزمة بتوعد بيها بتبقى حقيقية. بعدها read_only زي ما هو.
  select coalesce(public.tenant_subscription_state(_tenant_id) in ('trial', 'active', 'grace'), false);
$fn$;

revoke all on function public.tenant_is_writable(uuid) from public, anon;
grant execute on function public.tenant_is_writable(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 3ب) توكن التجهيز: دليل معاملة، مش علم جلسة
--     العلم (`h01.provisioning`) كان قيمة جلسة، و`set_config` متاحة لـauthenticated
--     في بوستجرس — يعني الحارس اللي هو حد الشركة بين المستأجرين كان معلّق على قيمة
--     يقدر أي عميل يظبطها. التوكن صف في جدول خاص مفيش عليه أي منحة، فمفيش عميل
--     يقدر يزرعه؛ والمطابقة على (pid, xid) بتخلّيه خاص بالجلسة والمعاملة.
--     `pg_current_xact_id_if_assigned()` في الفحص (مش `txid_current()`): التانية
--     بتخصّص XID، والحارس بيفحص في كل كتابة — تخصيص XID من مسار قراءة بيضغط
--     على wraparound. والكتابة دايمًا ليها XID، فالحارس بيشوف رقم.
-- ---------------------------------------------------------------------
do $tok$
begin
  if to_regclass('private.provisioning_token') is null then
    execute 'create table private.provisioning_token (
               pid        int primary key,
               xid        bigint not null,
               created_at timestamptz not null default now())';
  else
    if (select count(*) from information_schema.columns
         where table_schema='private' and table_name='provisioning_token'
           and column_name in ('pid','xid','created_at')) <> 3 then
      raise exception 'H01 ABORTED: private.provisioning_token موجود بتعريف تاني — مش هعدّي.';
    end if;
  end if;
  execute 'alter table private.provisioning_token enable row level security';
  execute 'revoke all on private.provisioning_token from public, anon, authenticated';
end
$tok$;

comment on table private.provisioning_token is
  'H01: توكن مسار التجهيز — صف واحد لكل جلسة بتجهّز شركة. صفر منح لـanon/authenticated/public، فمفيش عميل يقدر يزرعه.';

-- ---------------------------------------------------------------------
-- 4) القراءة فقط على مستوى القاعدة، مش على مستوى الواجهة.
--    الحارس statement-level على كل جدول شركة: تكلفته صفر تقريبًا (مرة لكل جملة،
--    مش لكل صف)، وبيمسك كل مسار — PostgREST وكل دالة definer — لأن التريجر بيشتغل
--    حتى لو الدالة بتشتغل بصلاحية المالك.
--    المستثنى: هوية/أمان المستخدم، جداول المنصة، الاشتراك نفسه، والسجلات.
-- ---------------------------------------------------------------------
create or replace function public.guard_tenant_write()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _tenant uuid;
  _state  text;
begin
  -- service_role / postgres / مهمة صيانة: مفيش مستخدم في الجلسة، مفيش حارس.
  if auth.uid() is null then
    return null;
  end if;
  -- مالك المنصة مش عضو في أي شركة؛ كتابته بتمر من دوال المنصة.
  if public.is_platform_admin(auth.uid()) then
    return null;
  end if;

  _tenant := public.get_current_tenant();
  if _tenant is null then
    -- جلسة بلا شركة مش «مسموح»: أي مستخدم مسجّل بلا عضوية كان بيعدّي الحارس
    -- على كل جداول الشركة. المسار الوحيد المسموح هو التجهيز، وبيعلن نفسه بتوكن
    -- صف في private.provisioning_token — مش بعلم جلسة يقدر أي عميل يرفعه.
    -- مطابقة على (pid, xid). ولو مفيش XID مخصّص ⇒ NULL ⇒ **رفض**، مش تعدية:
    -- «مفيش دليل» مش «مطابق».
    if exists (
         select 1 from private.provisioning_token t
          where t.pid = pg_backend_pid()
            and t.xid = pg_current_xact_id_if_assigned()::text::bigint
       ) then
      return null;
    end if;
    raise exception 'NO_TENANT_CONTEXT: الجلسة بلا شركة — % على % مرفوض. مسار التجهيز بس هو اللي بيعدّي.',
      TG_OP, TG_TABLE_NAME using errcode = '42501';
  end if;

  _state := public.tenant_subscription_state(_tenant);
  -- القائمة في مكان واحد: tenant_is_writable. أي حالة تتضاف ليها بتتضاف هنا
  -- تلقائيًا — النسخة القديمة كان فيها قائمة تانية جوه الحارس، فحالة «سماح»
  -- اتضافت في الدالة وفاضلة مرفوضة في التريجر.
  if public.tenant_is_writable(_tenant) then
    return null;
  end if;

  raise exception 'TENANT_READ_ONLY: الشركة في وضع «%» — % على % مرفوض. البيانات محفوظة، ومفيش مسح.',
    _state, TG_OP, TG_TABLE_NAME
    using errcode = '42501',
          hint = 'القراءة شغالة. الكتابة بترجع بعد تجديد الاشتراك.';
end
$fn$;

revoke all on function public.guard_tenant_write() from public, anon, authenticated;

-- المستثنيون: جدول واحد هو المصدر الوحيد للاستثناءات، بيقراه الفحص هنا
-- وبيقراه فحص الـCI (scripts/audits/check-tenant-guard.mjs). لو الاستثناءات
-- كانت مكتوبة في مكانين، بيختلفوا في أول تعديل.
create table if not exists private.tenant_guard_exempt (
  table_name text primary key,
  reason     text not null
);

insert into private.tenant_guard_exempt (table_name, reason) values
  ('tenants',                    'سجل الشركات نفسه — جذر الحد'),
  ('user_tenants',               'جدول العضوية — مصدر الهوية، مش بيانات شركة'),
  ('user_roles',                 'الأدوار: هوية وصلاحية، مش بيانات تشغيل'),
  ('custom_roles',               'تعريفات الأدوار'),
  ('role_section_permissions',   'تعريفات صلاحيات'),
  ('role_limits',                'حدود الأدوار'),
  ('role_field_permissions',     'صلاحيات الحقول'),
  ('role_section_baseline',      'خط أساس الصلاحيات'),
  ('field_catalog',              'كتالوج الحقول'),
  ('user_permission_overrides',  'تجاوزات صلاحيات المستخدم'),
  ('user_limit_overrides',       'تجاوزات حدود المستخدم'),
  ('profiles',                   'بيانات المستخدم نفسه، مش الشركة'),
  ('user_preferences',           'تفضيلات المستخدم'),
  ('user_sidebar_settings',      'تفضيلات القائمة'),
  ('user_2fa_settings',          'إعدادات الأمان الشخصية'),
  ('push_subscriptions',         'اشتراكات إشعارات المستخدم'),
  ('notifications',              'إشعارات — لازم تشتغل حتى في القراءة فقط'),
  ('rate_limits',                'عدّادات مؤقتة'),
  ('activity_logs',              'سجل تدقيق — الكتابة فيه ممنوعة تمنع التدقيق'),
  ('platform_admins',            'مستوى المنصة، فوق الشركات'),
  ('platform_audit_logs',        'سجل تدقيق المنصة'),
  ('invites',                    'دعوات — مسار انضمام لازم يشتغل'),
  ('invite_redemption_attempts', 'سجل محاولات الدعوة'),
  ('system_settings',            'إعدادات نظام عامة')
on conflict (table_name) do nothing;

do $trg$
declare
  r record;
begin
  for r in
    select c.relname
      from pg_class c
      join pg_namespace n on n.oid = c.relnamespace
      join pg_attribute a on a.attrelid = c.oid
     where n.nspname = 'public' and c.relkind = 'r'
       and a.attname = 'tenant_id' and not a.attisdropped and a.attnum > 0
       and not exists (select 1 from private.tenant_guard_exempt e where e.table_name = c.relname)
     order by c.relname
  loop
    execute format('drop trigger if exists trg_tenant_write_guard on public.%I', r.relname);
    -- truncate معاهم: الحارس قبل كده كان بيسيب TRUNCATE يفضّي جداول شركة
    -- في وضع القراءة فقط، والرسالة نفسها بتقول «البيانات محفوظة».
    execute format(
      'create trigger trg_tenant_write_guard before insert or update or delete or truncate on public.%I '
      || 'for each statement execute function public.guard_tenant_write()', r.relname);
  end loop;
end
$trg$;

-- ---------------------------------------------------------------------
-- 4ب) الأدوار: الفريد العالمي على الاسم بيمنع شركة تانية على نفس القاعدة.
--
-- `custom_roles_name_key` فريد على `name` لوحده. معنى ذلك إن «محاسب» تقدر
-- تتوجد مرة واحدة في القاعدة كلها — فأول شركة بتاخد الستة أدوار النظامية،
-- وأي شركة تانية بتفشل عند أول دور. ده بيخالف قرار محمد (كل شركة محاسبها
-- لوحدها) حرفيًا: نفس الاسم مسموح في شركات مختلفة، وممنوع يتكرر جوه الشركة
-- الواحدة.
--
-- التغيير على جدول مستخدم (custom_roles) ومقصود. الفحص قبله بيوقف الحزمة
-- بالاسم لو فيه تكرار داخل نفس الشركة، لأن التغيير نفسه هيفشل وقتها.
-- ---------------------------------------------------------------------
do $dup$
declare
  _dups text;
begin
  select string_agg(format('شركة %s: «%s» ×%s',
                           coalesce(x.tenant_id::text, 'بلا شركة'), x.name, x.c), ' · ')
    into _dups
    from (select tenant_id, name, count(*) as c
            from public.custom_roles
           group by tenant_id, name
          having count(*) > 1) x;

  if _dups is not null then
    raise exception 'H01 ABORTED: أسماء أدوار مكرّرة داخل نفس الشركة (%). الفريد الجديد مش هينفع يتفرض قبل ما حد يقرر. مفيش أي تغيير اتعمل.', _dups;
  end if;
end
$dup$;

alter table public.custom_roles drop constraint if exists custom_roles_name_key;
drop index if exists public.custom_roles_name_key;

-- التمييز بين «عام» و«شركة» مقصود ومفروض، مش محسوب بـcoalesce. القيمة البديلة
-- (coalesce(tenant_id, zero-uuid)) كانت بتخلط «عام» بشركة وهمية؛ قيدين جزئيين
-- بدلها: واحد للعام وواحد للشركة، وكل واحد بيقول شرطه بنفسه.
--
-- التطبيع العربي: الأسماء بتتخزن وتتقارن بايت ببايت، من غير أي تطبيع — «أحمد»
-- و«احمد» اسمين مختلفين، والهمزة والتاء المربوطة والمسافات وحالة الحرف كلها
-- فروق حقيقية. ده سلوك القاعدة الحالي موثّقًا، مش قاعدة جديدة: أي تطبيع يحتاج
-- قرار تسمية صريح، وفحص اصطدامات على المنشورة قبل التنفيذ.
drop index if exists public.ux_custom_roles_tenant_name;
create unique index if not exists ux_custom_roles_global_name
  on public.custom_roles (name) where tenant_id is null;
create unique index if not exists ux_custom_roles_tenant_name
  on public.custom_roles (tenant_id, name) where tenant_id is not null;

comment on index public.ux_custom_roles_global_name is
  'H01: الاسم فريد بين الأدوار العامة (tenant_id is null).';
comment on index public.ux_custom_roles_tenant_name is
  'H01: اسم الدور فريد داخل الشركة، مش على مستوى القاعدة — كل شركة محاسبها لوحدها.';

-- مسارات الإدراج في الريبو اللي بتسيب tenant_id فاضي (أدوار عامة) مقصودة
-- ومحصورة: 20251225000751 (الأدوار الأساسية القديمة) · 20261216150000
-- (الدور العام «مشاهد») · واختبار الحزمة دي. أي مسار جديد بيسيب tenant_id فاضي
-- بيدخل دورًا عامًا وياخد قيد العام — فالفرق لازم يكون مكتوب في المسار نفسه،
-- والبلوك ده بيقول الأدوار العامة الموجودة بصوت عالي عشان الفرق يبان.
do $globals$
declare _n int; _list text;
begin
  select count(*), string_agg(name, ', ' order by name) into _n, _list
    from public.custom_roles where tenant_id is null;
  raise notice 'H01: أدوار عامة (tenant_id is null) = % [%] — أي دور شركة هنا بيبقى عام بالسهو', _n, coalesce(_list, '');
end $globals$;

-- ---------------------------------------------------------------------
-- 4ب-٢) دليل الحسابات: نفس مشكلة اسم الدور، على رمز الحساب.
--
-- `chart_of_accounts_code_key` فريد على `code` لوحده — يعني «1130» تقدر تتوجد
-- مرة واحدة في القاعدة كلها. أول شركة بتاخد الـ٢٧ حساب، وأي شركة تانية بتفشل
-- عند أول حساب. اتقاس على بناء نضيف: duplicate key value violates unique
-- constraint "chart_of_accounts_code_key".
-- ---------------------------------------------------------------------
do $dup2$
declare
  _dups text;
begin
  select string_agg(format('شركة %s: «%s» ×%s',
                           coalesce(x.tenant_id::text, 'بلا شركة'), x.code, x.c), ' · ')
    into _dups
    from (select tenant_id, code, count(*) as c
            from public.chart_of_accounts
           group by tenant_id, code
          having count(*) > 1) x;

  if _dups is not null then
    raise exception 'H01 ABORTED: رموز حسابات مكرّرة داخل نفس الشركة (%). مفيش أي تغيير اتعمل.', _dups;
  end if;
end
$dup2$;

-- chart_of_accounts فاضلة على coalesce، وده مقصود مش نسيان: الفحص اللي فوق
-- محتاج custom_roles تفصل «عام» عن «شركة» لأن الإسناد بيختار بينهم؛ دليل
-- الحسابات مفيهوش أدوار عامة، فالقيمة البديلة مكافئة وظيفيًا، ومفيش سبب نغيّرها
-- في نفس الحزمة. لو اتغيّرت يومًا، تتغيّر لوحدها مع فحصها.
alter table public.chart_of_accounts drop constraint if exists chart_of_accounts_code_key;
drop index if exists public.chart_of_accounts_code_key;

create unique index if not exists ux_chart_of_accounts_tenant_code
  on public.chart_of_accounts (coalesce(tenant_id, '00000000-0000-0000-0000-000000000000'::uuid), code);

comment on index public.ux_chart_of_accounts_tenant_code is
  'H01: رمز الحساب فريد داخل الشركة، مش على مستوى القاعدة — كل شركة دليل حساباتها لوحده.';

-- ---------------------------------------------------------------------
-- 4ج) إصلاح تابع للقيد الجديد: assign_new_user_role بتدور على الدور بالاسم بس.
--
-- المسح الميكانيكي لكل استعلام على custom_roles بيطابق بالاسم (٢٨ موضع) لقى
-- واحد بس بلا فلتر شركة وبيقصد صف واحد: الدالة دي. قبل القيد الجديد كان الاسم
-- فريد عالميًا فالسؤال مش مطروح؛ بعده، «مشاهد» موجودة في كل شركة، والـSELECT
-- INTO بياخد صف عشوائي — يعني ممكن يسند للمستخدم دور مخصص بتاع شركة تانية.
--
-- الترتيب بيفضّل دور الشركة، والعام (tenant_id NULL) بديل أخير زي ما كان.
-- ---------------------------------------------------------------------
create or replace function public.assign_new_user_role(
  p_user_id uuid, p_tenant_id uuid, p_is_owner boolean
) returns uuid
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  v_name text := case when p_is_owner then 'مدير النظام' else 'مشاهد' end;
  -- الدور مش ثابت في الكود: بيتاخد من `base_role` بتاع الدور المخصص اللي
  -- اتسند فعلًا. الحارس بيشترط تطابق `user_roles.role` مع `base_role`، فأي
  -- قيمة ثابتة هنا بتختلف عن التصنيف الحقيقي في أول تغيير ليه.
  v_role public.app_role;
  v_id uuid;
begin
  if p_user_id is null or p_tenant_id is null then
    raise exception 'ASSIGN_INPUT_NULL: user أو tenant فاضي' using errcode = '42501';
  end if;

  select cr.id, cr.base_role into v_id, v_role
    from public.custom_roles cr
   where cr.name = v_name
     and (cr.tenant_id = p_tenant_id or cr.tenant_id is null)
   order by (cr.tenant_id = p_tenant_id) desc nulls last,
            cr.is_system desc nulls last,
            cr.created_at
   limit 1;

  if v_id is null then
    raise exception 'CUSTOM_ROLE_MISSING: الدور المخصص «%» مش موجود، فمينفعش أسند للمستخدم دور مخصص', v_name
      using errcode = '42501';
  end if;

  if exists (select 1 from public.user_roles where user_id = p_user_id) then
    return null;
  end if;

  insert into public.user_roles (user_id, role, tenant_id, custom_role_id)
  values (p_user_id, v_role, p_tenant_id, v_id);
  return v_id;
end
$fn$;

-- المنح مش بتتلمس: create or replace بيحافظ على ACL الموجود. تغيير المنح هنا
-- كان هيقطع نداءً قائمًا من غير داعي.

-- ---------------------------------------------------------------------
-- 4د) handle_new_user: حساب فقط، مفيش شركة.
--
-- النسخة اللي على القاعدة (وبناء الريبو من الصفر) بتعمل لكل مستخدم جديد
-- **شركة كاملة بالاسم**: `insert into tenants` + عضوية مالك + دور admin.
-- شركة زي دي بتتولد من غير فترة محاسبية ومن غير دليل حسابات ومن غير خريطة
-- ترحيل — يعني مستحيل ترحّل قيد واحد، و`provision_tenant` بعدها بيرفض
-- (ALREADY_PROVISIONED). ده بالظبط الفجوة اللي الحزمة دي موجودة عشان تقفلها.
--
-- القرار: التسجيل بيعمل الحساب بس. الشركة بتيجي من `provision_tenant` في
-- معاملة واحدة كاملة. أي مسار تاني بيخترع شركة بيخترع شركة ناقصة.
-- (H04 بيحط نفس النسخة — الاتنين متطابقين، فأي ترتيب بينهم بيدي نفس النتيجة.)
-- ---------------------------------------------------------------------
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
begin
  -- `profiles.full_name` = NOT NULL. تسجيل بالتليفون مالوش بريد، فـ
  -- `split_part(NULL,'@',1)` بيرجّع NULL والإدراج بيفشل — يعني التسجيل يتقفل
  -- للحالة دي. الاحتياطي الأخير بيقفلها.
  insert into public.profiles (id, full_name)
  values (NEW.id,
          coalesce(nullif(NEW.raw_user_meta_data ->> 'full_name', ''),
                   nullif(split_part(coalesce(NEW.email, ''), '@', 1), ''),
                   'مستخدم'))
  on conflict (id) do nothing;
  return NEW;
end
$fn$;

-- ---------------------------------------------------------------------
-- 4هـ) auto_assign_default_tenant: مفيش شركة مدفونة في الدالة.
--
-- النسخة اللي على القاعدة (وبناء الريبو من الصفر) بتحط **كل مستخدم جديد** في
-- شركة ثابتة بالـUUID: `a0000000-0000-0000-0000-000000000001`. يعني أي حد
-- بيعمل حساب بيدخل شركة مش بتاعته، بعضوية `is_default = true` — وده بيكسر
-- «مستخدم واحد = شركة واحدة» من أول تسجيل، وبيدي عضوية في شركة قائمة لأي حد
-- يعمل حساب. على المنشورة الشركة دي شركة قائمة.
--
-- النسخة دي بتحترم بس شركة **معلنة صراحة** في بيانات المستخدم (مسار الدعوة).
-- مفيش دعوة = مفيش عضوية: الشركة بتيجي من provision_tenant.
--
-- ⚠ بعد الحزمة: **مفيش أي تريجر بينادي الدالة دي.** التريجر الوحيد اللي كان
-- بيناديها (`zz_auto_assign_default_tenant` على `auth.users`) اتشال فوق.
-- مسار الانضمام الحقيقي هو `redeem_invite` في H04 (توكن + بريد مطابق).
-- الدالة سايبة موجودة لأن نداءً صريحًا ليها ممكن يكون موجود برّه الريبو؛
-- ولو اتأكد إن مفيش، تتشال في مرور تاني.
-- ---------------------------------------------------------------------
-- التريجر الحقيقي على `auth.users`: `zz_auto_assign_default_tenant`. مقيس على
-- بناء الريبو: موجود وبينادي الدالة دي. وبعد الحزمة مفيش أي تريجر بينادي عليها.
--
-- **ليه يتشال مش يتصلح:** أول عضوية مالهاش تعارض، فحارس العضوية الواحدة
-- والفهرس الفريد مش هيمنعوها. النتيجة كانت عضو جديد في شركة مش بتاعته،
-- و`provision_tenant` بعدها بيرفض `ALREADY_PROVISIONED` — يعني المستخدم اتحبس
-- في الشركة الغلط ومش قادر يعمل شركته. مسار الانضمام الحقيقي هو `redeem_invite`
-- في H04 (توكن + بريد مطابق)، ومش محتاج تريجر على auth.users.
--
-- ولو الـDDL على auth.users مش مسموح للدور اللي بينفّذ، الحزمة بتقف وتقول —
-- مش بتعدّي وهي فاكرة إنها شالت حاجة.
do $auth$
begin
  if exists (select 1 from pg_trigger
              where tgname = 'zz_auto_assign_default_tenant'
                and tgrelid = 'auth.users'::regclass
                and not tgisinternal) then
    begin
      drop trigger zz_auto_assign_default_tenant on auth.users;
    exception
      when insufficient_privilege then
        raise exception 'H01 ABORTED: مقدرتش أشيل تريجر zz_auto_assign_default_tenant من auth.users (صلاحية ناقصة). التنفيذ لازم يكون بدور عنده DDL على auth.users.';
    end;
  end if;

  if exists (select 1 from pg_trigger
              where tgname = 'zz_auto_assign_default_tenant'
                and tgrelid = 'auth.users'::regclass
                and not tgisinternal) then
    raise exception 'H01 ABORTED: تريجر zz_auto_assign_default_tenant لسه موجود بعد المحاولة — مش هعدّي وأنا فاكر إنه اتشال.';
  end if;
end
$auth$;

-- وعلى بناء من الصفر (مش على المنشورة) فيه تريجر تاني على `profiles` بينادي نفس
-- الدالة، والدالة بتقرا `NEW.raw_user_meta_data` — عمود موجود على `auth.users`
-- بس، فكل إدراج بروفايل بيرمي. اتشال عشان البناء من الصفر يشتغل.
drop trigger if exists on_profile_created_assign_tenant on public.profiles;

create or replace function public.auto_assign_default_tenant()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  v_tenant uuid;
begin
  if exists (select 1 from public.user_tenants where user_id = NEW.id) then
    return NEW;
  end if;

  v_tenant := nullif(NEW.raw_user_meta_data ->> 'tenant_id', '')::uuid;
  if v_tenant is null then
    return NEW;
  end if;

  insert into public.user_tenants (user_id, tenant_id, role, is_default)
  values (NEW.id, v_tenant, 'member', true)
  on conflict do nothing;

  return NEW;
end
$fn$;

-- ---------------------------------------------------------------------
-- 4هـ) علامة البيانات التجريبية
--     مش عمود على customers/products/invoices: ده تغيير سكيما على ٣ جداول،
--     وinvoices عليها ٢٥ تريجر. والتنظيف بالاسم («عميل تجريبي») بيموت أول ما
--     حد يغيّر الاسم. صف لكل كائن بيدّي حذف بالمعرّف، وبيتمسح مع الرجوع،
--     ومش بيلمس جداول الأعمال.
-- ---------------------------------------------------------------------
do $ds$
begin
  if to_regclass('private.demo_seed') is null then
    execute 'create table private.demo_seed (
               tenant_id  uuid not null references public.tenants(id) on delete cascade,
               table_name text not null,
               row_id     uuid not null,
               created_at timestamptz not null default now(),
               primary key (table_name, row_id))';
  else
    -- `create table if not exists` بيعدّي بصمت على تعريف تاني — بنفحص الأعمدة.
    if (select count(*) from information_schema.columns
         where table_schema='private' and table_name='demo_seed'
           and column_name in ('tenant_id','table_name','row_id','created_at')) <> 4 then
      raise exception 'H01 ABORTED: private.demo_seed موجود بتعريف تاني — مش هعدّي وأنا فاكر إن العلامة شغالة.';
    end if;
  end if;
  execute 'alter table private.demo_seed enable row level security';
  execute 'revoke all on private.demo_seed from public, anon, authenticated';
end
$ds$;

comment on table private.demo_seed is
  'H01: علامة البيانات التجريبية — صف لكل كائن اتزرع مع تجهيز الشركة. الحذف بالمعرّف، مش بالاسم.';

-- ---------------------------------------------------------------------
-- 5) التجهيز الذرّي: شركة + مالكها + الفترة المحاسبية + دليل الحسابات + الأدوار
--    في معاملة واحدة. الفشل في أي خطوة = مفيش شركة نصّ-جاهزة.
--
--    ليه دالة واحدة وليس أربع خطوات يدوية: todo-01M9AX82G4VCMBDT7W6GPYQGEV قاس
--    تلات فجوات (handle_new_user بيفشل · مفيش فترة للمستأجر · دليل حسابات بـNULL).
--    الحزمة دي بتقفل التلاتة في مسار واحد، وأي شركة بتتولد منه بتلاقي نظام شغال.
-- ---------------------------------------------------------------------
create or replace function private.provision_tenant_core(
  _uid            uuid,
  _company_name   text,
  _owner_full_name text default null,
  _slug           text default null,
  _trial_days     int  default 14
) returns jsonb
language plpgsql
security definer
set search_path to 'public', 'auth', 'pg_temp'
as $fn$
declare
  _name    text;
  _slug_in text;
  _slug_out text;
  _tid     uuid;
  _n       int;
  _yr      int;
  _acc     int := 0;
  _roles   int := 0;
  _res     jsonb;
  _state   text;
  _demo_cust uuid;
  _demo_prod uuid;
  _demo_inv  uuid;
  -- نفس الستة اللي الشركة الموجودة عندها بالاسم، عشان أي كود بيدوّر على
  -- «مشاهد» أو «مدير النظام» يلاقيهم في كل شركة، ومحدش يخترع أسماء جديدة.
  _sys_roles text[][] := array[
    ['admin',      'مدير النظام'],
    ['accountant', 'محاسب'],
    ['sales',      'موظف مبيعات'],
    ['warehouse',  'أمين مخزن'],
    ['hr',         'موارد بشرية'],
    ['sales',      'مشاهد']
  ];
  _i int;
begin
  if _uid is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501';
  end if;

  -- علم مسار التجهيز: الحارس بيسمح بجلسة بلا شركة لو العلم ده مرفوع بس.
  -- is_local = true ⇒ بيرجع تلقائيًا بانتهاء المعاملة، وبنشيله صريح في الآخر.
  insert into private.provisioning_token (pid, xid)
  values (pg_backend_pid(), pg_current_xact_id()::text::bigint)
  on conflict (pid) do update set xid = excluded.xid, created_at = now();

  _name := btrim(coalesce(_company_name, ''));
  if length(_name) < 2 then
    raise exception 'INVALID_COMPANY_NAME: اسم الشركة لازم حرفين على الأقل' using errcode = '22023';
  end if;

  if not exists (select 1 from auth.users u
                  where u.id = _uid and u.email_confirmed_at is not null) then
    raise exception 'EMAIL_NOT_CONFIRMED' using errcode = '42501';
  end if;

  if exists (select 1 from public.user_tenants ut where ut.user_id = _uid) then
    raise exception 'ALREADY_PROVISIONED: الحساب تابع لشركة بالفعل — مستخدم واحد = شركة واحدة'
      using errcode = '23505';
  end if;

  if exists (select 1 from public.platform_admins pa where pa.user_id = _uid and pa.is_active) then
    raise exception 'PLATFORM_ADMIN_IS_NOT_A_TENANT: مالك المنصة مش عضو في شركة' using errcode = '42501';
  end if;

  -- دعوة معلّقة على نفس البريد: الإنشاء بيتقفل. ده مش تحسين — ده اللي بيمنع
  -- إن الدعوة تموت. لو المستخدم عمل شركته الأولى، الفهرس الفريد وحارس العضوية
  -- بيمنعوا `redeem_invite` بعد كده، فالدعوة اللي اتعملتله بتبقى مستحيلة.
  -- (بيتنفّذ dynamic لأن `invites` جاي من H04؛ قاعدة من غير H04 مش هتقع هنا.)
  if to_regclass('public.invites') is not null then
    declare
      _has_invite boolean;
    begin
      execute $q$
        select exists (
          select 1 from public.invites i
           where i.accepted_at is null
             and i.revoked_at is null
             and i.expires_at > now()
             and lower(btrim(i.email)) = (select lower(btrim(u.email)) from auth.users u where u.id = $1)
        )$q$
        into _has_invite using _uid;

      if coalesce(_has_invite, false) then
        raise exception 'PENDING_INVITE: على بريدك دعوة معلّقة لشركة — افتح رابط الدعوة للانضمام، مش إنشاء شركة جديدة.'
          using errcode = '42501';
      end if;
    end;
  end if;

  if _trial_days is null or _trial_days < 0 or _trial_days > 90 then
    raise exception 'INVALID_TRIAL_DAYS' using errcode = '22023';
  end if;

  -- slug: من الاسم لو لاتيني، وإلا من معرّف عشوائي — الاسم العربي مش بيطلّع slug
  _slug_in := lower(regexp_replace(coalesce(nullif(btrim(_slug), ''), _name), '[^a-zA-Z0-9]+', '-', 'g'));
  _slug_in := btrim(_slug_in, '-');
  if length(_slug_in) < 3 then
    _slug_in := 'company-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  end if;
  _slug_out := _slug_in;
  while exists (select 1 from public.tenants t where t.slug = _slug_out) loop
    _slug_out := _slug_in || '-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 4);
  end loop;

  -- (أ) الشركة. التواريخ من أول لحظة: الشركة بتتولد وهي في التجربة، والحارس
  --     على جداول الشركة بيقرا الحالة من التواريخ دي.
  insert into public.tenants (name, slug, is_active, subscription_status, trial_ends_at)
  values (_name, _slug_out, true, 'trial', now() + make_interval(days => _trial_days))
  returning id into _tid;

  -- (ب) العضوية — الحارس بيثبّت is_default = true، والقيد بيمنع أي عضوية تانية
  insert into public.user_tenants (user_id, tenant_id, role, is_default)
  values (_uid, _tid, 'owner', true);

  -- (ج) البروفايل: handle_new_user عمل الصف؛ الاسم الكامل بيتملّى هنا لو اتبعت
  if _owner_full_name is not null and btrim(_owner_full_name) <> '' then
    update public.profiles
       set full_name = btrim(_owner_full_name),
           updated_at = now()
     where id = _uid;
  end if;

  -- (د) دور المالك
  insert into public.user_roles (user_id, role, tenant_id)
  values (_uid, 'admin', _tid);

  -- (هـ) الأدوار النظامية جوه الشركة: كل شركة محاسبها لوحده. الأدوار دي هي اللي
  --     مسار الدعوة (H04) بيلاقيها بـ is_system + base_role، وبدونها مش هيقدر
  --     يدعو حد بدور غير admin.
  for _i in 1 .. array_length(_sys_roles, 1) loop
    -- الفحص بالاسم مش بالدور الأساسي: «موظف مبيعات» و«مشاهد» الاتنين base_role =
    -- sales، ولو الفحص بالدور الأساسي التاني بيتخطى.
    if not exists (select 1 from public.custom_roles cr
                    where cr.tenant_id = _tid and cr.name = _sys_roles[_i][2]) then
      insert into public.custom_roles (name, tenant_id, is_system, is_active, base_role)
      values (_sys_roles[_i][2], _tid, true, true, _sys_roles[_i][1]::public.app_role);
      _roles := _roles + 1;
    end if;
  end loop;

  -- (هـ-٢) «مشاهد» بيبدأ بنفس القراءة اللي الدور ده عنده في الشركة الموجودة
  --       (20261204083000): قراءة على سبعة أقسام بس، وبلا أي كتابة.
  insert into public.role_section_permissions
    (role_id, section, tenant_id, can_view, can_create, can_edit, can_delete)
  select cr.id, v.section, _tid, true, false, false, false
    from public.custom_roles cr
    cross join (values ('dashboard'), ('customers'), ('quotations'), ('sales_orders'),
                       ('invoices'), ('products'), ('inventory')) as v(section)
   where cr.tenant_id = _tid and cr.name = 'مشاهد' and cr.base_role = 'sales'
     and not exists (select 1 from public.role_section_permissions rsp
                      where rsp.role_id = cr.id and rsp.section = v.section);

  -- (هـ-٣) «مشاهد» لازم يغطي خط أساس `sales` بالكامل — بعدّ ومقارنة، وفشل مش تحذير.
  --
  -- السبب: `custom_roles.base_role` بتاع «مشاهد» = 'sales' (مفيش `viewer` في
  -- `app_role`)، و`user_roles.role` لازم يطابقه عشان `guard_user_roles_custom_role`.
  -- و`user_permission_matrix` بتعرض `role_baseline` محسوبة من `ur.role` ده. فالنهاردة
  -- الصلاحيات الصريحة بتغطي خط الأساس، وبكره أي قسم يتضاف لخط أساس sales هيظهر
  -- لـ«مشاهد» بلا قرار من حد. الشرط ده بيحوّل التسرّب الصامت لفشل تجهيز مسمّى.
  declare
    _uncovered text;
  begin
    select string_agg(b.section, ', ' order by b.section) into _uncovered
      from public.role_section_baseline b
     where b.role = 'sales'
       and not exists (
         select 1
           from public.role_section_permissions rsp
           join public.custom_roles cr on cr.id = rsp.role_id
          where cr.tenant_id = _tid
            and cr.name = 'مشاهد'
            and rsp.section = b.section
            and rsp.can_view);

    if _uncovered is not null then
      raise exception 'VIEWER_BASELINE_UNCOVERED: «مشاهد» مش مغطي أقسام من خط أساس sales: % — التجهيز اتوقف عشان الصلاحية دي متتسرّبش صامتة.', _uncovered
        using errcode = '42501';
    end if;
  end;

  -- (و) دليل الحسابات: نفس الـ٢٧ حساب القياسي اللي بيزرعه 20260203063444،
  --     بس بـ tenant_id الشركة. (الحسابات المزروعة القديمة بـNULL مش بتتلمس.)
  insert into public.chart_of_accounts (tenant_id, code, name, name_en, account_type, normal_balance, description)
  values
    (_tid, '1000', 'الأصول', 'Assets', 'asset', 'debit', 'إجمالي الأصول'),
    (_tid, '1100', 'الأصول المتداولة', 'Current Assets', 'asset', 'debit', 'الأصول المتداولة'),
    (_tid, '1110', 'النقدية', 'Cash', 'asset', 'debit', 'النقدية في الصندوق'),
    (_tid, '1120', 'البنوك', 'Banks', 'asset', 'debit', 'الأرصدة البنكية'),
    (_tid, '1130', 'ذمم العملاء', 'Accounts Receivable', 'asset', 'debit', 'المستحقات من العملاء'),
    (_tid, '1140', 'المخزون', 'Inventory', 'asset', 'debit', 'المخزون السلعي'),
    (_tid, '1150', 'مصروفات مدفوعة مقدماً', 'Prepaid Expenses', 'asset', 'debit', 'مصروفات مدفوعة مقدماً'),
    (_tid, '2000', 'الخصوم', 'Liabilities', 'liability', 'credit', 'إجمالي الخصوم'),
    (_tid, '2100', 'الخصوم المتداولة', 'Current Liabilities', 'liability', 'credit', 'الخصوم المتداولة'),
    (_tid, '2110', 'ذمم الموردين', 'Accounts Payable', 'liability', 'credit', 'المستحقات للموردين'),
    (_tid, '2120', 'ضريبة القيمة المضافة', 'VAT Payable', 'liability', 'credit', 'ضريبة القيمة المضافة المستحقة'),
    (_tid, '2130', 'مصروفات مستحقة', 'Accrued Expenses', 'liability', 'credit', 'مصروفات مستحقة الدفع'),
    (_tid, '3000', 'حقوق الملكية', 'Equity', 'equity', 'credit', 'حقوق الملكية'),
    (_tid, '3100', 'رأس المال', 'Capital', 'equity', 'credit', 'رأس المال المدفوع'),
    (_tid, '3200', 'الأرباح المحتجزة', 'Retained Earnings', 'equity', 'credit', 'الأرباح المحتجزة'),
    (_tid, '4000', 'الإيرادات', 'Revenue', 'revenue', 'credit', 'إجمالي الإيرادات'),
    (_tid, '4100', 'إيرادات المبيعات', 'Sales Revenue', 'revenue', 'credit', 'إيرادات المبيعات'),
    (_tid, '4200', 'إيرادات الخدمات', 'Service Revenue', 'revenue', 'credit', 'إيرادات الخدمات'),
    (_tid, '4900', 'إيرادات أخرى', 'Other Revenue', 'revenue', 'credit', 'إيرادات متنوعة'),
    (_tid, '5000', 'المصروفات', 'Expenses', 'expense', 'debit', 'إجمالي المصروفات'),
    (_tid, '5100', 'تكلفة المبيعات', 'Cost of Sales', 'expense', 'debit', 'تكلفة البضاعة المباعة'),
    (_tid, '5200', 'مصروفات الرواتب', 'Salary Expenses', 'expense', 'debit', 'مصروفات الرواتب والأجور'),
    (_tid, '5300', 'مصروفات الإيجار', 'Rent Expenses', 'expense', 'debit', 'مصروفات الإيجار'),
    (_tid, '5400', 'مصروفات المرافق', 'Utilities Expenses', 'expense', 'debit', 'مصروفات الكهرباء والماء'),
    (_tid, '5500', 'مصروفات النقل', 'Transportation Expenses', 'expense', 'debit', 'مصروفات النقل والشحن'),
    (_tid, '5600', 'مصروفات التسويق', 'Marketing Expenses', 'expense', 'debit', 'مصروفات الإعلان والتسويق'),
    (_tid, '5900', 'مصروفات أخرى', 'Other Expenses', 'expense', 'debit', 'مصروفات متنوعة');
  get diagnostics _n = row_count;
  _acc := _n;

  update public.chart_of_accounts c set parent_id = p.id
    from public.chart_of_accounts p
   where c.tenant_id = _tid and p.tenant_id = _tid
     and ((c.code = '1100' and p.code = '1000')
       or (c.code in ('1110','1120','1130','1140','1150') and p.code = '1100')
       or (c.code = '2100' and p.code = '2000')
       or (c.code in ('2110','2120','2130') and p.code = '2100')
       or (c.code in ('3100','3200') and p.code = '3000')
       or (c.code in ('4100','4200','4900') and p.code = '4000')
       or (c.code in ('5100','5200','5300','5400','5500','5600','5900') and p.code = '5000'));

  -- (ز) حسابات الترحيل: نفس تعريفات ensure_logistics_posting_accounts و
  --     ensure_credit_note_posting_accounts، مكتوبة هنا بشكل مباشر.
  --     ليه مش بنناديهم؟ لأنهم بيقروا auth.uid() من الجلسة (فمش قابلين للنداء من
  --     مسار بياخد الهوية كوسيط)، وبيرجّعوا {success:false} بدل ما يرفعوا استثناء —
  --     يعني فشلهم كان هيعدّي التجهيز بشركة من غير خريطة ترحيل. هنا الفشل بيرفع.
  insert into public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
  select _tid, v.code, v.name, v.atype::public.account_type, v.nbal::public.balance_type, true
    from (values
      ('1.1.4', 'المخزون',                   'asset',     'debit'),
      ('1.1.6', 'ضريبة قيمة مضافة (مدخلات)', 'asset',     'debit'),
      ('2.1.5', 'بضاعة في الطريق (وسيط)',    'liability', 'credit'),
      ('4.2.2', 'خصم المشتريات المكتسب',     'revenue',   'credit')
    ) as v(code, name, atype, nbal)
   where not exists (select 1 from public.chart_of_accounts c
                      where c.tenant_id = _tid and c.code = v.code);

  -- مرتجعات المبيعات: الحساب 4100 الموجود في الدليل القياسي هو «إيرادات المبيعات»،
  -- ودالة ensure_credit_note_posting_accounts الحالية بتستخدمه هو نفسه لـSALES_RETURNS.
  -- الحزمة بتكرر نفس السلوك بدل ما تخترع حساب عكسي جديد — ده قرار محاسبي مش قرار حزمة.
  insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
  select _tid, m.pkey, c.id, m.descr
    from (values
      ('INVENTORY',         '1.1.4', 'المخزون'),
      ('VAT_RECEIVABLE',    '1.1.6', 'ضريبة قيمة مضافة (مدخلات)'),
      ('GR_IR_CLEARING',    '2.1.5', 'بضاعة في الطريق (وسيط)'),
      ('PURCHASE_DISCOUNT', '4.2.2', 'خصم المشتريات المكتسب'),
      ('SALES_RETURNS',     '4100',  'مرتجعات المبيعات')
    ) as m(pkey, code, descr)
    join public.chart_of_accounts c on c.tenant_id = _tid and c.code = m.code
  on conflict (tenant_id, posting_key) do nothing;

  select count(*) into _n from public.posting_account_map m where m.tenant_id = _tid;
  if _n < 5 then
    raise exception 'PROVISION FAILED: خريطة الترحيل % مفتاح بس — متوقع ٥', _n;
  end if;

  -- (ح) الفترة المحاسبية: تريجر 20261216120000 بيزرع 2027 و2028 لحظة إنشاء الشركة.
  --     اللي ناقص هو سنة التسجيل نفسها (شركة بتتسجل في ديسمبر ٢٠٢٦ محتاجة ٢٠٢٦
  --     عشان تقدر ترحّل أول قيد قبل يناير). بنفتحها لو مش مغطاة.
  _yr := extract(year from (now() at time zone 'Africa/Cairo'))::int;
  if not exists (
       select 1 from public.fiscal_periods fp
        where fp.tenant_id = _tid
          and fp.start_date <= make_date(_yr, 1, 1)
          and fp.end_date   >= make_date(_yr, 12, 31)
     ) then
    insert into public.fiscal_periods (tenant_id, name, start_date, end_date, is_closed)
    values (_tid, 'السنة المالية ' || _yr::text, make_date(_yr, 1, 1), make_date(_yr, 12, 31), false);
  end if;

  -- (ط) إعدادات الشركة
  insert into public.company_settings (tenant_id, company_name, currency)
  values (_tid, _name, 'EGP')
  on conflict do nothing;

  -- -------------------------------------------------------------------
  -- بيانات تجريبية — عشان أول شاشة تبان شغالة، مش فاضية.
  -- نفس معاملة التجهيز: لو أي خطوة فشلت، الشركة كلها بترجع.
  -- فاتورة **مسودة**: approval_status='draft' ⇒ trg_require_invoice_journal
  -- بيفرض القيد على 'approved' بس، فالبيانات التجريبية ما بتدخلش محاسبة ولا
  -- اعتماد ولا حراسه. والرقم 'DEMO-…' مش من شكل INV-… فمش بياخد رقم من
  -- الترقيم الحقيقي (assign_doc_number بيتدخّل على الأشكال المولّدة بس).
  -- -------------------------------------------------------------------
  insert into public.customers (tenant_id, name)
  values (_tid, 'عميل تجريبي')
  returning id into _demo_cust;
  insert into private.demo_seed (tenant_id, table_name, row_id)
  values (_tid, 'customers', _demo_cust);

  insert into public.products (tenant_id, name, selling_price)
  values (_tid, 'منتج تجريبي', 100)
  returning id into _demo_prod;
  insert into private.demo_seed (tenant_id, table_name, row_id)
  values (_tid, 'products', _demo_prod);

  insert into public.invoices
    (tenant_id, customer_id, invoice_number, status, approval_status,
     subtotal, discount_amount, tax_amount, total_amount, notes)
  values
    (_tid, _demo_cust, 'DEMO-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8)),
     'pending', 'draft', 100, 0, 0, 100, 'فاتورة تجريبية — مش محاسبة ولا ترحيل')
  returning id into _demo_inv;

  insert into public.invoice_items (tenant_id, invoice_id, product_id, quantity, unit_price, total_price)
  values (_tid, _demo_inv, _demo_prod, 1, 100, 100);

  insert into private.demo_seed (tenant_id, table_name, row_id)
  values (_tid, 'invoices', _demo_inv);

  _state := public.tenant_subscription_state(_tid);

  -- التجهيز خلص: التوكن بيتشال، والحارس بيرجع يشتغل عادي على الجلسة دي.
  delete from private.provisioning_token where pid = pg_backend_pid();

  return jsonb_build_object(
    'tenant_id',        _tid,
    'slug',             _slug_out,
    'company_name',     _name,
    'owner_user_id',    _uid,
    'subscription',     _state,
    'trial_ends_at',    (select t.trial_ends_at from public.tenants t where t.id = _tid),
    'accounts_created', _acc,
    'roles_created',    _roles,
    'periods',          (select count(*) from public.fiscal_periods fp where fp.tenant_id = _tid),
    'posting_keys',     (select count(*) from public.posting_account_map m where m.tenant_id = _tid),
    'demo_rows',        (select count(*) from private.demo_seed d where d.tenant_id = _tid)
  );
exception
  when others then
    -- لو التجهيز فشل والساعي مسك الخطأ وكمل، التوكن ما يفضلش معلّق في الجلسة.
    delete from private.provisioning_token where pid = pg_backend_pid();
    raise;
end
$fn$;

revoke all on function private.provision_tenant_core(uuid, text, text, text, int)
  from public, anon, authenticated, service_role;

-- الواجهة اللي التطبيق بيناديها: الهوية من الجلسة، مش من العميل.
create or replace function public.provision_tenant(
  _company_name    text,
  _owner_full_name text default null,
  _slug            text default null,
  _trial_days      int  default 14
) returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
begin
  if auth.uid() is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501';
  end if;
  return private.provision_tenant_core(auth.uid(), _company_name, _owner_full_name, _slug, _trial_days);
end
$fn$;

revoke all on function public.provision_tenant(text, text, text, int) from public, anon;
grant execute on function public.provision_tenant(text, text, text, int) to authenticated;

comment on function public.provision_tenant(text, text, text, int) is
  'H01: تجهيز شركة جديدة ذرّيًا — الشركة + المالك + الفترة + دليل الحسابات + الأدوار + الاشتراك.';

-- ---------------------------------------------------------------------
-- 6) مالك المنصة: دور برّه الشركات، مش عضو في أي واحدة.
--    الجدول platform_admins موجود من 20260207003356 وis_platform_admin() موجودة.
--    الناقص هو الضمانة: مفيش مسار يخلي مالك المنصة عضو شركة، أو عضو شركة مالك منصة.
-- ---------------------------------------------------------------------
create or replace function public.guard_platform_admin_not_member()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _t uuid;
begin
  -- الاستثناء مقصور على تعطيل نفس المستخدم. تعديل `user_id` مع `is_active=false`
  -- كان بيعدّي: صف معطّل يتوجّه لأي مستخدم، وبعدها تفعيله بيعدّي الفحص لو
  -- المستخدم مش عضو شركة — يعني مالك منصة من غير أي تدقيق.
  if TG_OP = 'UPDATE' and NEW.is_active is not true
     and NEW.user_id is not distinct from OLD.user_id then
    return NEW;
  end if;
  select ut.tenant_id into _t from public.user_tenants ut where ut.user_id = NEW.user_id limit 1;
  if _t is not null then
    raise exception 'PLATFORM_ADMIN_IS_A_TENANT_MEMBER: المستخدم % عضو في شركة % — مالك المنصة برّه الشركات',
      NEW.user_id, _t
      using errcode = '42501';
  end if;
  return NEW;
end
$fn$;

revoke all on function public.guard_platform_admin_not_member() from public, anon, authenticated;

drop trigger if exists trg_platform_admin_not_member on public.platform_admins;
create trigger trg_platform_admin_not_member
  before insert or update of user_id, is_active on public.platform_admins
  for each row execute function public.guard_platform_admin_not_member();

-- لوحة المنصة: صف واحد لكل شركة بحالتها الفعلية — بديل get_all_tenants_admin
-- اللي بيرجّع tier بس ومش عارف التجربة ولا القراءة فقط.
create or replace function public.platform_tenants_overview()
returns table (
  id uuid, name text, slug text, is_active boolean,
  subscription_status text, effective_state text,
  trial_ends_at timestamptz, paid_until timestamptz,
  user_count bigint, created_at timestamptz
)
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
begin
  if not public.is_platform_admin() then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  return query
  select t.id, t.name, t.slug, coalesce(t.is_active, true),
         t.subscription_status, public.tenant_subscription_state(t.id),
         t.trial_ends_at, t.paid_until,
         (select count(*) from public.user_tenants ut where ut.tenant_id = t.id),
         t.created_at
    from public.tenants t
   order by t.created_at desc;
end
$fn$;

revoke all on function public.platform_tenants_overview() from public, anon;
grant execute on function public.platform_tenants_overview() to authenticated;

-- الاشتراك بيتسجّل جوه النظام (بوابة الدفع مؤجلة): مالك المنصة بيقول مدفوع لحد إمتى.
create or replace function public.platform_set_subscription(
  _tenant_id uuid,
  _status    text,
  _paid_until timestamptz default null,
  _note      text default null
) returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _before text;
  _after  text;
begin
  if not public.is_platform_admin() then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;
  if _status not in ('trial', 'active', 'comp', 'read_only', 'suspended') then
    raise exception 'INVALID_STATUS: %', _status using errcode = '22023';
  end if;
  if not exists (select 1 from public.tenants t where t.id = _tenant_id) then
    raise exception 'TENANT_NOT_FOUND' using errcode = '22023';
  end if;

  _before := public.tenant_subscription_state(_tenant_id);

  update public.tenants
     set subscription_status = _status,
         paid_until = case when _status = 'active' then coalesce(_paid_until, paid_until) else paid_until end,
         is_active  = case when _status = 'suspended' then false else true end,
         suspended_at = case when _status = 'suspended' then now() else null end,
         updated_at = now()
   where id = _tenant_id;

  _after := public.tenant_subscription_state(_tenant_id);

  insert into public.platform_audit_logs (admin_id, action, target_type, target_id, details)
  values (auth.uid(), 'set_subscription', 'tenant', _tenant_id::text,
          jsonb_build_object('status', _status, 'paid_until', _paid_until,
                             'before', _before, 'after', _after, 'note', _note));

  return jsonb_build_object('tenant_id', _tenant_id, 'before', _before, 'after', _after);
end
$fn$;

revoke all on function public.platform_set_subscription(uuid, text, timestamptz, text) from public, anon;
grant execute on function public.platform_set_subscription(uuid, text, timestamptz, text) to authenticated;

-- منح وسحب دور المنصة. أول مالك منصة بيتزرع بـ SQL بيد مالك القاعدة
-- (insert مباشر في platform_admins)، لأن مفيش مالك منصة لسه يمنح نفسه.
create or replace function public.platform_grant_admin(
  _user_id uuid,
  _role    text default 'super_admin'
) returns boolean
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
begin
  if not exists (select 1 from public.platform_admins pa
                  where pa.user_id = auth.uid() and pa.is_active and pa.role = 'super_admin') then
    raise exception 'Access denied: super_admin only' using errcode = '42501';
  end if;
  if _role not in ('super_admin', 'support', 'billing') then
    raise exception 'INVALID_ROLE' using errcode = '22023';
  end if;
  if exists (select 1 from public.user_tenants ut where ut.user_id = _user_id) then
    raise exception 'PLATFORM_ADMIN_IS_A_TENANT_MEMBER' using errcode = '42501';
  end if;

  insert into public.platform_admins (user_id, role, is_active, created_by)
  values (_user_id, _role, true, auth.uid())
  on conflict (user_id) do update
    set role = excluded.role, is_active = true, updated_at = now();

  insert into public.platform_audit_logs (admin_id, action, target_type, target_id, details)
  values (auth.uid(), 'grant_platform_admin', 'user', _user_id::text,
          jsonb_build_object('role', _role));

  return true;
end
$fn$;

revoke all on function public.platform_grant_admin(uuid, text) from public, anon;
grant execute on function public.platform_grant_admin(uuid, text) to authenticated;

create or replace function public.platform_revoke_admin(_user_id uuid)
returns boolean
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
begin
  if not exists (select 1 from public.platform_admins pa
                  where pa.user_id = auth.uid() and pa.is_active and pa.role = 'super_admin') then
    raise exception 'Access denied: super_admin only' using errcode = '42501';
  end if;
  if _user_id = auth.uid() then
    raise exception 'CANNOT_REVOKE_SELF' using errcode = '22023';
  end if;

  update public.platform_admins
     set is_active = false, updated_at = now()
   where user_id = _user_id;

  insert into public.platform_audit_logs (admin_id, action, target_type, target_id, details)
  values (auth.uid(), 'revoke_platform_admin', 'user', _user_id::text, '{}'::jsonb);

  return true;
end
$fn$;

revoke all on function public.platform_revoke_admin(uuid) from public, anon;
grant execute on function public.platform_revoke_admin(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 7) فحوص ذاتية: الحزمة بتقيس نفسها. أي فشل هنا = استثناء = تراجع كامل.
-- ---------------------------------------------------------------------
do $chk$
declare
  _idx int;
  _trg int;
  _wtrg int;
  _unguarded text;
  _no_trunc text;
begin
  -- الفحص على التعريف مش على الاسم: فهرس بالاسم ده بتعريف تاني بيمر من عدّ الاسم.
  select count(*) into _idx from pg_index i
    join pg_class c on c.oid = i.indexrelid
   where c.relname = 'ux_user_tenants_one_per_user'
     and c.relnamespace = 'public'::regnamespace
     and i.indisunique
     and i.indnatts = 1
     and (select attname from pg_attribute a where a.attrelid = c.oid and a.attnum = 1) = 'user_id';
  if _idx <> 1 then
    raise exception 'CHECK FAILED: قيد العضوية الواحدة مش موجود بتعريفه الصح (فريد على user_id)';
  end if;

  select count(*) into _trg from pg_trigger
   where tgname = 'trg_user_tenants_single_company'
     and tgrelid = 'public.user_tenants'::regclass;
  if _trg <> 1 then
    raise exception 'CHECK FAILED: حارس العضوية مش مربوط';
  end if;

  select count(*) into _wtrg from pg_trigger
   where tgname = 'trg_tenant_write_guard' and not tgisinternal;

  -- فحص التغطية لكل جدول، مش عدد إجمالي: أي جدول شركة في public مالوش حارس
  -- بيمنع الترحيل. الجداول اللي بتتضاف بعد الحزمة هي اللي الفحص ده بيحميها من
  -- نفسها — الجدول الجديد بـtenant_id من غير حارس = ثقب صامت في القراءة فقط.
  select string_agg(c.relname, ', ' order by c.relname) into _unguarded
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    join pg_attribute a on a.attrelid = c.oid
   where n.nspname = 'public' and c.relkind = 'r'
     and a.attname = 'tenant_id' and not a.attisdropped and a.attnum > 0
     and not exists (select 1 from private.tenant_guard_exempt e where e.table_name = c.relname)
     and not exists (select 1 from pg_trigger t
                      where t.tgrelid = c.oid and t.tgname = 'trg_tenant_write_guard'
                        and not t.tgisinternal);

  if _unguarded is not null then
    raise exception 'CHECK FAILED: جداول شركة من غير حارس كتابة: % — الترحيل متوقف', _unguarded;
  end if;

  -- والحارس لازم يغطي TRUNCATE كمان (tgtype bit 32)، مش insert/update/delete بس
  select string_agg(c.relname, ', ' order by c.relname) into _no_trunc
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    join pg_trigger t on t.tgrelid = c.oid
   where n.nspname = 'public' and t.tgname = 'trg_tenant_write_guard' and not t.tgisinternal
     and (t.tgtype & 32) = 0;

  if _no_trunc is not null then
    raise exception 'CHECK FAILED: حارس الكتابة مش بيغطي TRUNCATE على: %', _no_trunc;
  end if;

  if _wtrg = 0 then
    raise exception 'CHECK FAILED: مفيش أي جدول شركة اتغطى';
  end if;

  raise notice 'CHECK OK: القيد + الحارسان + % تريجر كتابة', _wtrg;
end
$chk$;

-- 7ب) سلوكيًا: عضوية تانية لنفس المستخدم بترفض (داخل معاملة فرعية بتتراجع)
--     الفحص بيثبت **السبب** مش النتيجة: رفض بأي سبب تاني (عمود NOT NULL جديد، صلاحية،
--     قيد مختلف) مش دليل على قيد الشركة الواحدة — وبيوقف الحزمة بدل ما يعديها.
--     على قاعدة المنشورة الشركة الأولى هي a0000000-0000-0000-0000-000000000001 (شركة
--     قائمة). الفحص بيقرا منها للقراءة بس: مفيش أي تعديل أو مسح لصفوفها، وكل الإدراج
--     في معاملة فرعية بترجع. والتراجع نفسه مقيس بعدّادات قبل/بعد، مش نوتس.
do $probe1$
declare
  _uid  uuid;
  _t1   uuid;
  _t2   uuid;
  _t_before  int;
  _ut_before int;
  _t_after   int;
  _ut_after  int;
  _denied    text;
begin
  select count(*) into _t_before  from public.tenants;
  select count(*) into _ut_before from public.user_tenants;

  begin  -- ↓ المعاملة الفرعية: كل اللي بيتزرع جواها بيرجع في آخرها
    -- الفحص بيعمل بياناته بنفسه بدل ما يتخطى: قاعدة فاضية (بناء جديد) كانت
    -- بتخلّي الفحص ده «PROBE SKIPPED» ويمشي — يعني أهم قيد في الحزمة بلا دليل
    -- على بناء نظيف. كل اللي بيتزرع هنا بيرجع في آخر البلوك.
    select id into _t1 from public.tenants order by created_at nulls last limit 1;
    if _t1 is null then
      insert into public.tenants (name, slug)
      values ('__probe_first_company__', '__probe_first_company__')
      returning id into _t1;
    end if;

    select user_id into _uid from public.user_tenants where tenant_id = _t1 limit 1;
    if _uid is null then
      _uid := gen_random_uuid();
      begin
        insert into auth.users (id, instance_id, aud, role, email, email_confirmed_at,
                                raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
        values (_uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
                'h01-probe1-' || _uid::text || '@example.invalid', now(),
                '{"provider":"email","providers":["email"]}'::jsonb, '{}'::jsonb, now(), now());
      exception
        when insufficient_privilege then
          raise exception 'PROBE FAILED: مقدرتش أزرع مستخدم صناعي للفحص ٧ب — صلاحية ناقصة على auth.users (%).', sqlerrm;
      end;
      insert into public.user_tenants (user_id, tenant_id, role, is_default)
      values (_uid, _t1, 'member', true);
    end if;

    begin
      insert into public.tenants (name, slug) values ('__probe_second_company__', '__probe_second_company__')
      returning id into _t2;
      insert into public.user_tenants (user_id, tenant_id, role, is_default)
      values (_uid, _t2, 'member', false);
      _denied := null;
    exception
      when others then
        _denied := sqlstate || '|' || sqlerrm;
    end;

    -- تصنيف السبب: الحارس بيرمي 23505 برسالة ONE_COMPANY_PER_USER، والفهرس بيرمي
    -- 23505 بيسمّي نفسه. أي سبب تاني (NOT NULL، check، صلاحية) = القيد ما اتجربش.
    if _denied is null then
      raise exception 'PROBE FAILED: العضوية التانية عدّت — القيد مش متفرض.';
    elsif split_part(_denied, '|', 1) in ('23505', 'P0001')
      and split_part(_denied, '|', 2) like 'ONE_COMPANY_PER_USER%' then
      raise notice 'CHECK OK: العضوية التانية اترفضت من الحارس (SQLSTATE %) — %',
        split_part(_denied, '|', 1), split_part(split_part(_denied, '|', 2), E'\n', 1);
    elsif split_part(_denied, '|', 1) = '23505'
      and split_part(_denied, '|', 2) like '%ux_user_tenants_one_per_user%' then
      raise notice 'CHECK OK: العضوية التانية اترفضت من الفهرس الفريد — %',
        split_part(split_part(_denied, '|', 2), E'\n', 1);
    else
      raise exception 'PROBE FAILED: العضوية التانية اترفضت لسبب مش قيد الشركة الواحدة (SQLSTATE|رسالة = %) — القيد ما اتجربش.', _denied;
    end if;

    raise exception 'PROBE_ROLLBACK';
  exception
    when others then
      if sqlerrm <> 'PROBE_ROLLBACK' then
        raise;
      end if;
  end;

  -- قياس التراجع، مش شهادة عليه.
  select count(*) into _t_after  from public.tenants;
  select count(*) into _ut_after from public.user_tenants;
  if _t_after <> _t_before then
    raise exception 'PROBE FAILED: tenants مش رجع للعدد اللي كان (% ← %).', _t_before, _t_after;
  end if;
  if _ut_after <> _ut_before then
    raise exception 'PROBE FAILED: user_tenants مش رجع للعدد اللي كان (% ← %).', _ut_before, _ut_after;
  end if;
  raise notice 'PROBE ROLLED BACK (مقيس): tenants % = % · user_tenants % = %',
    _t_before, _t_after, _ut_before, _ut_after;
end
$probe1$;

-- 7ج) سلوكيًا: التجهيز الكامل على مستخدم صناعي، ثم تراجع
do $probe2$
declare
  _uid uuid := gen_random_uuid();
  _res jsonb;
  _acc int;
  _roles int;
  _per int;
  _map int;
  _made_global int := 0;
begin
  begin
    insert into auth.users (id, instance_id, aud, role, email, email_confirmed_at,
                            raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
    values (_uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
            'h01-probe-' || _uid::text || '@example.invalid', now(),
            '{"provider":"email","providers":["email"]}'::jsonb, '{}'::jsonb, now(), now());
  exception
    when insufficient_privilege then
      -- فحص بيتخطى = مفيش فحص. الحزمة مش بتنزل بلا دليل سلوكي على التجهيز.
      raise exception 'PROBE FAILED: مقدرتش أزرع مستخدم صناعي — صلاحية ناقصة على auth.users (%). التنفيذ لازم يكون بدور عنده DDL على auth.users.', sqlerrm;
  end;

  _res := private.provision_tenant_core(_uid, 'شركة فحص H01', 'فحص', null, 14);

  select count(*) into _acc from public.chart_of_accounts
   where tenant_id = (_res ->> 'tenant_id')::uuid;
  select count(*) into _roles from public.custom_roles
   where tenant_id = (_res ->> 'tenant_id')::uuid and is_system;
  select count(*) into _per from public.fiscal_periods
   where tenant_id = (_res ->> 'tenant_id')::uuid;
  select count(*) into _map from public.posting_account_map
   where tenant_id = (_res ->> 'tenant_id')::uuid;

  -- الدالة بتزرع ٣١ حساب (٢٧ قياسي + ٤). أرضية ٢٧ كانت بتعدّي لو الأربعة سقطوا.
  if _acc <> 31 then
    raise exception 'PROBE FAILED: دليل الحسابات فيه % حساب (المتوقع ٣١)', _acc;
  end if;
  if _roles < 6 then
    raise exception 'PROBE FAILED: % دور نظامي بس', _roles;
  end if;
  -- الحد الأدنى: سنة التسجيل مغطاة. فترات ٢٠٢٧/٢٠٢٨ بيزرعها تريجر
  -- 20261216120000 على مستوى القاعدة (بيمشي على أي شركة جديدة)، فمش شرط
  -- الحزمة دي — بس بنقول العدد الحقيقي في التقرير عشان أي نقص يبان.
  if _per < 1 then
    raise exception 'PROBE FAILED: صفر فترة محاسبية للشركة الجديدة';
  end if;
  if _map < 1 then
    raise exception 'PROBE FAILED: خريطة الترحيل فاضية';
  end if;
  if (_res ->> 'subscription') <> 'trial' then
    raise exception 'PROBE FAILED: الحالة % مش trial', _res ->> 'subscription';
  end if;

  -- دور عام (tenant_id NULL) بنفس الاسم: لازم ما يسبقش دور الشركة في الإسناد.
  -- الإدخال مشروط: الاختبار محتاج دورًا عامًا موجودًا، مش محتاج يدخّله. ميجريشن
  -- أقدم (20261204083000) بيزرعه، وفهرس الأدوار العامة ux_custom_roles_global_name
  -- فريد على (name) where tenant_id is null — فالإدخال الأعمى بيصطدم بـ23505 على
  -- قاعدة مبنية من الصفر. البلوك كله بيترجع في الآخر (PROBE_ROLLBACK)، فلو
  -- الدور موجود الاختبار بيشتغل عليه وما بيتغيّرش.
  insert into public.custom_roles (name, tenant_id, is_system, is_active, base_role)
  select 'مشاهد', null, false, true, 'sales'
   where not exists (select 1 from public.custom_roles
                      where tenant_id is null and name = 'مشاهد');
  -- هل الدور العام من عندنا ولا موجود من قبل؟ الفرق بيفرّق في تفسير أي اختلاف
  -- في base_role بعد كده.
  get diagnostics _made_global = row_count;

  declare
    _u2 uuid := gen_random_uuid();
    _picked uuid;
    _owner uuid;
  begin
    insert into auth.users (id, instance_id, aud, role, email, email_confirmed_at,
                            raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
    values (_u2, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
            'h01-probe-assign-' || _u2::text || '@example.invalid', now(),
            '{"provider":"email","providers":["email"]}'::jsonb, '{}'::jsonb, now(), now());

    _picked := public.assign_new_user_role(_u2, (_res ->> 'tenant_id')::uuid, false);
    select tenant_id into _owner from public.custom_roles where id = _picked;

    if _owner is distinct from (_res ->> 'tenant_id')::uuid then
      raise exception 'PROBE FAILED: الإسناد اختار الدور العام (%) بدل دور الشركة', _picked;
    end if;

    -- الاختبار لازم يقارن زي بزي. الإسناد ممكن يختار دور الشركة لسبب تاني خالص
    -- (base_role مختلف مثلاً) والاختبار يعدّي وهو مش بيثبت اللي عايزه. الاختبار
    -- اللي بيعدّي لسبب غلط أخطر من اختبار بيفشل.
    declare _g_id uuid; _g_base public.app_role; _t_base public.app_role;
    begin
      select id, base_role into _g_id, _g_base
        from public.custom_roles
       where tenant_id is null and name = 'مشاهد'
       limit 1;
      if _g_id is null then
        raise exception 'PROBE FAILED: مفيش دور عام «مشاهد» — الاختبار مش بيقارن حاجة';
      end if;
      if _picked = _g_id then
        raise exception 'PROBE FAILED: الإسناد اختار الدور العام «مشاهد» نفسه (%)', _picked;
      end if;
      select base_role into _t_base from public.custom_roles where id = _picked;
      -- سؤال صح، بس جوابه مش شرط تنفيذ. والفرق بين حالتين لازم يبان في الرسالة:
      --   متوقع: الدور العام من عندنا (زرعناه بـsales) — المقارنة متعادلة.
      --   مفاجأة: الدور العام موجود من قبل بـbase_role مختلف — المقارنة مش عادلة،
      --           والسبب مش الحزمة، والحزمة مش هتوقف عشانه.
      if _t_base is distinct from _g_base then
        if _made_global > 0 then
          raise notice 'PROBE NOTE (unexpected): زرعنا الدور العام بـsales بس base_role الفعلي % مقابل % للشركة — حاجة غيّرته', _g_base, _t_base;
        else
          raise notice 'PROBE NOTE (unexpected): الدور العام «مشاهد» موجود من قبل بـbase_role % مختلف عن % لدور الشركة — المقارنة مش عادلة، والفرق مش من الحزمة', _g_base, _t_base;
        end if;
      else
        raise notice 'PROBE NOTE (expected): base_role متساوي (%) — المقارنة عادلة، والدور العام %', _t_base,
          case when _made_global > 0 then 'من عندنا' else 'موجود من قبل' end;
      end if;
    end;
  end;

  raise notice 'CHECK OK: تجهيز كامل = % حساب · % دور · % فترة · % مفتاح ترحيل · % · الإسناد اختار دور الشركة',
    _acc, _roles, _per, _map, _res ->> 'subscription';

  raise exception 'PROBE_ROLLBACK';
exception
  when others then
    if sqlerrm = 'PROBE_ROLLBACK' then
      raise notice 'PROBE ROLLED BACK: شركة الفحص اتشالت';
    else
      raise;
    end if;
end
$probe2$;

-- 7د) الحالة مشتقة من التواريخ، مش من مهمة مجدولة
do $probe3$
declare
  _t uuid;
  _s text;
begin
  insert into public.tenants (name, slug, subscription_status, trial_ends_at)
  values ('__probe_state__', '__probe_state__', 'trial', now() - interval '1 day')
  returning id into _t;
  _s := public.tenant_subscription_state(_t);
  if _s <> 'read_only' then
    raise exception 'PROBE FAILED: تجربة منتهية طلعت %', _s;
  end if;

  update public.tenants set subscription_status = 'active', paid_until = now() - interval '1 day'
   where id = _t;
  _s := public.tenant_subscription_state(_t);
  if _s <> 'grace' then
    raise exception 'PROBE FAILED: فترة السماح طلعت %', _s;
  end if;
  if not public.tenant_is_writable(_t) then
    raise exception 'PROBE FAILED: فترة السماح مش قابلة للكتابة — الوعد بـ٧ أيام بيبقى ورق';
  end if;

  update public.tenants set paid_until = now() - interval '30 days' where id = _t;
  _s := public.tenant_subscription_state(_t);
  if _s <> 'read_only' then
    raise exception 'PROBE FAILED: بعد السماح طلعت %', _s;
  end if;
  if public.tenant_is_writable(_t) then
    raise exception 'PROBE FAILED: بعد السماح الكتابة لسه مسموحة';
  end if;

  raise exception 'PROBE_ROLLBACK';
exception
  when others then
    if sqlerrm = 'PROBE_ROLLBACK' then
      raise notice 'CHECK OK: trial منتهية = read_only · داخل السماح = grace · بعد السماح = read_only';
    else
      raise;
    end if;
end
$probe3$;

-- ---------------------------------------------------------------------
-- 8) تنبيه للمشغّل: الخطوة اللي مفيش حزمة تقدر تعملها بدل حد
-- ---------------------------------------------------------------------
do $note$
begin
  raise notice 'H01: مالك المنصة الأول بيتزرع بيد مالك القاعدة بالسطر المعلّق في آخر الملف — الحزمة مبتنفّذوش، ومبتخترعش هوية.';
end
$note$;

-- =====================================================================
-- الخطوة اللي الحزمة مش بتنفّذها: زرع أول مالك منصة.
--
-- الحزمة مبتعملش كده لوحدها لأن ده منح صلاحية على كل الشركات، ومينفعش ييجي
-- كأثر جانبي لميجريشن. اللي ينفّذ بيده، بعد الحزمة، وبمحض إرادته:
--
--   insert into public.platform_admins (user_id, role) values ('<PLATFORM_OWNER_USER_ID>', 'super_admin');
--
-- **مفيش uuid ثابت في الملف ده بقصد:** الملف بيتنفذ على كل قاعدة بتتثبت من
-- الريبو، وأي حساب مثبت جوّاه بيبقى حساب مالك منصة في كل نسخة. الهوية الحقيقية
-- موجودة في سجل التنفيذ عند مالك القاعدة وفي fixture سكربت القبول، مش هنا.
-- =====================================================================

-- آخر الملف: قفل المعاملة. أي raise فوق هنا بيرجّع الصفر.
commit;
