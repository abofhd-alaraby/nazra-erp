-- =====================================================================
-- SIGNUPCREATE / MULTICO — التسجيل بيعمل حساب، والشركة إجراء صريح، والمستخدم يملك أكتر من شركة
-- package id : SIGNUPCREATE-v2  (v1 كانت بتبني على نص الدالة من الريبو — ده كان غلط، واتشال)
-- built on   : القاعدة المنشورة على b5 (الدالة المركزية المقيسة: ٢٧+٦ حساب · ١٥ مفتاح · ٣ فترات)
--
-- ⚠ ليه v2: نص `provision_tenant_core` في الريبو بيزرع ٥ مفاتيح، والمنشورة بتزرع ١٥.
--   إعادة تعريف الدالة من نص الريبو كانت هتسقّط ١٠ مفاتيح بصمت على كل شركة جديدة.
--   فالحزمة دي **بتعدّل الدالة المقيسة في مكانها** (pg_get_functiondef + استبدال موضعي
--   بفحص لكل موضع)، وبتاخد نسخة احتياطية من النص الأصلي للتراجع.
--   أي موضع مش موجود = الحزمة تقف قبل ما تنفّذ أي حاجة.
--
-- القرار اللي بتبنيه (محمد، ٣٠ ديسمبر ٢٠٢٦):
--   • التسجيل = حساب بس. مفيش شركة بتتولد تلقائيًا.
--   • إنشاء شركة = public.create_company_for_user، بيتنادى في أول تجهيز وفي «إضافة شركة».
--   • المستخدم يقدر يملك أكتر من شركة، والحد مربوط بالخطة (بتتقرأ من صف الاشتراك).
--   • التبديل = تغيير الافتراضية، وget_current_tenant بتتبعها.
--   • شركة نص جاهزة أسوأ من فشل واضح.
--
-- اللي بتعمله:
--   ١) بتفك «مستخدم واحد = شركة واحدة» → «افتراضية واحدة لكل مستخدم».
--   ٢) بتستبدل حارس العضوية (ممنوع مالك منصة · افتراضية واحدة · ترتيب التحديد).
--   ٣) بتعدّل الدالة المركزية في مكانها: حد الخطة بدل «تابع لشركة» · أول شركة افتراضية ·
--      سطر سجل إنشاء · إرجاع الخطة والحد.
--   ٤) بتضيف فحص مفاتيح الترحيل بالاسم (١٥ مفتاح مقيس) بعد كل تجهيز: أي نقص = فشل صوت عالي.
--   ٥) بتضيف public.user_active_tenant (صف لكل مستخدم) وبتعيد تعريف get_current_tenant
--      تقرا منه وتتحقق من العضوية، وترجع لـis_default بس لو مفيش صف.
--      ليه مش current_setting ولا claim: الأول بيتوه مع الـpooler، والتاني معناه
--      إعادة إصدار توكن عند كل تبديل.
--   ٦) بتضيف الواجهة الصريحة وبتعيد تعريف switch_user_tenant (بيكتب user_active_tenant
--      وبيسجل التبديل).
--
-- مفيش begin/commit. التنفيذ بـ psql -1.
-- =====================================================================

do $pre$
declare
  _n int;
begin
  -- MULTICO: الحزمة مابتكتبش على إعدادات الجلسة اللي مش بتاعتها.
  -- الـclaims بتاعة اللي بيقيس، ولو الحزمة لمستها، أي قياس بعدها بيقرا هوية غلط.

  if to_regprocedure('private.provision_tenant_core(uuid,text,text,text,integer)') is null then
    raise exception 'SIGNUPCREATE ABORTED: private.provision_tenant_core مش موجودة. مفيش تغيير.';
  end if;
  if to_regclass('public.user_tenants') is null then
    raise exception 'SIGNUPCREATE ABORTED: public.user_tenants مش موجود. مفيش تغيير.';
  end if;

  select count(*) into _n from (
    select ut.user_id from public.user_tenants ut group by ut.user_id having count(*) > 1
  ) x;
  if _n > 0 then
    raise exception 'SIGNUPCREATE ABORTED: % مستخدم بأكتر من عضوية بالفعل — القيد مش متسق. مفيش تغيير.', _n;
  end if;

  raise notice 'SIGNUPCREATE preflight: الدالة المركزية موجودة، ومفيش مستخدم بأكتر من عضوية.';
end
$pre$;

-- ---------------------------------------------------------------------
-- ١) سياسة الحدود والسجل
-- ---------------------------------------------------------------------
create table if not exists private.company_limit_by_plan (
  plan_code     text primary key,
  max_companies integer not null,
  note          text,
  updated_at    timestamptz not null default now(),
  constraint company_limit_by_plan_ck check (max_companies between 1 and 50)
);

insert into private.company_limit_by_plan (plan_code, max_companies, note)
values ('trial', 1, 'تجربة: شركة واحدة'),
       ('active', 1, 'مدفوع: الحد الحقيقي بيتحدد مع الخطط'),
       ('comp', 1, 'مجاني إداري'),
       ('read_only', 1, 'قراءة فقط'),
       ('suspended', 1, 'موقوف')
on conflict (plan_code) do nothing;

create table if not exists private.company_limit_override (
  user_id       uuid primary key,
  max_companies integer not null,
  note          text,
  updated_at    timestamptz not null default now(),
  constraint company_limit_override_ck check (max_companies between 1 and 50)
);

create table if not exists private.company_creation_log (
  id            bigserial primary key,
  tenant_id     uuid not null,
  created_by    uuid not null,
  plan_code     text,
  company_limit integer,
  company_index integer,
  created_at    timestamptz not null default now()
);

create index if not exists ix_company_creation_log_created_by
  on private.company_creation_log (created_by, created_at desc);

create table if not exists private.tenant_switch_log (
  id         bigserial primary key,
  user_id    uuid not null,
  from_tenant uuid,
  to_tenant  uuid not null,
  at         timestamptz not null default now()
);

create index if not exists ix_tenant_switch_log_user on private.tenant_switch_log (user_id, at desc);

create table if not exists private.provision_tenant_core_backup (
  id       bigserial primary key,
  obj      text not null,
  def      text not null,
  saved_at timestamptz not null default now()
);
create index if not exists ix_signupcreate_backup_obj
  on private.provision_tenant_core_backup (obj, saved_at desc);

revoke all on private.company_limit_by_plan      from public, anon, authenticated;
revoke all on private.company_limit_override     from public, anon, authenticated;
revoke all on private.company_creation_log       from public, anon, authenticated;
revoke all on private.tenant_switch_log          from public, anon, authenticated;
revoke all on private.provision_tenant_core_backup from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- ٢) قراءة الخطة والحد
-- ---------------------------------------------------------------------
create or replace function private.company_plan_code(_uid uuid)
returns text language sql stable security definer set search_path = public, pg_temp as $fn$
  select coalesce(
    (select t.subscription_status
       from public.user_tenants ut join public.tenants t on t.id = ut.tenant_id
      where ut.user_id = _uid
      order by ut.is_default desc, ut.joined_at
      limit 1), 'trial');
