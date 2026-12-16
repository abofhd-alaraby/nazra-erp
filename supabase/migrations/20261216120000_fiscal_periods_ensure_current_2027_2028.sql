-- 20261216120000_fiscal_periods_2027_2028.sql | sha256 of lines 2..N = 427678a1ec4fb3212b176cf04eabed6f18fa0e0daf0670bf71724fb47b3967d6
--
-- الغرض: القاعدة فيها فترات مالية لسنة 2025 و2026 بس، ولمستأجر واحد من التلاتة (RECON-001).
-- من أول يناير 2027 كل ترحيل قيد بيقع ("لا توجد فترة محاسبية مفتوحة للتاريخ") — والإطلاق 1 فبراير 2027.
--
-- القاعدة اللي بيمشي عليها الملف ده عامة، مش مخصوصة بسنة: كل مستأجر لازم يكون عنده فترة مفتوحة
-- بتغطي النهارده، وكمان 2027 و2028. الملف بيعمل تلات حاجات:
--   1) دالة private.ensure_fiscal_periods(tenant) بتضمن الفترات دي لمستأجر واحد، بنفس شكل الصفوف
--      الموجودة: فترة سنوية (1 يناير → 31 ديسمبر)، الاسم "السنة المالية <السنة>"، is_closed = false،
--      والـ trigger trg_sync_fiscal_period_status بيخلي status = 'open'.
--   2) بيمر على كل المستأجرين الموجودين دلوقتي وبيشغّل الدالة عليهم (بما فيهم الموقوف مؤقتًا:
--      الفترة جزء من الشكل المحاسبي مش من الترخيص).
--   3) بيعمل تريجر على tenants بينشئ نفس الفترات لأي مستأجر جديد، عشان مايتكررش نفس الحيط
--      مع كل مستأجر يتضاف بعد كده.
--
-- Idempotent: لو الصف بنفس (start_date, end_date) موجود بيتخطّاه. ولو فيه فترة تانية بتتقاطع مع
-- السنة المطلوبة (فترة جزئية أو مقفولة) مايعملش صف تاني — بيطلّع WARNING باسم المستأجر والفترة،
-- لأن فترة جزئية أو مقفولة دي حاجة قرار بشري مش حاجة ميجريشن.
-- كل صف بينشئه الملف بيتسجل في private.fiscal_period_seed_log عشان الرجوع يمسح اللي عمله بالظبط
-- وميمسحش صف 2026 اللي كان موجود قبل كده.
-- مفيش كائنات في الـ API: الدالة والتريجر في private والصلاحيات مسحوبة من الكل.
--
-- متقاس على نسخة محلية مبنية من migrations عند 39c15827. مش منفّذ على المنشورة.

BEGIN;

-- 0) سجل الصفوف اللي الملف ده أنشأها (مرجع دقيق للرجوع)
create table if not exists private.fiscal_period_seed_log (
  id         bigserial primary key,
  migration  text not null,
  tenant_id  uuid not null,
  period_id  uuid not null,
  created_at timestamptz not null default now()
);
revoke all on private.fiscal_period_seed_log from public, anon, authenticated, service_role;
revoke all on sequence private.fiscal_period_seed_log_id_seq from public, anon, authenticated, service_role;

-- 1) ضمان الفترات لمستأجر واحد: السنة اللي فيها النهارده + 2027 + 2028
create or replace function private.ensure_fiscal_periods(_tenant_id uuid)
returns int
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  _years   int[];
  _y       int;
  _start   date;
  _end     date;
  _period  uuid;
  _slug    text;
  _hit     text;
  _created int := 0;
