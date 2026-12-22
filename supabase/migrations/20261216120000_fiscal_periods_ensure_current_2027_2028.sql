-- 20261216120000_fiscal_periods_ensure_current_2027_2028.sql | v6 | sha256 of lines 2..N = f65dd5f9c9d6a401cb5583227e83dbf83e2be5b638ca5164a316c171e4e9b611
--
-- الغرض: فترات السنة المالية 2027 و2028 مش موجودة على القاعدة، وأول ترحيل قيد في يناير 2027 بيقع
-- («لا توجد فترة محاسبية مفتوحة للتاريخ») — والإطلاق 1 فبراير 2027.
--
-- **النطاق (قرار): 2027 و2028 بس.** السنة 2025 والسنة 2026 خارج نطاق الملف: مش بيفتحهم ولا بيقفلهم
-- ولا بيتحقق منهم. النطاق 2027 و2028 بس. الملف ما بيزرعش أي سنة تانية، وما بيحاولش يغطي «النهارده».
--
-- **قرار الشركات الجديدة:** التريجر بيزرع 2027 و2028 وقت إنشاء الشركة، و**فشل الزرع بيوقف إنشاء
-- الشركة**. السبب: شركة من غير فترة مفتوحة شركة مش قابلة للاستخدام، وإنشاء شركة ناقصة أسوأ من فشل
-- واضح وقت الإنشاء. (مذكرة القرار مرفقة مع الحزمة.)
--
-- التغطية: لكل مستأجر، السنة 2027 والسنة 2028 لازم تكون مغطاة بالكامل بفترات **مفتوحة**.
--   • التغطية بتُحسب باتحاد الفترات المفتوحة، مش بشرط صف سنوي واحد: فترة سنوية واحدة (1 يناير → 31
--     ديسمبر) أو فترات متجاورة تغطي السنة = تغطية كاملة، وما بيتعملش أي صف جديد.
--   • أي فجوة → الملف بيقف ويرمي خطأ بيقول أول تاريخ مش مغطى والسنة والفترات الموجودة وحالتها.
--     ما بيعملش فترة بتتقاطع مع الموجودة، وما بيفتحش فترة مقفولة.
--   • «مفتوحة» = status = 'open' **و** coalesce(is_closed,false) = false (الاتنين مع بعض).
--   • صفوف بـ tenant_id = NULL **مش تغطية لأي مستأجر** وما بتتحسبش أبدًا.
--
-- منع التكرار المطابق الحدود: فهرس فريد على (tenant_id, start_date, end_date) where tenant_id is not
-- null — يعني نفس البداية ونفس النهاية لنفس المستأجر ممنوعة، والتداخل غير المطابق مش ممنوع بالفهرس
-- (التداخل بيتعامل معاه فحص التغطية). الفهرس بيتعمل هنا بعد فحص التعريف، مش بالاسم.
--
-- قفل إنشاء الفهرس (للتوثيق): `create unique index` العادي بياخد قفل SHARE على الجدول طول البناء —
-- القراءة بتكمل، والكتابة (INSERT/UPDATE/DELETE) بتستنى. على جدول بحجم فترات مالية (عشرات الصفوف)
-- البناء أجزاء من الثانية. `create index concurrently` **ما ينفعش** جوه معاملة، فما ينفعش جوه ميجريشن
-- بيتنفذ في معاملة واحدة؛ وكمان بيسيب فهرس غير صالح لو فشل. البديل لو الجدول كبير: بناء الفهرس
-- `concurrently` كخطوة DBA منفصلة بره الميجريشن، وبعدها الميجريشن بيفحص تعريفه وبيستخدمه من غير بناء.
--
-- التشغيلات: كل تنفيذ بيتسجل في private.fiscal_period_run بمعرّف تشغيل ورقم محاولة، وقيد فريد على
-- (migration, attempt_no) بيمنع تعارض تنفيذين متوازيين. صفوف الزرع في private.fiscal_period_seed_log
-- مربوطة بمعرّف التشغيل، ومعاها بصمة قيم الصف وقت الزرع.
--
-- البصمة: md5 لـ (tenant_id, name, start_date, end_date, coalesce(is_closed,false), status, created_at,
-- closed_at, closed_by, updated_at) وقت الزرع. البصمة بتثبت **تطابق القيم الحالية** مع اللي اتسجلت؛
-- **ما بتثبتش إن الصف ما اتغيّرش تاريخيًا** — أي تغيير واترجّع لنفس القيم مش هيبان. ده حدها المعروف.
--
-- سجل التغييرات: v1 → v2 (خمس إصلاحات) → v3 (مراجعة الشريك: تغطية مركبة، is_closed مع status، فهرس
-- فريد، محاولات، حماية الاسم/التواريخ) → v4 (بصمة صف + ملكية + وقفة آمنة بدل إعادة بناء السجل) →
-- v5 (النطاق 2027/2028 بس، قرار الشركات الجديدة موثّق، FOR UPDATE قبل الفحص والحذف، البصمة بتغطي
-- الإغلاق والتحديث، فحص الـFK وتعريف الفهرس وقت التنفيذ، الرجوع بمحاولة مسمّاة، توثيق قفل البناء) → v6 (تعليق بس: تصحيح صياغة النطاق — مفيش أي تغيير في المنطق).
--
-- متقاس على نسخة محلية (Postgres 16.2) بالـDDL الحقيقي للكائنات اللي الملف بيمسّها:
-- public.tenants، public.fiscal_periods (بأعمدتها وقيودها كما قيست على المنشورة في ١٦ ديسمبر:
-- id, name, start_date, end_date, is_closed, closed_at, closed_by, created_at, updated_at, tenant_id,
-- status default 'open', check valid_period_dates, FK للـtenants, idx_fiscal_periods_tenant_id)،
-- public.journals (fiscal_period_id إجباري)، وتريجر trg_sync_fiscal_period_status.
-- مش منفّذ على المنشورة.

