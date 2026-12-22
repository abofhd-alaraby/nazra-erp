-- 20261216120000_fiscal_periods_ensure_current_2027_2028.sql | v4 | sha256 of lines 2..N = aa618e3240607d510e3390bf0ec4fb13dbc039c557bf54286c3181fd32689014
--
-- الغرض: القاعدة فيها فترات مالية لسنة 2025 و2026 بس، ولمستأجر واحد من التلاتة (RECON-001).
-- من أول يناير 2027 كل ترحيل قيد بيقع («لا توجد فترة محاسبية مفتوحة للتاريخ») — والإطلاق 1 فبراير 2027.
--
-- القاعدة عامة مش مخصوصة بسنة: كل مستأجر لازم تكون السنة اللي فيها النهارده، و2027، و2028 (أي سنة
-- مطلوبة لسه ما عدّتش) مغطاة بالكامل بفترات **مفتوحة**. التغطية بتُحسب باتحاد الفترات المفتوحة:
--   • فترة سنوية واحدة 1 يناير → 31 ديسمبر = تغطية كاملة.
--   • فترات متجاورة (مثلاً يناير–يونيو ويوليو–ديسمبر) = تغطية كاملة مقبولة، وما بيتعملش أي صف جديد.
--   • أي فجوة داخل السنة = الملف بيقف ويرمي خطأ بيقول بالتاريخ أول يوم مش مغطى، ومعاه الفترات
--     الموجودة وحالتها. ما بيعملش فترة بتتقاطع مع الموجودة، وما بيفتحش فترة مقفولة.
-- سبب الوقف: فتح فترة مقفولة أو تقسيم فترة أو سد فجوة جزئية دي قرارات محاسبية بشرية مش ميجريشن.
-- يعني: يا إما كل (مستأجر، سنة) مغطاة بالكامل بعد التطبيق، يا إما الملف ما بيكمّلش خالص.
--
-- تعريف «مفتوحة» هنا: status = 'open' **و** coalesce(is_closed,false) = false. الاتنين مع بعض،
-- لأن is_closed لوحده مش كفاية لو status اختلف، والعكس.
-- صفوف قديمة بـ tenant_id = NULL **مش تغطية لأي مستأجر** (ومش بتتحسب هنا أبدًا) — بتتسجل في اللوج
-- كتنبيه بس.
--
-- التريجر على tenants بيعمل نفس الفترات لأي مستأجر جديد، ومن غير exception handler: لو الزرع فشل،
-- إنشاء المستأجر كله يفشل (مستأجر بلا فترات = نفس العطل اللي الملف ده بيقفله).
--
-- التكرار: فحص قبل الإدراج + قفل advisory لكل مستأجر + **فهرس فريد** على
-- public.fiscal_periods (tenant_id, start_date, end_date) where tenant_id is not null،
-- بيتعمل هنا لو مش موجود، بعد فحص إن مفيش تكرارات حالية (لو فيه، الملف بيقف وبيسمّيها). الفهرس ده
-- بيمنع التكرار من أي مسار كتابة تاني، مش من الدالة دي بس.
--
-- التشغيلات: كل تنفيذ للملف بيتسجل في private.fiscal_period_run بمعرّف تشغيل جديد ورقم محاولة،
-- وصفوفه في private.fiscal_period_seed_log مربوطة بمعرّف التشغيل. الرجوع بيرجّع **محاولة واحدة**
-- (أحدث محاولة ليها صفوف) — مش كل المحاولات — وبيسيب باقي المحاولات وفترات التريجر ويبلّغ عنهم.
-- لو جدول السجل ضاع: ملف الرجوع بيقف وقفة آمنة (مفيش حذف ومفيش إسقاط)، وما بيعيدش بناء السجل من شكل
-- الصفوف ولا من أوقاتها — الاستعادة من مرجع موثوق أو مطابقة صفوف مستقلة، والتفاصيل في هيدر الرجوع.
--
-- Idempotent: إعادة التشغيل ما بتكررش صف (التغطية الكاملة بتتخطى)، والضمان مفروض بفحص قبل كل سنة
-- وبفحص نهائي بيرمي استثناء لو أي (مستأجر، سنة) ناقصة.
--
-- سجل التغييرات: v1 (نسخة المستودع الحالية) → v2 (خمس إصلاحات) → v3 (مراجعة الشريك):
--   • التغطية المركبة مقبولة، والفجوة بتسمّى بالتاريخ.
--   • تعريف «مفتوحة» بيشمل is_closed مع status.
--   • فهرس فريد على (tenant_id, start_date, end_date).
--   • كل تنفيذ = محاولة منفصلة، والرجوع لمحاولة واحدة.
--   • الرجوع بيحمي الاسم والتواريخ و is_closed و status، مش التواريخ بس.
--   • وقفة آمنة موثّقة لو جدول السجل ضاع (بدون إعادة بناء من الشكل أو التوقيت).
--   • تصريح إن صفوف tenant_id = NULL مش تغطية.
--   v4 (مراجعة تانية): السجل بقى فيه **بصمة صف** وقت الزرع + created_at الصف + tenant_id المالك،
--   والرجوع بيقارنهم بالحالة الحالية. ومسار إعادة بناء السجل اليدوي اتشال بالكامل: بدل الاستنتاج
--   من شكل الصف وتوقيته، بقى فيه وقف آمن + استعادة من مرجع موثوق + مطابقة صفوف مستقلة.
--
-- متقاس على نسخة محلية (Postgres 16.2) بالـDDL الحقيقي للكائنات اللي الملف بيمسّها:
-- public.tenants، public.fiscal_periods (بأعمدتها وقيودها كما قيست على المنشورة في ١٦ ديسمبر:
-- id, name, start_date, end_date, is_closed, closed_at, closed_by, created_at, updated_at, tenant_id,
-- status default 'open', check valid_period_dates, FK للـtenants, idx_fiscal_periods_tenant_id)،
-- public.journals (fiscal_period_id إجباري)، وتريجر trg_sync_fiscal_period_status.
-- مش منفّذ على المنشورة.