$fn$;

create or replace function private.company_limit_for_user(_uid uuid)
returns integer language sql stable security definer set search_path = public, pg_temp as $fn$
  select coalesce(
    (select o.max_companies from private.company_limit_override o where o.user_id = _uid),
    (select l.max_companies from private.company_limit_by_plan l
      where l.plan_code = private.company_plan_code(_uid)), 1);
$fn$;

revoke all on function private.company_plan_code(uuid) from public, anon, authenticated;
revoke all on function private.company_limit_for_user(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- ٣) مفاتيح الترحيل: القائمة المقيسة (١٥) + فحص بالاسم بعد كل تجهيز
--    المقصود: أي حزمة تعدّل التجهيز وتنسى مفتاح، الفحص يمسكها بدل ما ترحّل صفر بصمت.
-- ---------------------------------------------------------------------
create or replace function private.canonical_posting_keys()
returns table (posting_key text)
language sql immutable as $fn$
  select unnest(array[
    'AP','AR','BANK','CASH','COGS','EXPENSE_DEFAULT','GR_IR','GR_IR_CLEARING',
    'INVENTORY','PURCHASE_DISCOUNT','REVENUE','SALES_DISCOUNT','SALES_RETURNS',
    'VAT_PAYABLE','VAT_RECEIVABLE'
  ]);
$fn$;

create or replace function private.verify_tenant_posting_keys(_tenant_id uuid)
returns text[] language sql stable security definer set search_path = public, pg_temp as $fn$
  select coalesce(array_agg(k.posting_key order by k.posting_key), array[]::text[])
    from private.canonical_posting_keys() k
   where not exists (select 1 from public.posting_account_map m
                      where m.tenant_id = _tenant_id and m.posting_key = k.posting_key);
$fn$;

revoke all on function private.canonical_posting_keys() from public, anon, authenticated;
revoke all on function private.verify_tenant_posting_keys(uuid) from public, anon, authenticated;

-- فحص المفاتيح بثلاث حالات: كامل · ناقص · الفحص نفسه اتعذر. رسالتين مختلفتين.
create or replace function private.verify_tenant_posting_keys_state(_tenant_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
declare
  _missing text[];
  _wrong   text[];
  _dup     text[];
  _mapped  int;
begin
  begin
    select coalesce(array_agg(k.posting_key order by k.posting_key), '{}')
      into _missing
      from private.canonical_posting_keys() k
     where not exists (select 1 from public.posting_account_map m
                        where m.tenant_id = _tenant_id and m.posting_key = k.posting_key);

    -- الربط الصح: الحساب موجود وتابع لنفس الشركة
    select coalesce(array_agg(m.posting_key order by m.posting_key), '{}')
      into _wrong
      from public.posting_account_map m
      left join public.chart_of_accounts a
             on a.id = m.account_id and a.tenant_id = m.tenant_id
     where m.tenant_id = _tenant_id
       and a.id is null;

    -- التفرد: مفتاح واحد لكل حساب
    select coalesce(array_agg(x.posting_key order by x.posting_key), '{}')
      into _dup
      from (select m.posting_key,
                   count(*) over (partition by m.account_id) as c
              from public.posting_account_map m
             where m.tenant_id = _tenant_id) x
     where x.c > 1;

    select count(*) into _mapped
      from public.posting_account_map m where m.tenant_id = _tenant_id;
  exception when others then
    return jsonb_build_object('status', 'check_failed',
                              'sqlstate', sqlstate,
                              'detail', sqlerrm,
                              'tenant_id', _tenant_id);
  end;

  return jsonb_build_object(
    'status', case when cardinality(_missing) > 0 then 'missing_keys'
                   when cardinality(_wrong) > 0 or cardinality(_dup) > 0 then 'wrong_mapping'
                   else 'ok' end,
    'tenant_id', _tenant_id,
    'mapped', _mapped,
    'missing', to_jsonb(_missing),
    'wrong', to_jsonb(_wrong),
    'duplicate_accounts', to_jsonb(_dup));
end
$fn$;

revoke all on function private.verify_tenant_posting_keys_state(uuid) from public, anon, authenticated;

create or replace function private.assert_tenant_posting_keys(_tenant_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
declare
  _st jsonb;
begin
  _st := private.verify_tenant_posting_keys_state(_tenant_id);

  if _st ->> 'status' = 'check_failed' then
    raise exception 'PROVISION_KEY_CHECK_FAILED: فحص المفاتيح نفسه اتعذر (%), مش إن المفاتيح ناقصة. الشركة % محتاجة مراجعة يدوية.',
      _st ->> 'detail', _tenant_id
      using errcode = '42501',
            hint = 'الفحص اتعذر — دي مشكلة في الفحص أو في القاعدة، مش مفتاح ناقص. متتعاملش معاها كأنها ناقصة.';
  end if;

  if _st ->> 'status' = 'missing_keys' then
    raise exception 'PROVISION_KEYS_MISSING: الشركة % ناقصة مفاتيح ترحيل: %. التجربة كلها اترجعت.',
      _tenant_id, array_to_string(
        array(select jsonb_array_elements_text(_st -> 'missing')), ', ')
      using errcode = '42501';
  end if;

  if _st ->> 'status' = 'wrong_mapping' then
    raise exception 'PROVISION_KEY_WRONG_MAPPING: مفاتيح الشركة % مربوطة غلط — حسابات مش موجودة أو مش تابعة للشركة: % · حسابات مكررة بين مفاتيح: %',
      _tenant_id,
      array_to_string(array(select jsonb_array_elements_text(_st -> 'wrong')), ', '),
      array_to_string(array(select jsonb_array_elements_text(_st -> 'duplicate_accounts')), ', ')
      using errcode = '42501';
  end if;

  return _st;
end
$fn$;

revoke all on function private.assert_tenant_posting_keys(uuid) from public, anon, authenticated;


comment on function private.verify_tenant_posting_keys(uuid) is
  'SIGNUPCREATE: بترجّع المفاتيح الناقصة من القائمة المقيسة. مصفوفة فاضية = كامل.';

-- نسخة احتياطية من الكائنات اللي بتتغيّر، عشان التراجع يرجّع النص المقيس بالظبط
do $bak$
begin
  insert into private.provision_tenant_core_backup (obj, def)
  select 'public.guard_user_tenants_single_company',
         pg_get_functiondef('public.guard_user_tenants_single_company()'::regprocedure);
  insert into private.provision_tenant_core_backup (obj, def)
  select 'public.switch_user_tenant',
         pg_get_functiondef('public.switch_user_tenant(uuid,uuid)'::regprocedure);
  insert into private.provision_tenant_core_backup (obj, def)
  select 'public.provision_tenant',
         pg_get_functiondef('public.provision_tenant(text,text,text,integer)'::regprocedure);
  insert into private.provision_tenant_core_backup (obj, def)
  select 'public.get_current_tenant',
         pg_get_functiondef('public.get_current_tenant()'::regprocedure);
  raise notice 'SIGNUPCREATE: نسخة احتياطية من ٣ كائنات قبل التغيير.';
end
$bak$;

-- ---------------------------------------------------------------------
-- ٤) فك «مستخدم واحد = شركة واحدة» → «افتراضية واحدة لكل مستخدم»
-- ---------------------------------------------------------------------
drop index if exists public.ux_user_tenants_one_per_user;

create unique index if not exists ux_user_tenants_one_default
  on public.user_tenants (user_id) where is_default;

comment on index public.ux_user_tenants_one_default is
  'SIGNUPCREATE: شركة افتراضية واحدة لكل مستخدم. العضوية المتعددة مسموحة، والتحديد واحد.';

create or replace function public.guard_user_tenants_single_company()
returns trigger language plpgsql security definer set search_path to 'public', 'pg_temp' as $fn$
declare
  _limit int;
  _owned int;
begin
  if TG_OP = 'DELETE' then
    -- لو الشركة النشطة اتمسحت، النشاط بيرجع للافتراضية.
    delete from public.user_active_tenant uat
     where uat.user_id = OLD.user_id and uat.tenant_id = OLD.tenant_id;
    delete from public.user_writable_tenant w
     where w.user_id = OLD.user_id and w.tenant_id = OLD.tenant_id;
    delete from private.tenant_write_activity a
     where a.user_id = OLD.user_id and a.tenant_id = OLD.tenant_id;
    -- المجموعة المجمّدة بتتحسب من جديد بالعضوية الجديدة
    delete from private.tenant_write_freeze f where f.user_id = OLD.user_id;
    return OLD;
  end if;

  if exists (select 1 from public.platform_admins pa
              where pa.user_id = NEW.user_id and pa.is_active) then
    raise exception 'PLATFORM_ADMIN_IS_NOT_A_TENANT: المستخدم % مالك منصة، ومينفعش يكون عضو في شركة', NEW.user_id
      using errcode = '42501';
  end if;

  if TG_OP = 'INSERT' then
    -- MULTICO: الحارس بقى فحص حد الخطة، مش «شركة واحدة».
    -- ومش بيفرض is_default على كل صف زي النسخة القديمة.
    _limit := private.company_limit_for_user(NEW.user_id);
    select count(*) into _owned from public.user_tenants ut where ut.user_id = NEW.user_id;
    if _owned >= _limit then
      raise exception 'COMPANY_LIMIT_REACHED: الحساب عنده % شركة، والخطة (%) بتسمح بـ%',
        _owned, private.company_plan_code(NEW.user_id), _limit
        using errcode = '42501',
              hint = 'زوّد حد الخطة أو ارفع الحد للحساب، مش تعديل في الكود.';
    end if;
  end if;

  return NEW;
end
$fn$;

revoke all on function public.guard_user_tenants_single_company() from public, anon, authenticated;

drop trigger if exists trg_user_tenants_single_company on public.user_tenants;
create trigger trg_user_tenants_single_company
  before insert or delete on public.user_tenants
  for each row execute function public.guard_user_tenants_single_company();

-- ---------------------------------------------------------------------
-- ٤-ب) الشركة النشطة: صف واحد لكل مستخدم. ده مصدر get_current_tenant.
-- ---------------------------------------------------------------------
create table if not exists public.user_active_tenant (
  user_id    uuid primary key,
  tenant_id  uuid not null,
  updated_at timestamptz not null default now()
);