BEGIN;

-- 0) جداول التشغيلات والسجل وهدف الرجوع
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
create unique index if not exists ux_fiscal_period_run_attempt
  on private.fiscal_period_run (migration, attempt_no);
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

-- جدول صغير بيملأه المشغّل قبل ملف الرجوع: بيسمّي المحاولة المطلوب الرجوع عنها
create table if not exists private.fiscal_rollback_target (
  run_id       uuid primary key,
  requested_at timestamptz not null default now()
);
revoke all on private.fiscal_rollback_target from public, anon, authenticated, service_role;

-- 1) بصمة قيم الصف الحالية (تنفيذ واحد يستخدمه الزرع والرجوع، عشان مفيش تنفيذين يختلفوا)
create or replace function private.fiscal_period_fp(_period_id uuid)
returns text
language sql
stable
set search_path = public, pg_temp
as $fn$
  select md5(concat_ws('|',
           tenant_id::text, name, start_date::text, end_date::text,
           coalesce(is_closed, false)::text, status,
           created_at::text, coalesce(closed_at::text, ''), coalesce(closed_by::text, ''), updated_at::text))
    from public.fiscal_periods where id = _period_id
$fn$;
revoke all on function private.fiscal_period_fp(uuid) from public, anon, authenticated, service_role;

-- 2) أول يوم مش مغطى في المدى (NULL = مغطى بالكامل)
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
      exit;
    end if;
    if r.end_date >= _cursor then
      _cursor := r.end_date + 1;
    end if;
  end loop;

  if _cursor > _end then
    return null;
  end if;
  return _cursor;
end
$fn$;
revoke all on function private.fiscal_periods_gap(uuid, date, date) from public, anon, authenticated, service_role;

-- 3) ضمان فترات 2027 و2028 لمستأجر واحد
create or replace function private.ensure_fiscal_periods(_tenant_id uuid, _run_id uuid)
returns int
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  _years    int[] := array[2027, 2028];
  _y        int;
  _start    date;
  _end      date;
  _gap      date;
  _period   uuid;
  _pca      timestamptz;
  _fp       text;
  _slug     text;
  _existing text;
  _created  int := 0;
begin
  if _tenant_id is null then
    return 0;
  end if;

  perform pg_advisory_xact_lock(hashtext('fiscal_periods:' || _tenant_id::text));

  select t.slug into _slug from public.tenants t where t.id = _tenant_id;

  foreach _y in array _years loop
    _start := make_date(_y, 1, 1);
    _end   := make_date(_y, 12, 31);

    _gap := private.fiscal_periods_gap(_tenant_id, _start, _end);
    if _gap is null then
      continue;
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
    returning id, created_at into _period, _pca;

    _fp := private.fiscal_period_fp(_period);

    insert into private.fiscal_period_seed_log
      (migration, run_id, tenant_id, period_id, year, start_date, end_date, row_fingerprint, period_created_at)
    values ('20261216120000_fiscal_periods_ensure_current_2027_2028', _run_id, _tenant_id, _period, _y, _start, _end, _fp, _pca);

    _created := _created + 1;
  end loop;

  return _created;
end
$fn$;
revoke all on function private.ensure_fiscal_periods(uuid, uuid) from public, anon, authenticated, service_role;

-- 4) فحص الـFK والفهرس، تسجيل محاولة، وتمرير على المستأجرين
do $$
declare
  _label      text := '20261216120000_fiscal_periods_ensure_current_2027_2028';
  _run        uuid := gen_random_uuid();
  _attempt    int;
  _dups       text;
  _fk_name    text;
  _fk_del     "char";
  _idx_exists boolean := false;
  _idx_ok     boolean := false;
  _idxdef     text;
  r           record;
  _n          int;
  _total      int := 0;