BEGIN;

-- 0) جداول التشغيلات والسجل
create table if not exists private.fiscal_period_run (
  run_id                uuid primary key,
  migration             text not null,
  attempt_no            int  not null,
  created_unique_index  boolean not null default false,
  applied_at            timestamptz not null default now(),
  rolled_back_at        timestamptz
);
alter table private.fiscal_period_run add column if not exists attempt_no           int;
alter table private.fiscal_period_run add column if not exists created_unique_index boolean not null default false;
alter table private.fiscal_period_run add column if not exists rolled_back_at       timestamptz;
-- لو كان جدول v2 موجود (مفتاحه migration): نحوّله لمفتاح run_id عشان المحاولات المتعددة
do $$
begin
  if exists (select 1 from pg_constraint
              where conname = 'fiscal_period_run_pkey'
                and conrelid = 'private.fiscal_period_run'::regclass) then
    if exists (select 1 from pg_constraint c
                join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any(c.conkey)
               where c.conname = 'fiscal_period_run_pkey'
                 and c.conrelid = 'private.fiscal_period_run'::regclass
                 and a.attname = 'migration') then
      execute 'alter table private.fiscal_period_run drop constraint fiscal_period_run_pkey';
      execute 'alter table private.fiscal_period_run add primary key (run_id)';
    end if;
  end if;
end $$;
revoke all on private.fiscal_period_run from public, anon, authenticated, service_role;

create table if not exists private.fiscal_period_seed_log (
  id         bigserial primary key,
  migration  text not null,
  run_id     uuid,
  tenant_id  uuid not null,
  period_id  uuid not null,
  year       int,
  start_date date,
  end_date   date,
  row_fingerprint   text,
  period_created_at timestamptz,
  created_at timestamptz not null default now()
);
alter table private.fiscal_period_seed_log add column if not exists run_id     uuid;
alter table private.fiscal_period_seed_log add column if not exists year       int;
alter table private.fiscal_period_seed_log add column if not exists start_date date;
alter table private.fiscal_period_seed_log add column if not exists end_date   date;
alter table private.fiscal_period_seed_log add column if not exists row_fingerprint   text;
alter table private.fiscal_period_seed_log add column if not exists period_created_at timestamptz;
revoke all on private.fiscal_period_seed_log from public, anon, authenticated, service_role;
revoke all on sequence private.fiscal_period_seed_log_id_seq from public, anon, authenticated, service_role;

-- 1) أول يوم مش مغطى في المدى (NULL = مغطى بالكامل)
create or replace function private.fiscal_periods_gap(_tenant_id uuid, _start date, _end date)
returns date
language plpgsql
stable
set search_path = public, pg_temp
as $fn$
declare
  _cursor date := _start;
  r record;