alter table public.user_active_tenant enable row level security;
revoke all on public.user_active_tenant from anon, authenticated;
grant select on public.user_active_tenant to authenticated;

drop policy if exists user_active_tenant_self_read on public.user_active_tenant;
create policy user_active_tenant_self_read on public.user_active_tenant
  for select to authenticated using (user_id = auth.uid());

-- ---------------------------------------------------------------------
-- ٤-ج) مجموعة الشركات القابلة للكتابة — بتتجمّد لحظة الخفض
--     user_active_tenant تفضيل عرض (آخر شركة مستخدمة) — مش مرجع كتابة.
--     الترتيب بيتحسب مرة واحدة من سجل الكتابة، وبعد كده ثابت.
--     اللي بيغيّره: اختيار المستخدم الصريح، أو تغيّر حد الخطة.
-- ---------------------------------------------------------------------
create table if not exists public.user_writable_tenant (
  user_id   uuid not null,
  tenant_id uuid not null,
  chosen_at timestamptz not null default now(),
  primary key (user_id, tenant_id)
);

alter table public.user_writable_tenant enable row level security;
revoke all on public.user_writable_tenant from anon, authenticated;
grant select on public.user_writable_tenant to authenticated;

drop policy if exists user_writable_tenant_self_read on public.user_writable_tenant;
create policy user_writable_tenant_self_read on public.user_writable_tenant
  for select to authenticated using (user_id = auth.uid());

-- سجل الكتابة: مصدر الترتيب لحظة الخفض. بيتكتب من نقطة واحدة (require_current_tenant).
create table if not exists private.tenant_write_activity (
  user_id       uuid not null,
  tenant_id     uuid not null,
  last_write_at timestamptz not null default now(),
  primary key (user_id, tenant_id)
);
revoke all on private.tenant_write_activity from public, anon, authenticated;

-- المجموعة المجمّدة: بتتحسب مرة واحدة لكل (مستخدم، حد خطة).
create table if not exists private.tenant_write_freeze (
  user_id       uuid primary key,
  tenants       uuid[] not null,
  company_limit int not null,
  plan_code     text,
  frozen_at     timestamptz not null default now()
);
revoke all on private.tenant_write_freeze from public, anon, authenticated;

create table if not exists private.tenant_write_set_log (
  id            bigserial primary key,
  user_id       uuid not null,
  actor         uuid,
  action        text not null,   -- choose | freeze | unfreeze
  tenants       uuid[] not null,
  plan_code     text,
  company_limit int,
  at            timestamptz not null default now()
);
revoke all on private.tenant_write_set_log from public, anon, authenticated;

comment on table private.tenant_write_set_log is
  'MULTICO v4: كل تغيير في مجموعة الشركات القابلة للكتابة — مين، امتى، وأنهي شركات.';