begin
  -- 4أ) الـFK اللي الرجوع بيعتمد عليه: موجود وبيمنع الحذف (NO ACTION / RESTRICT)
  select c.conname, c.confdeltype
    into _fk_name, _fk_del
    from pg_constraint c
    join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any(c.conkey)
   where c.contype = 'f'
     and c.conrelid  = 'public.journals'::regclass
     and c.confrelid = 'public.fiscal_periods'::regclass
     and a.attname   = 'fiscal_period_id';
  if _fk_name is null then
    raise exception 'fiscal_periods: expected FK public.journals(fiscal_period_id) -> public.fiscal_periods was not found — migration stopped, nothing created';
  end if;
  if _fk_del not in ('a', 'r') then
    raise exception 'fiscal_periods: FK % has on-delete = % (expected NO ACTION/RESTRICT) — migration stopped, nothing created; deleting a period with journals must be refused by the database',
      _fk_name, _fk_del;
  end if;
  raise notice 'fiscal_periods: FK check ok — % (on delete %)', _fk_name, _fk_del;

  -- 4ب) تكرار مطابق الحدود (نفس البداية والنهاية لنفس المستأجر)
  select string_agg(x.tenant_id::text || ' ' || x.start_date::text || ' .. ' || x.end_date::text || ' ×' || x.n::text, ', ')
    into _dups
    from (select tenant_id, start_date, end_date, count(*) as n
            from public.fiscal_periods
           where tenant_id is not null
           group by tenant_id, start_date, end_date
          having count(*) > 1) x;
  if _dups is not null then
    raise exception 'fiscal_periods: duplicate periods with identical boundaries already exist (%), so the unique guard cannot be created — migration stopped, nothing created; a human decides which row to keep', _dups;
  end if;

  -- 4ج) فهرس فريد: فحص التعريف (مش الاسم)، وبعدها بناء لو مش موجود
  select true into _idx_exists
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relname = 'ux_fiscal_periods_tenant_span' and c.relkind = 'i';
  if coalesce(_idx_exists, false) then
    select (i.indisunique
            and i.indnkeyatts = 3
            and pg_get_indexdef(i.indexrelid) like '%(tenant_id, start_date, end_date)%'
            and pg_get_expr(i.indpred, i.indrelid) = '(tenant_id IS NOT NULL)')
      into _idx_ok
      from pg_index i
      join pg_class c on c.oid = i.indexrelid
      join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relname = 'ux_fiscal_periods_tenant_span';
    if not coalesce(_idx_ok, false) then
      raise exception 'fiscal_periods: an index named ux_fiscal_periods_tenant_span exists but its definition is not the expected unique (tenant_id, start_date, end_date) where tenant_id is not null — migration stopped, nothing created; a human decides';
    end if;
  else
    execute 'create unique index if not exists ux_fiscal_periods_tenant_span on public.fiscal_periods (tenant_id, start_date, end_date) where tenant_id is not null';
  end if;
  select indexdef into _idxdef from pg_indexes
   where schemaname = 'public' and indexname = 'ux_fiscal_periods_tenant_span';
  if _idxdef is null or _idxdef not like '%UNIQUE%' then
    raise exception 'fiscal_periods: unique guard is missing after creation attempt — migration stopped, nothing created';
  end if;
  raise notice 'fiscal_periods: unique guard ok — %', _idxdef;

  -- 4د) محاولة جديدة
  select coalesce(max(attempt_no), 0) + 1 into _attempt
    from private.fiscal_period_run where migration = _label;
  insert into private.fiscal_period_run (run_id, migration, attempt_no, created_unique_index)
  values (_run, _label, _attempt, not coalesce(_idx_exists, false));

  -- 4هـ) تمرير على المستأجرين
  for r in select id, slug from public.tenants order by created_at, slug loop
    _n := private.ensure_fiscal_periods(r.id, _run);
    _total := _total + _n;
    raise notice 'fiscal_periods: attempt % tenant % -> % period(s) created', _attempt, r.slug, _n;
  end loop;
  raise notice 'fiscal_periods: attempt % created % period(s)', _attempt, _total;
end $$;

-- 5) نفس الضمان لأي مستأجر جديد — بلا exception handler: فشل الزرع = فشل إنشاء الشركة (قرار)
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

-- 6) الضمان النهائي: أي (مستأجر، سنة) من 2027/2028 فيها فجوة → استثناء بالتاريخ
do $$
declare
  _years int[] := array[2027, 2028];
  _bad   text;
  _nulls int;
  _names text;
  _cover text;
begin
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

  raise notice 'fiscal_periods: every tenant is fully covered by open periods for 2027 and 2028 — coverage: %', _cover;
end $$;

COMMIT;
