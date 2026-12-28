-- =====================================================================
-- H21 — 8.1/8.2/8.3/8.6 سجل نسخ + صحة النسخ (الرامي خارج القاعدة)
-- package id : H21-v1
-- built on   : published catalog 2026-12-28 14:10 Cairo
--              rows=1516 sha256=11a15eb2c512fecffb765fb3b08400fa73cf0995207c2164046dde0fcd868edd
-- الرامي (اللي بينفّذ النسخة فعليًا ويرفعها Drive) مش جزء من الملف ده:
-- ده السجل اللي بيثبت إن النسخة اتعملت ونجحت، واللي المراقب بيقرا منه.
-- مفيش جدول أو دالة موجودة بتتلمس.
-- =====================================================================
-- ملاحظة: مفيش begin/commit. التنفيذ بـ psql -1.

create table if not exists public.backup_runs (
  id            uuid primary key default gen_random_uuid(),
  kind          text not null default 'daily',
  status        text not null default 'running',
  started_at    timestamptz not null default now(),
  finished_at   timestamptz,
  location      text,
  size_bytes    bigint,
  sha256        text,
  tables_count  integer,
  rows_count    bigint,
  duration_ms   integer,
  error         text,
  detail        jsonb not null default '{}'::jsonb,
  constraint backup_runs_kind_chk   check (kind in ('daily','hourly','manual','pre-restore')),
  constraint backup_runs_status_chk check (status in ('running','ok','failed','abandoned')),
  constraint backup_runs_ok_shape   check (
    status <> 'ok' or (finished_at is not null and sha256 is not null and size_bytes is not null)
  )
);
create index if not exists ix_backup_runs_started on public.backup_runs (started_at desc);
create index if not exists ix_backup_runs_status on public.backup_runs (status, started_at desc);

alter table public.backup_runs enable row level security;
revoke all on public.backup_runs from anon, authenticated;
grant select on public.backup_runs to authenticated;

drop policy if exists backup_runs_admin_read on public.backup_runs;
create policy backup_runs_admin_read on public.backup_runs
  for select to authenticated
  using (public.has_role(auth.uid(), 'admin'::public.app_role));

drop trigger if exists audit_backup_runs on public.backup_runs;
create trigger audit_backup_runs
  after insert or update or delete on public.backup_runs
  for each row execute function public.track_changes();

-- الرامي بيفتح صف قبل ما يبدأ
create or replace function public.backup_run_start(_kind text default 'daily', _location text default null)
returns uuid
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare _id uuid;
begin
  insert into public.backup_runs (kind, status, location)
  values (coalesce(_kind,'daily'), 'running', _location)
  returning id into _id;
  return _id;
end;
$fn$;

-- الرامي بيقفل الصف بالنتيجة. status='ok' لازم ياخد sha256 وحجم، وإلا القيد بيرفض.
create or replace function public.backup_run_finish(
  _id uuid,
  _status text,
  _sha256 text default null,
  _size_bytes bigint default null,
  _tables_count integer default null,
  _rows_count bigint default null,
  _location text default null,
  _error text default null,
  _detail jsonb default '{}'::jsonb
) returns public.backup_runs
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare _row public.backup_runs;
begin
  update public.backup_runs r
     set status      = _status,
         finished_at = now(),
         sha256      = _sha256,
         size_bytes  = _size_bytes,
         tables_count= _tables_count,
         rows_count  = _rows_count,
         location    = coalesce(_location, r.location),
         error       = _error,
         detail      = coalesce(_detail, '{}'::jsonb),
         duration_ms = (extract(epoch from (now() - r.started_at)) * 1000)::int
   where r.id = _id
   returning * into _row;
  if _row.id is null then
    raise exception 'BACKUP_RUN_NOT_FOUND' using errcode = 'P0002';
  end if;
  return _row;
end;
$fn$;

-- صحة النسخ: بيقراها المراقب كل ساعة
create or replace function public.backup_health(_max_age_hours integer default 26)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare _out jsonb;
begin
  -- الرامي والمراقب (بلا جلسة) بيقروا؛ الأدمن بيقرا من التطبيق؛ أي حد تاني مرفوض
  if auth.uid() is not null and not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  _out := (
  with last_ok as (
    select r.* from public.backup_runs r where r.status = 'ok' order by r.finished_at desc limit 1
  ), last_any as (
    select r.* from public.backup_runs r order by r.started_at desc limit 1
  ), fails as (
    select count(*) n from public.backup_runs r
     where r.status = 'failed' and r.started_at > now() - interval '48 hours'
  )
  select jsonb_build_object(
    'last_ok_at',        (select finished_at from last_ok),
    'last_ok_sha256',    (select sha256 from last_ok),
    'hours_since_ok',    (select round(extract(epoch from (now() - finished_at))/3600.0, 1) from last_ok),
    'last_status',       (select status from last_any),
    'last_started_at',   (select started_at from last_any),
    'failed_48h',        (select n from fails),
    'stale',             coalesce((select now() - finished_at > make_interval(hours => _max_age_hours) from last_ok), true),
    'failing',           (select n from fails) > 0,
    'alert',             (coalesce((select now() - finished_at > make_interval(hours => _max_age_hours) from last_ok), true)
                          or (select n from fails) > 0)
  ));
  return _out;
end;
$fn$;

-- الرامي والمراقب بس. مفيش تنفيذ لأي مستخدم من التطبيق.
revoke all on function public.backup_run_start(text, text) from public, anon, authenticated;
revoke all on function public.backup_run_finish(uuid, text, text, bigint, integer, bigint, text, text, jsonb) from public, anon, authenticated;
revoke all on function public.backup_health(integer) from public, anon, authenticated;
grant execute on function public.backup_run_start(text, text) to service_role;
grant execute on function public.backup_run_finish(uuid, text, text, bigint, integer, bigint, text, text, jsonb) to service_role;
grant execute on function public.backup_health(integer) to service_role, authenticated;