-- الترتيب الحتمي: الافتراضية → الأحدث كتابةً → الأقدم عضوية → معرّف الشركة.
-- "الأحدث كتابةً" من سجل الكتابة، مش من آخر قراءة: قراءة في شركة مقفولة مابتزحزحش المجموعة.
create or replace function private.tenant_write_order(_uid uuid)
returns table (tenant_id uuid, ord int)
language sql
stable
security definer
set search_path = public, pg_temp
as $fn$
  select ut.tenant_id,
         row_number() over (
           order by ut.is_default desc,
                    coalesce(wa.last_write_at, '-infinity'::timestamptz) desc,
                    ut.joined_at asc,
                    ut.tenant_id asc
         )::int as ord
    from public.user_tenants ut
    left join private.tenant_write_activity wa
      on wa.user_id = ut.user_id and wa.tenant_id = ut.tenant_id
   where ut.user_id = _uid;
$fn$;

revoke all on function private.tenant_write_order(uuid) from public, anon, authenticated;

create or replace function private.tenant_write_set(_uid uuid)
returns table (tenant_id uuid, ord int)
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $fn$
declare
  _limit    int;
  _plan     text;
  _frz      private.tenant_write_freeze%rowtype;
  _chosen   uuid[];
  _computed uuid[];
  _members  int;
begin
  _limit := private.company_limit_for_user(_uid);
  _plan  := private.company_plan_code(_uid);
  select count(*) into _members from public.user_tenants ut where ut.user_id = _uid;

  -- (١) اختيار المستخدم الصريح بيغلب، ومحدود بحد الخطة.
  select array_agg(t.tid order by t.ord)
    into _chosen
    from (select w.tenant_id as tid,
                 row_number() over (order by w.chosen_at, w.tenant_id)::int as ord
            from public.user_writable_tenant w
            join public.user_tenants ut
              on ut.user_id = w.user_id and ut.tenant_id = w.tenant_id
           where w.user_id = _uid) t
   where t.ord <= _limit;

  if _chosen is not null then
    return query select t.tid, t.ord::int
                   from unnest(_chosen) with ordinality as t(tid, ord);
    return;
  end if;

  -- (٢) مجموعة مجمّدة بنفس حد الخطة الحالي: هي هي، مهما حصل من قراءة.
  select * into _frz from private.tenant_write_freeze f where f.user_id = _uid;
  if found
     and _frz.company_limit = _limit
     and cardinality(_frz.tenants) = least(_limit, _members) then
    return query select t.tid, t.ord::int
                   from unnest(_frz.tenants) with ordinality as t(tid, ord);
    return;
  end if;

  -- (٣) أول مرة، أو حد الخطة اتغيّر: احسب مرة واحدة من سجل الكتابة، وجمّد.
  select array_agg(o.tenant_id order by o.ord) into _computed
    from private.tenant_write_order(_uid) o
   where o.ord <= _limit;

  _computed := coalesce(_computed, '{}'::uuid[]);

  insert into private.tenant_write_freeze (user_id, tenants, company_limit, plan_code, frozen_at)
  values (_uid, _computed, _limit, _plan, now())
  on conflict (user_id) do update
    set tenants = excluded.tenants,
        company_limit = excluded.company_limit,
        plan_code = excluded.plan_code,
        frozen_at = excluded.frozen_at;

  insert into private.tenant_write_set_log (user_id, actor, action, tenants, plan_code, company_limit)
  values (_uid, null, case when _frz.user_id is null then 'freeze' else 'refreeze' end,
          _computed, _plan, _limit);

  return query select t.tid, t.ord::int
                 from unnest(_computed) with ordinality as t(tid, ord);
end
$fn$;

revoke all on function private.tenant_write_set(uuid) from public, anon, authenticated;

create or replace function public.current_tenant_writable(_tenant_id uuid)
returns boolean
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $fn$
begin
  if auth.uid() is null or _tenant_id is null then
    return false;
  end if;
  return exists (select 1 from private.tenant_write_set(auth.uid()) s
                  where s.tenant_id = _tenant_id);
end
$fn$;

revoke all on function public.current_tenant_writable(uuid) from public, anon;
grant execute on function public.current_tenant_writable(uuid) to authenticated;

comment on function public.current_tenant_writable(uuid) is
  'MULTICO v4: هل الشركة قابلة للكتابة للحساب تحت حد الخطة. القراءة والتصدير مش محتاجينها.';

-- الصلاحية على نفس الشركة: مالك الشركة بيمرّ، وغيره حسب دوره.
create or replace function private.role_can(_uid uuid, _tenant_id uuid, _permission text)
returns boolean
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
declare
  _member_role text;
  _ok boolean;
begin
  if _permission is null then
    return true;
  end if;

  select ut.role into _member_role
    from public.user_tenants ut
   where ut.user_id = _uid and ut.tenant_id = _tenant_id;

  if _member_role is null then
    return false;
  end if;
  if lower(_member_role) in ('owner','admin') then
    return true;
  end if;

  _ok := case lower(_permission)
           when 'journal.write'   then public.has_role(_uid,'accountant') or public.has_role(_uid,'admin')
           when 'invoice.write'   then public.has_role(_uid,'accountant') or public.has_role(_uid,'admin') or public.has_role(_uid,'sales')
           when 'inventory.write' then public.has_role(_uid,'warehouse') or public.has_role(_uid,'admin')
           when 'expense.approve' then public.has_role(_uid,'accountant') or public.has_role(_uid,'admin')
           when 'company.admin'   then public.has_role(_uid,'admin')
           when 'hr.write'        then public.has_role(_uid,'hr') or public.has_role(_uid,'admin')
         end;

  if _ok is null then
    raise exception 'UNKNOWN_PERMISSION: % مش معروفة في private.role_can', _permission
      using errcode = '42501',
            hint = 'الصلاحيات بتتضاف في role_can، مش بتتخطى في المسار.';
  end if;

  return _ok;
end
$fn$;

revoke all on function private.role_can(uuid, uuid, text) from public, anon, authenticated;

-- اختيار المستخدم الصريح لمجموعة الشركات القابلة للكتابة
create or replace function public.set_writable_tenants(_tenant_ids uuid[])
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  _uid   uuid := auth.uid();
  _limit int;
  _bad   uuid;