begin
  if _tenant_id is null then
    return _start;
  end if;

  for r in select fp.start_date, fp.end_date
             from public.fiscal_periods fp
            where fp.tenant_id  = _tenant_id
              and fp.status     = 'open'
              and coalesce(fp.is_closed, false) = false
              and fp.end_date   >= _start
              and fp.start_date <= _end
            order by fp.start_date, fp.end_date
  loop
    exit when _cursor > _end;
    if r.start_date > _cursor then
      exit;                      -- فجوة
    end if;
    if r.end_date >= _cursor then
      _cursor := r.end_date + 1;  -- الفترة دي بتكمّل التغطية
    end if;
  end loop;

  if _cursor > _end then
    return null;
  end if;
  return _cursor;
end
$fn$;
revoke all on function private.fiscal_periods_gap(uuid, date, date) from public, anon, authenticated, service_role;

-- 2) ضمان الفترات لمستأجر واحد: السنة اللي فيها النهارده + 2027 + 2028
create or replace function private.ensure_fiscal_periods(_tenant_id uuid, _run_id uuid)
returns int
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  _years    int[];
  _y        int;
  _start    date;
  _end      date;
  _gap      date;
  _period   uuid;
  _pname    text;
  _psd      date;
  _ped      date;
  _pic      boolean;
  _pst      text;
  _pca      timestamptz;
  _fp       text;
  _slug     text;
  _existing text;
  _created  int := 0;
begin
  if _tenant_id is null then
    return 0;
  end if;

  -- قفل على مستوى المستأجر: تنفيذين متزامنين ما يعملوش صفين لنفس السنة
  perform pg_advisory_xact_lock(hashtext('fiscal_periods:' || _tenant_id::text));

  select t.slug into _slug from public.tenants t where t.id = _tenant_id;

  _years := array(
    select distinct y
      from unnest(array[extract(year from current_date)::int, 2027, 2028]) as y
     where y >= extract(year from current_date)::int
     order by y);

  foreach _y in array _years loop
    _start := make_date(_y, 1, 1);
    _end   := make_date(_y, 12, 31);

    _gap := private.fiscal_periods_gap(_tenant_id, _start, _end);
    if _gap is null then
      continue;   -- مغطاة بالكامل: فترة سنوية أو فترات متجاورة
    end if;

    select string_agg(fp.name || ' (' || fp.start_date::text || ' .. ' || fp.end_date::text || ') ['
                      || fp.status || case when coalesce(fp.is_closed, false) then ', is_closed' else '' end || ']', ', ')
      into _existing
      from public.fiscal_periods fp
     where fp.tenant_id  = _tenant_id
       and fp.end_date   >= _start
       and fp.start_date <= _end;

    if _existing is not null then
      raise exception 'fiscal_periods %: tenant % is not fully covered by open periods — first uncovered date %, year ends %; existing periods: % — migration stopped, nothing created; a human decides (reopen, extend or split) and the migration is rerun',
        _y, coalesce(_slug, _tenant_id::text), _gap, _end, _existing;
    end if;

    insert into public.fiscal_periods (tenant_id, name, start_date, end_date, is_closed)
    values (_tenant_id, 'السنة المالية ' || _y::text, _start, _end, false)
    returning id, name, start_date, end_date, coalesce(is_closed, false), status, created_at
      into _period, _pname, _psd, _ped, _pic, _pst, _pca;

    -- بصمة الصف وقت الزرع. أي تغيير بعد كده — بما فيه نقل الصف لمستأجر تاني أو استبداله — بيكسرها.
    _fp := md5(concat_ws('|', _tenant_id::text, _pname, _psd::text, _ped::text, _pic::text, _pst, _pca::text));

    insert into private.fiscal_period_seed_log
      (migration, run_id, tenant_id, period_id, year, start_date, end_date, row_fingerprint, period_created_at)
    values ('20261216120000_fiscal_periods_ensure_current_2027_2028', _run_id, _tenant_id, _period, _y, _psd, _ped, _fp, _pca);

    _created := _created + 1;
  end loop;

  return _created;
end
$fn$;
revoke all on function private.ensure_fiscal_periods(uuid, uuid) from public, anon, authenticated, service_role;

-- 3) محاولة جديدة + فهرس فريد + تمرير على المستأجرين الموجودين
do $$
declare
  _label        text := '20261216120000_fiscal_periods_ensure_current_2027_2028';
  _run          uuid := gen_random_uuid();
  _attempt      int;
  _dups         text;
  _index_exists boolean;
  r             record;
  _n            int;
  _total        int := 0;