begin
  if _tenant_id is null then
    return 0;
  end if;

  select t.slug into _slug from public.tenants t where t.id = _tenant_id;

  -- السنة اللي فيها النهارده + 2027 + 2028، ومن غير أي سنة عدّت (لو الملف اتشغّل بعد 2028)
  _years := array(
    select distinct y
      from unnest(array[extract(year from current_date)::int, 2027, 2028]) as y
     where y >= extract(year from current_date)::int
     order by y);

  foreach _y in array _years loop
    _start := make_date(_y, 1, 1);
    _end   := make_date(_y, 12, 31);

    if exists (select 1 from public.fiscal_periods fp
                where fp.tenant_id  = _tenant_id
                  and fp.start_date = _start
                  and fp.end_date   = _end) then
      continue;
    end if;

    select string_agg(fp.start_date::text || ' .. ' || fp.end_date::text || ' [' || fp.status || ']', ', ')
      into _hit
      from public.fiscal_periods fp
     where fp.tenant_id  = _tenant_id
       and fp.start_date <= _end
       and fp.end_date   >= _start;

    if _hit is not null then
      raise warning 'fiscal_periods %: tenant % already has an overlapping period (%) — left as is',
        _y, coalesce(_slug, _tenant_id::text), _hit;
      continue;
    end if;

    insert into public.fiscal_periods (tenant_id, name, start_date, end_date, is_closed)
    values (_tenant_id, 'السنة المالية ' || _y::text, _start, _end, false)
    returning id into _period;

    insert into private.fiscal_period_seed_log (migration, tenant_id, period_id)
    values ('20261216120000_fiscal_periods_2027_2028', _tenant_id, _period);

    _created := _created + 1;
  end loop;

  return _created;
end
$fn$;

revoke all on function private.ensure_fiscal_periods(uuid) from public, anon, authenticated, service_role;

-- 2) تمرير على المستأجرين الموجودين
do $$
declare
  r      record;
  _n     int;
  _total int := 0;
begin
  for r in select id, slug from public.tenants order by created_at, slug loop
    _n := private.ensure_fiscal_periods(r.id);
    _total := _total + _n;
    raise notice 'fiscal_periods: tenant % -> % period(s) created', r.slug, _n;
  end loop;
  raise notice 'fiscal_periods: % period(s) created in total', _total;
end $$;

-- 3) نفس الضمان لأي مستأجر جديد. فشل التوليد مابيوقّفش إنشاء المستأجر — بيطلع WARNING.
create or replace function private.tenants_seed_fiscal_periods()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
begin
  perform private.ensure_fiscal_periods(NEW.id);
  return NEW;
exception when others then
  raise warning 'fiscal_periods: seeding failed for tenant % (%): % — tenant created without periods',
    coalesce(NEW.slug, NEW.id::text), NEW.id, sqlerrm;
  return NEW;
end
$fn$;

revoke all on function private.tenants_seed_fiscal_periods() from public, anon, authenticated, service_role;

drop trigger if exists trg_tenants_seed_fiscal_periods on public.tenants;
create trigger trg_tenants_seed_fiscal_periods
  after insert on public.tenants
  for each row execute function private.tenants_seed_fiscal_periods();

-- 4) تقرير الحالة في اللوج
do $$
declare
  _n     int;
  _list  text;
  _nulls int;
  _names text;
begin
  -- صفوف من غير مستأجر: مش ظاهرة لأي مستأجر ومش بتغطي حد
  select count(*), string_agg(name || ' (' || start_date::text || ' .. ' || end_date::text || ')', ', ')
    into _nulls, _names
    from public.fiscal_periods
   where tenant_id is null;
  if _nulls > 0 then
    raise notice 'fiscal_periods: % legacy row(s) with tenant_id = NULL (%): not visible to any tenant and covering nobody — left as is',
      _nulls, _names;
  end if;

  -- الضمان المطلوب: فترة مفتوحة بتغطي النهارده لكل مستأجر
  select count(*), string_agg(t.slug, ', ')
    into _n, _list
    from public.tenants t
   where not exists (
           select 1 from public.fiscal_periods fp
            where fp.tenant_id  = t.id
              and fp.status     = 'open'
              and current_date between fp.start_date and fp.end_date);
  if _n = 0 then
    raise notice 'fiscal_periods: every tenant has an open period covering %', current_date;
  else
    raise warning 'fiscal_periods: % tenant(s) have no open period covering % (%): closed or partial period — needs a human decision',
      _n, current_date, _list;
  end if;
end $$;

COMMIT;