begin
  if _uid is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501';
  end if;

  _limit := private.company_limit_for_user(_uid);

  if coalesce(cardinality(_tenant_ids), 0) > _limit then
    raise exception 'COMPANY_LIMIT_REACHED: الخطة (%) بتسمح بـ% شركة قابلة للكتابة، واخترت %',
      private.company_plan_code(_uid), _limit, cardinality(_tenant_ids)
      using errcode = '42501';
  end if;

  select t.tid into _bad
    from unnest(coalesce(_tenant_ids, '{}'::uuid[])) as t(tid)
   where not exists (select 1 from public.user_tenants ut
                      where ut.user_id = _uid and ut.tenant_id = t.tid)
   limit 1;
  if _bad is not null then
    raise exception 'NOT_A_MEMBER_OF_TENANT: الشركة % مش من عضوياتك', _bad using errcode = '42501';
  end if;

  delete from public.user_writable_tenant w where w.user_id = _uid;
  insert into public.user_writable_tenant (user_id, tenant_id)
  select _uid, t.tid from unnest(coalesce(_tenant_ids, '{}'::uuid[])) as t(tid);

  insert into private.tenant_write_set_log (user_id, actor, action, tenants, plan_code, company_limit)
  values (_uid, _uid, 'choose', coalesce(_tenant_ids, '{}'::uuid[]),
          private.company_plan_code(_uid), _limit);

  return jsonb_build_object('chosen', coalesce(cardinality(_tenant_ids),0),
                            'company_limit', _limit,
                            'plan_code', private.company_plan_code(_uid));
end
$fn$;

revoke all on function public.set_writable_tenants(uuid[]) from public, anon;
grant execute on function public.set_writable_tenants(uuid[]) to authenticated;

-- ---------------------------------------------------------------------
-- ٤-أ-٠) قراءة الهيدر بأمان: الفاضي والمسافات والـJSON الغلط كلهم «غايب»
--        current_setting('request.headers')::json بترمي 22P02 على سلسلة فاضية،
--        والحالة دي عادية عند الـpooler والـcron وpsql وكل edge function بلا هيدرز.
-- ---------------------------------------------------------------------
create or replace function private.request_header(_name text)
returns text
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
declare
  _raw text;
begin
  _raw := btrim(coalesce(current_setting('request.headers', true), ''));
  if _raw = '' then
    return null;
  end if;
  begin
    return _raw::json ->> _name;
  exception when others then
    return null;   -- هيدرز مش JSON صحيح = مفيش هيدر، مش استثناء
  end;
end
$fn$;

revoke all on function private.request_header(text) from public, anon, authenticated;

create or replace function public.get_current_tenant()
returns uuid
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
declare
  _uid      uuid := auth.uid();
  _hdr      text;
  _explicit uuid;
  _t        uuid;
  _is_admin boolean;
begin
  if _uid is null then
    return null;
  end if;

  _hdr := nullif(btrim(coalesce(private.request_header('x-tenant-id'), '')), '');
  if _hdr is null then
    _hdr := nullif(btrim(coalesce(current_setting('app.tenant_id', true), '')), '');
  end if;

  -- (١) سياق صريح: بيتثبت، ومفيش رجوع للافتراضية لو غلط.
  if _hdr is not null then
    begin
      _explicit := _hdr::uuid;
    exception when invalid_text_representation then
      raise exception 'TENANT_CONTEXT_INVALID: % مش معرّف شركة صحيح', _hdr using errcode = '22023';
    end;

    _is_admin := exists (select 1 from public.platform_admins pa
                          where pa.user_id = _uid and pa.is_active);
    if _is_admin then
      return _explicit;
    end if;

    if not exists (select 1 from public.user_tenants ut
                    where ut.user_id = _uid and ut.tenant_id = _explicit) then
      raise exception 'NOT_A_MEMBER_OF_TENANT: الحساب مش عضو في الشركة % — مفيش رجوع للافتراضية', _explicit
        using errcode = '42501';
    end if;
    return _explicit;
  end if;

  -- (٢) بلا سياق: آخر شركة استخدمها، وإلا الافتراضية، وإلا الأقدم عضوية.
  select uat.tenant_id into _t
    from public.user_active_tenant uat
    join public.user_tenants ut on ut.user_id = uat.user_id and ut.tenant_id = uat.tenant_id
   where uat.user_id = _uid
   limit 1;
  if _t is not null then
    return _t;
  end if;

  select ut.tenant_id into _t
    from public.user_tenants ut
   where ut.user_id = _uid and ut.is_default
   limit 1;
  if _t is not null then
    return _t;
  end if;

  select ut.tenant_id into _t
    from public.user_tenants ut
   where ut.user_id = _uid
   order by ut.joined_at
   limit 1;
  return _t;
end
$fn$;

revoke all on function public.get_current_tenant() from public, anon;
grant execute on function public.get_current_tenant() to authenticated;

comment on function public.get_current_tenant() is
  'MULTICO v4 (قراءة): سياق صريح (x-tenant-id أو app.tenant_id) بشرط العضوية — وإلا آخر شركة مستخدمة ثم الافتراضية. مسار العرض بس.';

-- نقطة المنع الواحدة لكل كتابة: سياق صريح + عضوية + حد الخطة + الصلاحية.
create or replace function public.require_current_tenant(_permission text default null)
returns uuid
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $fn$
declare
  _uid   uuid := auth.uid();
  _hdr   text;
  _t     uuid;
  _limit int;
begin
  if _uid is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501';
  end if;

  _hdr := nullif(btrim(coalesce(private.request_header('x-tenant-id'), '')), '');
  if _hdr is null then
    _hdr := nullif(btrim(coalesce(current_setting('app.tenant_id', true), '')), '');
  end if;

  if _hdr is null then
    raise exception 'TENANT_CONTEXT_REQUIRED: مسار كتابة بلا سياق شركة صريح'
      using errcode = '42501',
            hint = 'مرّر x-tenant-id أو app.tenant_id. الكتابة مش بتستنتج الشركة من آخر استخدام.';
  end if;

  begin
    _t := _hdr::uuid;
  exception when invalid_text_representation then
    raise exception 'TENANT_CONTEXT_INVALID: % مش معرّف شركة صحيح', _hdr using errcode = '22023';
  end;

  if not exists (select 1 from public.user_tenants ut
                  where ut.user_id = _uid and ut.tenant_id = _t) then
    raise exception 'NOT_A_MEMBER_OF_TENANT: الحساب مش عضو في الشركة % — مفيش رجوع للافتراضية', _t
      using errcode = '42501';
  end if;

  if not public.current_tenant_writable(_t) then
    _limit := private.company_limit_for_user(_uid);
    raise exception 'TENANT_READ_ONLY_PLAN_LIMIT: الشركة % للقراءة والتصدير بس — الخطة (%) بتسمح بـ% شركة قابلة للكتابة والحساب عضو في أكثر',
      _t, private.company_plan_code(_uid), _limit
      using errcode = '42501',
            hint = 'للترقية: ارفع الخطة (بترجّع الكل للكتابة فورًا). أو اختار الشركات القابلة للكتابة من الإعدادات.';
  end if;

  if not private.role_can(_uid, _t, _permission) then
    raise exception 'PERMISSION_DENIED: صلاحيتك في الشركة % مش بتسمح بـ%', _t, coalesce(_permission, 'الكتابة')
      using errcode = '42501';
  end if;

  -- سجل الكتابة: مصدر ترتيب المجموعة لحظة الخفض. الكتابة بس، مش القراءة.
  insert into private.tenant_write_activity (user_id, tenant_id, last_write_at)
  values (_uid, _t, now())
  on conflict (user_id, tenant_id) do update set last_write_at = excluded.last_write_at;

  return _t;