begin
  -- 3أ) منع التكرار على مستوى القاعدة: لازم مفيش تكرار قبل إنشاء الفهرس
  select string_agg(x.tenant_id::text || ' ' || x.start_date::text || ' .. ' || x.end_date::text || ' ×' || x.n::text, ', ')
    into _dups
    from (select tenant_id, start_date, end_date, count(*) as n
            from public.fiscal_periods
           where tenant_id is not null
           group by tenant_id, start_date, end_date
          having count(*) > 1) x;
  if _dups is not null then
    raise exception 'fiscal_periods: duplicate periods already exist (%), so the unique guard cannot be created — migration stopped, nothing created; a human decides which row to keep', _dups;
  end if;

  _index_exists := exists (select 1 from pg_indexes where schemaname = 'public' and indexname = 'ux_fiscal_periods_tenant_span');
  execute 'create unique index if not exists ux_fiscal_periods_tenant_span on public.fiscal_periods (tenant_id, start_date, end_date) where tenant_id is not null';

  -- 3ب) محاولة جديدة (كل تنفيذ بيتسجل لوحده)
  select coalesce(max(attempt_no), 0) + 1 into _attempt
    from private.fiscal_period_run where migration = _label;
  insert into private.fiscal_period_run (run_id, migration, attempt_no, created_unique_index)
  values (_run, _label, _attempt, not _index_exists);

  -- 3ج) تمرير على المستأجرين
  for r in select id, slug from public.tenants order by created_at, slug loop
    _n := private.ensure_fiscal_periods(r.id, _run);
    _total := _total + _n;
    raise notice 'fiscal_periods: attempt % tenant % -> % period(s) created', _attempt, r.slug, _n;
  end loop;
  raise notice 'fiscal_periods: attempt % created % period(s)', _attempt, _total;
end $$;

-- 4) نفس الضمان لأي مستأجر جديد — بلا exception handler: فشل الزرع = فشل إنشاء المستأجر
create or replace function private.tenants_seed_fiscal_periods()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
begin
  perform private.ensure_fiscal_periods(NEW.id, gen_random_uuid());
  return NEW;
end
$fn$;
revoke all on function private.tenants_seed_fiscal_periods() from public, anon, authenticated, service_role;

drop trigger if exists trg_tenants_seed_fiscal_periods on public.tenants;
create trigger trg_tenants_seed_fiscal_periods
  after insert on public.tenants
  for each row execute function private.tenants_seed_fiscal_periods();

-- 5) الضمان النهائي: أي (مستأجر، سنة) فيها فجوة → استثناء بالتاريخ
do $$
declare
  _label   text := '20261216120000_fiscal_periods_ensure_current_2027_2028';
  _years   int[];
  _bad     text;
  _nulls   int;
  _names   text;
  _cover   text;
begin
  _years := array(
    select distinct y
      from unnest(array[extract(year from current_date)::int, 2027, 2028]) as y
     where y >= extract(year from current_date)::int
     order by y);

  select string_agg(t.slug || ' / ' || y::text || ' (فجوة من ' || g.gap::text || ')', ', ')
    into _bad
    from public.tenants t
    cross join unnest(_years) as y
    cross join lateral (select private.fiscal_periods_gap(t.id, make_date(y, 1, 1), make_date(y, 12, 31)) as gap) g
   where g.gap is not null;

  if _bad is not null then
    raise exception 'fiscal_periods: guarantee failed — % (nothing committed)', _bad;
  end if;

  select count(*), string_agg(name || ' (' || start_date::text || ' .. ' || end_date::text || ')', ', ')
    into _nulls, _names
    from public.fiscal_periods
   where tenant_id is null;
  if _nulls > 0 then
    raise notice 'fiscal_periods: % legacy row(s) with tenant_id = NULL (%): these are NOT coverage for any tenant and were left as is',
      _nulls, _names;
  end if;

  select string_agg(t.slug || ': ' || s.periods || ' period(s)', ' | ')
    into _cover
    from (select t2.slug, count(fp.id) as periods
            from public.tenants t2
            left join public.fiscal_periods fp on fp.tenant_id = t2.id
           group by t2.slug) s
    join public.tenants t on t.slug = s.slug;

  raise notice 'fiscal_periods: every tenant is fully covered by open periods for % — coverage: %', _years, _cover;
  raise notice 'fiscal_periods: unique guard on (tenant_id, start_date, end_date) is in place (ux_fiscal_periods_tenant_span)';
end $$;

COMMIT;