end
$fn$;

revoke all on function public.require_current_tenant(text) from public, anon;
grant execute on function public.require_current_tenant(text) to authenticated;

comment on function public.require_current_tenant(text) is
  'MULTICO v4 (كتابة): سياق صريح + عضوية + حد الخطة + الصلاحية على نفس الشركة. بترمي أو ترجّع الشركة.';

-- ---------------------------------------------------------------------
-- ٤-ب) الحارس اللي بيفشل بصوت عالي على حساب دليل غايب
--      التجهيز مش بيمشي على دليل ناقص: الحساب الغايب بيفشل الشركة، مش بيتخطى
--      ويتحط مكانه حساب تاني. التحذير محدش بيقراه، والمرتجعات بتترحّل غلط سنين.
-- ---------------------------------------------------------------------
create or replace function private.require_posting_chart_account(
  _tid uuid, _company text, _code text)
returns uuid
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _id   uuid;
  _nm   text;
begin
  if _tid is null or _code is null or btrim(_code) = '' then
    raise exception 'PROVISION_FAILED_MISSING_CHART_ACCOUNT: tenant or code is null'
      using errcode = '23514', detail = 'tenant=' || coalesce(_tid::text,'?');
  end if;

  select c.id, c.name into _id, _nm
    from public.chart_of_accounts c
   where c.tenant_id = _tid and c.code = _code
   limit 1;

  if _id is null then
    raise exception 'PROVISION_FAILED_MISSING_CHART_ACCOUNT: الشركة «%» مفيهاش الحساب % في دليل الحسابات — التجهيز بيقف هنا، ومش بيتربط على حساب تاني بدلًا منه.',
      coalesce(nullif(btrim(_company), ''), '(بلا اسم)'), _code
      using errcode = '23514',
            hint = 'أضف الحساب للدليل القياسي، أو صلّح الدليل المخصص — مش تغيير الربط.',
            detail = 'tenant=' || _tid::text || ' code=' || _code;
  end if;

  return _id;
end
$fn$;

revoke all on function private.require_posting_chart_account(uuid, text, text) from public;
grant execute on function private.require_posting_chart_account(uuid, text, text) to authenticated, service_role;

do $ckreq$
declare _t text;
begin
  if to_regprocedure('private.require_posting_chart_account(uuid,text,text)') is null then
    raise exception 'MULTICO v4 CHECK: require_posting_chart_account was not created.';
  end if;
  select prosrc into _t from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'require_posting_chart_account';
  if length(_t) < 800 then
    raise exception 'MULTICO v4 CHECK: require_posting_chart_account prosrc is % characters, expected at least 800.', length(_t);
  end if;
end
$ckreq$;

-- ---------------------------------------------------------------------
-- ٥) الدالة المركزية: إعادة تعريف كاملة من نص b5 المقيس
--    قبل: 13773 · md5(prosrc) eece775e935fd07783b70639e8aacee1
--    بعد: 15241 · md5(prosrc) 6788d487d97d34b8d751ea7ceff21a5e
--    ثمانية مواضع، كل واحد مطابقة حرفية واحدة بالعدّ. مفيش مطابقة نمط.
--    والطول زاد، مش قل. و4120 مزروع في نفس بلوك where not exists.
-- ---------------------------------------------------------------------
insert into private.provision_tenant_core_backup (obj, def)
select 'private.provision_tenant_core',
       pg_get_functiondef('private.provision_tenant_core(uuid,text,text,text,integer)'::regprocedure)
where not exists (select 1 from private.provision_tenant_core_backup b
                   where b.obj = 'private.provision_tenant_core');

do $guard$
declare
  _cur text;
begin
  select prosrc into _cur from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'provision_tenant_core';
  if _cur is null then
    raise exception 'MULTICO v4: private.provision_tenant_core does not exist.';
  end if;
  if md5(_cur) = '6788d487d97d34b8d751ea7ceff21a5e' then
    raise notice 'MULTICO v4: provision_tenant_core is already the AFTER text.';
  elsif md5(_cur) <> 'eece775e935fd07783b70639e8aacee1' then
    raise exception 'MULTICO v4 TEXT MISMATCH: provision_tenant_core prosrc md5 is %, expected eece775e935fd07783b70639e8aacee1 (measured b5) or 6788d487d97d34b8d751ea7ceff21a5e (after). Nothing was applied.', md5(_cur);
  end if;
end
$guard$;

CREATE OR REPLACE FUNCTION private.provision_tenant_core(_uid uuid, _company_name text, _owner_full_name text DEFAULT NULL::text, _slug text DEFAULT NULL::text, _trial_days integer DEFAULT 14)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth', 'pg_temp'
AS $function$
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
  _limit   int;      -- MULTICO: حد الخطة
  _owned   int;      -- MULTICO: عدد العضويات الحالية
  _plan    text;     -- MULTICO: كود الخطة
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

  _name := btrim(coalesce(_company_name, ''));
  if length(_name) < 2 then
    raise exception 'INVALID_COMPANY_NAME: اسم الشركة لازم حرفين على الأقل' using errcode = '22023';
  end if;

  if not exists (select 1 from auth.users u
                  where u.id = _uid and u.email_confirmed_at is not null) then
    raise exception 'EMAIL_NOT_CONFIRMED' using errcode = '42501';
  end if;

  -- MULTICO: الحد بدل «شركة واحدة». العدّ بالعضوية (مش بالملكية)، والخطة من صف الاشتراك.
  _plan  := private.company_plan_code(_uid);
  _limit := private.company_limit_for_user(_uid);
  select count(*) into _owned from public.user_tenants ut where ut.user_id = _uid;
  if _owned >= _limit then
    raise exception 'COMPANY_LIMIT_REACHED: الحساب عنده % شركة، والخطة (%) بتسمح بـ%',
      _owned, _plan, _limit
      using errcode = '42501',
            hint = 'زوّد حد الخطة أو ارفع الحد للحساب — مش تعديل في الكود.';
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

  -- (ب) العضوية — أول شركة للحساب بتبقى الافتراضية، واللي بعدها لأ.
  insert into public.user_tenants (user_id, tenant_id, role, is_default)
  values (_uid, _tid, 'owner', (_owned = 0));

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

  -- مكان 4120 في الدليل: تحت 4000 مع 4100 و4110 و4200 و4900 — مش في آخر الدليل.
  update public.chart_of_accounts c set parent_id = p.id
    from public.chart_of_accounts p
   where c.tenant_id = _tid and p.tenant_id = _tid
     and c.code = '4120' and p.code = '4000'
     and c.parent_id is distinct from p.id;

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
      ('4.2.2', 'خصم المشتريات المكتسب',     'revenue',   'credit'),
      -- 4120 «مرتجع مبيعات»: حساب مقابل للإيراد، مش الإيراد نفسه. الدليل القياسي
      -- (٢٧ حسابًا) مفيهوش 4120، فالدالة بتزرعه بنفسها — وإلا ensure_full_posting_map
      -- بيربط SALES_RETURNS على 4100، ويتكرر مع REVENUE، والتسجيل الذاتي بيقف.
      ('4120',  'مرتجع مبيعات',              'revenue',   'credit')
    ) as v(code, name, atype, nbal)
   where not exists (select 1 from public.chart_of_accounts c
                      where c.tenant_id = _tid and c.code = v.code);

  -- مرتجعات المبيعات: حساب مستقل (4120)، مش الإيراد نفسه (4100). الربط على 4100
  -- بيخلي صافي الإيراد يبان صح بالغلط، ويمنع سطر مردودات مستقل، وبيخلق حسابًا مكررًا
  -- بين REVENUE وSALES_RETURNS — وهو اللي كان بيوقف التسجيل الذاتي.
  -- الحارس بيفضل يمنع التكرار، والحساب الغايب بيفشل التجهيز بصوت عالي — مش تحذير.
  perform private.require_posting_chart_account(_tid, _name, '4120');

  insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
  select _tid, m.pkey, c.id, m.descr
    from (values
      ('INVENTORY',         '1.1.4', 'المخزون'),
      ('VAT_RECEIVABLE',    '1.1.6', 'ضريبة قيمة مضافة (مدخلات)'),
      ('GR_IR_CLEARING',    '2.1.5', 'بضاعة في الطريق (وسيط)'),
      ('PURCHASE_DISCOUNT', '4.2.2', 'خصم المشتريات المكتسب'),
      ('SALES_RETURNS',     '4120',  'مرتجع مبيعات')
    ) as m(pkey, code, descr)
    join public.chart_of_accounts c on c.tenant_id = _tid and c.code = m.code
  on conflict (tenant_id, posting_key) do nothing;

  perform private.ensure_full_posting_map(_tid);

  -- الفحص بعد الزرع: الخريطة لازم تطلع كاملة (١٥ مفتاحًا)، والفحص القديم كان بيعدّي عند ٥.
  select count(*) into _n
    from (values ('AP'),('AR'),('BANK'),('CASH'),('COGS'),('EXPENSE_DEFAULT'),
                 ('GR_IR'),('GR_IR_CLEARING'),('INVENTORY'),('PURCHASE_DISCOUNT'),
                 ('REVENUE'),('SALES_DISCOUNT'),('SALES_RETURNS'),
                 ('VAT_PAYABLE'),('VAT_RECEIVABLE')) as k(pkey)
   where exists (select 1 from public.posting_account_map m
                  where m.tenant_id = _tid and m.posting_key = k.pkey);
  if _n < 15 then
    raise exception 'PROVISION FAILED: خريطة الترحيل % مفتاح من ١٥ — الناقص: %', _n,
      (select coalesce(string_agg(k.pkey, ', ' order by k.pkey), '')
         from (values ('AP'),('AR'),('BANK'),('CASH'),('COGS'),('EXPENSE_DEFAULT'),
                      ('GR_IR'),('GR_IR_CLEARING'),('INVENTORY'),('PURCHASE_DISCOUNT'),
                      ('REVENUE'),('SALES_DISCOUNT'),('SALES_RETURNS'),
                      ('VAT_PAYABLE'),('VAT_RECEIVABLE')) as k(pkey)
        where not exists (select 1 from public.posting_account_map m
                           where m.tenant_id = _tid and m.posting_key = k.pkey));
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

  insert into private.company_creation_log
    (tenant_id, created_by, plan_code, company_limit, company_index)
  values (_tid, _uid, _plan, _limit, _owned + 1);

  _state := public.tenant_subscription_state(_tid);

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
    'plan_code',        _plan,
    'company_limit',    _limit,
    'company_index',    _owned + 1
  );
end
$function$;

do $ckcore$
declare
  _cur text;
begin
  select prosrc into _cur from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'provision_tenant_core';
  if md5(_cur) <> '6788d487d97d34b8d751ea7ceff21a5e' then
    raise exception 'MULTICO v4 CHECK: provision_tenant_core prosrc md5 is %, expected %', md5(_cur), '6788d487d97d34b8d751ea7ceff21a5e';
  end if;
  if length(_cur) < 13773 then
    raise exception 'MULTICO v4 CHECK: provision_tenant_core prosrc is % characters, shorter than the measured 13773.', length(_cur);
  end if;
  if position('4120' in _cur) = 0 then
    raise exception 'MULTICO v4 CHECK: provision_tenant_core does not seed account 4120.';
  end if;
  if position('مرتجع مبيعات' in _cur) = 0 then
    raise exception 'MULTICO v4 CHECK: provision_tenant_core does not name the 4120 account.';
  end if;
  if position('4100' in _cur) > 0 and position('''SALES_RETURNS'',     ''4100''' in _cur) > 0 then
    raise exception 'MULTICO v4 CHECK: provision_tenant_core still maps SALES_RETURNS to 4100.';
  end if;
  if position('raise warning' in _cur) > 0 then
    raise exception 'MULTICO v4 CHECK: provision_tenant_core still contains a warn-and-continue branch.';
  end if;
end
$ckcore$;

-- ---------------------------------------------------------------------
-- ٦) الواجهة الصريحة + فحص المفاتيح بعد كل تجهيز
-- ---------------------------------------------------------------------
create or replace function public.create_company_for_user(
  _company_name    text,
  _owner_full_name text default null,
  _slug            text default null,
  _trial_days      int  default 14
) returns jsonb language plpgsql security definer set search_path to 'public', 'pg_temp' as $fn$
declare
  _res     jsonb;
  _tid     uuid;
  _missing text[];
begin
  if auth.uid() is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501';
  end if;
  if not exists (select 1 from auth.users u
                  where u.id = auth.uid() and u.email_confirmed_at is not null) then
    raise exception 'EMAIL_NOT_CONFIRMED: البريد مش مؤكد — مفيش شركة قبل التأكيد' using errcode = '42501';
  end if;

  _res := private.provision_tenant_core(auth.uid(), _company_name, _owner_full_name, _slug, _trial_days);
  _tid := (_res ->> 'tenant_id')::uuid;

  perform private.assert_tenant_posting_keys(_tid);

  return _res;
end
$fn$;

revoke all on function public.create_company_for_user(text, text, text, int) from public, anon;
grant execute on function public.create_company_for_user(text, text, text, int) to authenticated;

comment on function public.create_company_for_user(text, text, text, int) is
  'SIGNUPCREATE: إنشاء شركة للحساب الحالي. معاملة واحدة · حد الخطة · فحص ١٥ مفتاح بالاسم · سجل إنشاء.';

-- نفس الفحص على الواجهة القديمة: مفيش مسار تجهيز بيفلت منه
create or replace function public.provision_tenant(
  _company_name    text,
  _owner_full_name text default null,
  _slug            text default null,
  _trial_days      int  default 14
) returns jsonb language plpgsql security definer set search_path to 'public', 'pg_temp' as $fn$
declare
  _res     jsonb;
  _tid     uuid;
  _missing text[];
begin
  if auth.uid() is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501';
  end if;
  _res := private.provision_tenant_core(auth.uid(), _company_name, _owner_full_name, _slug, _trial_days);
  _tid := (_res ->> 'tenant_id')::uuid;
  perform private.assert_tenant_posting_keys(_tid);
  return _res;
end
$fn$;

revoke all on function public.provision_tenant(text, text, text, int) from public, anon;
grant execute on function public.provision_tenant(text, text, text, int) to authenticated;

-- ---------------------------------------------------------------------
-- ٧) التبديل بين الشركات
-- ---------------------------------------------------------------------
create or replace function public.switch_user_tenant(_user_id uuid, _tenant_id uuid)
returns boolean language plpgsql security definer set search_path to 'public', 'pg_temp' as $fn$
declare
  _prev uuid;
begin
  if _user_id is null or _user_id <> auth.uid() then
    raise exception 'NOT_YOUR_ACCOUNT' using errcode = '42501';
  end if;
  if not exists (select 1 from public.user_tenants ut
                  where ut.user_id = _user_id and ut.tenant_id = _tenant_id) then
    raise exception 'NOT_A_MEMBER' using errcode = '42501';
  end if;

  select uat.tenant_id into _prev from public.user_active_tenant uat where uat.user_id = _user_id;

  insert into public.user_active_tenant (user_id, tenant_id, updated_at)
  values (_user_id, _tenant_id, now())
  on conflict (user_id) do update set tenant_id = excluded.tenant_id, updated_at = now();

  insert into private.tenant_switch_log (user_id, from_tenant, to_tenant)
  values (_user_id, _prev, _tenant_id);

  return true;
end
$fn$;

revoke all on function public.switch_user_tenant(uuid, uuid) from public, anon;
grant execute on function public.switch_user_tenant(uuid, uuid) to authenticated;

-- ---------------------------------------------------------------------
-- ٨) فحص بعد التنفيذ
-- ---------------------------------------------------------------------
do $post$
declare
  _src text;
  _n int;
begin
  select p.prosrc into _src
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'provision_tenant_core';

  if position('COMPANY_LIMIT_REACHED' in coalesce(_src,'')) = 0 then
    raise exception 'SIGNUPCREATE POST-CHECK FAILED: شرط الحد مش موجود في الدالة المركزية.';
  end if;
  if position('company_creation_log' in coalesce(_src,'')) = 0 then
    raise exception 'SIGNUPCREATE POST-CHECK FAILED: سطر سجل الإنشاء مش موجود.';
  end if;
  -- المفاتيح ما اتلمستش: الدالة المقيسة بتزرع ١٥، ولازم تفضل كده
  if position('SALES_DISCOUNT' in coalesce(_src,'')) = 0 then
    raise exception 'SIGNUPCREATE POST-CHECK FAILED: نص الدالة بعد التعديل مبقى فيه SALES_DISCOUNT — التعديل بوّظ التجهيز.';
  end if;

  if to_regclass('public.ux_user_tenants_one_per_user') is not null then
    raise exception 'SIGNUPCREATE POST-CHECK FAILED: فهرس الشركة الواحدة لسه موجود.';
  end if;
  if to_regclass('public.ux_user_tenants_one_default') is null then
    raise exception 'SIGNUPCREATE POST-CHECK FAILED: فهرس الافتراضية الواحدة مش موجود.';
  end if;

  select count(*) into _n from private.canonical_posting_keys();
  if _n <> 15 then
    raise exception 'SIGNUPCREATE POST-CHECK FAILED: قائمة المفاتيح المقيسة لازم ١٥، لقيت %.', _n;
  end if;

  if to_regprocedure('public.create_company_for_user(text,text,text,integer)') is null then
    raise exception 'SIGNUPCREATE POST-CHECK FAILED: create_company_for_user مش موجودة.';
  end if;

  if to_regclass('public.user_active_tenant') is null then
    raise exception 'SIGNUPCREATE POST-CHECK FAILED: user_active_tenant مش موجود.';
  end if;

  select p.prosrc into _src from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'get_current_tenant';
  if position('user_active_tenant' in coalesce(_src,'')) = 0 then
    raise exception 'SIGNUPCREATE POST-CHECK FAILED: get_current_tenant لسه مش بتقرا user_active_tenant.';
  end if;

  select p.prosrc into _src from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'switch_user_tenant';
  if position('user_active_tenant' in coalesce(_src,'')) = 0 then
    raise exception 'SIGNUPCREATE POST-CHECK FAILED: switch_user_tenant لسه مش بيكتب الشركة النشطة.';
  end if;

  if to_regprocedure('public.require_current_tenant(text)') is null then
    raise exception 'MULTICO v4 POST-CHECK: require_current_tenant مش موجودة.';
  end if;
  if to_regprocedure('public.set_writable_tenants(uuid[])') is null then
    raise exception 'MULTICO v4 POST-CHECK: set_writable_tenants مش موجودة.';
  end if;
  if to_regprocedure('private.assert_tenant_posting_keys(uuid)') is null then
    raise exception 'MULTICO v4 POST-CHECK: assert_tenant_posting_keys مش موجودة.';
  end if;
  if to_regclass('private.tenant_write_freeze') is null then
    raise exception 'MULTICO v4 POST-CHECK: tenant_write_freeze مش موجود.';
  end if;

  select p.prosrc into _src from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'provision_tenant_core';
  if position('ut.role = ''owner''' in coalesce(_src,'')) > 0 then
    raise exception 'MULTICO v4 POST-CHECK: الدالة المركزية لسه بتعدّ بالملكية مش بالعضوية.';
  end if;

  select p.prosrc into _src from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'require_current_tenant';
  if position('TENANT_READ_ONLY_PLAN_LIMIT' in coalesce(_src,'')) = 0
     or position('PERMISSION_DENIED' in coalesce(_src,'')) = 0
     or position('x-tenant-id' in coalesce(_src,'')) = 0 then
    raise exception 'MULTICO v4 POST-CHECK: require_current_tenant ناقصة واحد من (سياق · حد الخطة · الصلاحية).';
  end if;

  raise notice 'MULTICO v4 post-check: القيد اتفك · الحارس والتبديل في مكانهم · نقطة المنع الواحدة جاهزة · المفاتيح ما اتلمستش.';
end
$post$;
