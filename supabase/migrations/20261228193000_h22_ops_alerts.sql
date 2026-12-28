-- =====================================================================
-- H22 — 8.15 التنبيهات · 8.16 المؤشرات · 8.17 الوظائف المجدولة · 9.9 فشل الخلفية
-- package id : H22-v5   built on published catalog 2026-12-28 14:10 Cairo
-- v5 (14:33): admin guard applies ONLY to role `authenticated`; postgres/service_role (cron, pooler service conn) bypass
-- v4 (reviewer fix 14:32): open alert refreshes its detail/severity instead of freezing the first number
-- v3 (reviewer fixes 14:30): backup_health guard · real counts in detail · admin guard proven by test
-- v2 (reviewer fixes 14:29): backup_missing branch · backlog stuck on oldest_event_at · admin guard inside ops_check
-- NOTE: ops_alerts has no tenant_id. Alerts are PLATFORM-WIDE by design: an admin of any tenant sees all
--       alerts (policy uses has_role(admin) with no tenant filter). Documented deliberately, not a leak of
--       tenant data: alerts carry counts and keys only, no document or customer content.
-- الفكرة: فحص واحد بيشتغل مجدول، بيقيّم ٤ حالات، وبيكتب تنبيه لما الحالة تتحقق.
-- مفيش تنبيه مكرر: كل حالة ليها مفتاح، والتنبيه بيتكتب مرة وبيتقفل لما الحالة تتحسن.
-- مفيش أي تغيير على جداول أو دوال موجودة.
-- =====================================================================

create table if not exists public.ops_alerts (
  id          uuid primary key default gen_random_uuid(),
  alert_key   text not null,
  severity    text not null default 'warning',
  title       text not null,
  detail      jsonb not null default '{}'::jsonb,
  opened_at   timestamptz not null default now(),
  closed_at   timestamptz,
  constraint ops_alerts_sev_chk check (severity in ('info','warning','critical'))
);
create unique index if not exists ux_ops_alerts_open on public.ops_alerts (alert_key) where closed_at is null;
create index if not exists ix_ops_alerts_opened on public.ops_alerts (opened_at desc);

alter table public.ops_alerts enable row level security;
revoke all on public.ops_alerts from anon, authenticated;
grant select on public.ops_alerts to authenticated;
drop policy if exists ops_alerts_admin_read on public.ops_alerts;
create policy ops_alerts_admin_read on public.ops_alerts
  for select to authenticated
  using (public.has_role(auth.uid(), 'admin'::public.app_role));
drop trigger if exists audit_ops_alerts on public.ops_alerts;
create trigger audit_ops_alerts
  after insert or update or delete on public.ops_alerts
  for each row execute function public.track_changes();

-- فتح/قفل تنبيه بمفتاح
create or replace function public.ops_alert(_key text, _severity text, _title text, _detail jsonb default '{}'::jsonb)
returns void
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
begin
  insert into public.ops_alerts (alert_key, severity, title, detail)
  values (_key, _severity, _title, coalesce(_detail,'{}'::jsonb))
  on conflict (alert_key) where closed_at is null
  do update set detail   = excluded.detail,
                severity = excluded.severity
  where ops_alerts.detail is distinct from excluded.detail
     or ops_alerts.severity is distinct from excluded.severity;
end;
$fn$;

create or replace function public.ops_alert_clear(_key text)
returns void
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
begin
  update public.ops_alerts a set closed_at = now() where a.alert_key = _key and a.closed_at is null;
end;
$fn$;

-- الفحص: بيرجع الحالات الأربعة، وبيفتح/بيقفل التنبيهات
create or replace function public.ops_check()
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _neg int; _stale boolean; _pending int; _failed int; _failed_events bigint; _out jsonb;
begin
  -- حماية: الكرون بيدخل كـservice_role (auth.uid() = null). أي مستخدم لازم يكون أدمن.
  if current_user = 'authenticated'
     and (auth.uid() is null or not public.has_role(auth.uid(), 'admin'::public.app_role)) then
    raise exception 'ops_check: admin only' using errcode = '42501';
  end if;

  -- ١) مخزون سالب
  select count(*) into _neg from public.product_stock where quantity < 0;
  if _neg > 0 then
    perform public.ops_alert('stock_negative','critical','مخزون سالب',
      jsonb_build_object('rows', _neg));
  else
    perform public.ops_alert_clear('stock_negative');
  end if;

  -- ٢) نسخة احتياطية قديمة أو فاشلة (لو جدول السجل موجود)
  if to_regclass('public.backup_runs') is not null
     and to_regprocedure('public.backup_health()') is not null then
    select coalesce((public.backup_health())->>'alert','false')::boolean into _stale;
    if _stale then
      perform public.ops_alert('backup_stale','critical','النسخة الاحتياطية متأخرة أو فاشلة',
        public.backup_health());
    else
      perform public.ops_alert_clear('backup_stale');
    end if;
  else
    -- أخطر من النسخة المتأخرة: مفيش نظام نسخ احتياطي أصلًا
    perform public.ops_alert('backup_missing','critical','لا يوجد سجل نسخ احتياطي',
      '{}'::jsonb);
  end if;

  -- ٣) مستندات مرحلة بلا قيد (لو جدول سجل الترحيل موجود)
  if to_regclass('public.document_posting_log') is not null then
    select count(distinct l.document_id) into _pending
      from public.document_posting_log l
     where l.status is distinct from 'posted'
       and l.created_at < now() - interval '1 hour';
    if _pending > 0 then
      perform public.ops_alert('posting_pending','warning','مستندات بلا ترحيل أكثر من ساعة',
        jsonb_build_object('documents', _pending));
    else
      perform public.ops_alert_clear('posting_pending');
    end if;
  end if;

  -- ٤) فشل في الخلفية (حدث مستنزف)
  if to_regclass('public.event_dispatcher_backlog') is not null then
    select count(*), coalesce(sum(b.event_count),0) into _failed, _failed_events
      from public.event_dispatcher_backlog b
     where b.status = 'failed'
        or (b.status = 'pending' and b.oldest_event_at < now() - interval '1 hour');
    if _failed > 0 then
      perform public.ops_alert('background_failed','warning','أحداث فاشلة أو عالقة في الخلفية',
        jsonb_build_object('groups', _failed, 'events', _failed_events));
    else
      perform public.ops_alert_clear('background_failed');
    end if;
  end if;

  select jsonb_build_object(
    'open_alerts', (select count(*) from public.ops_alerts where closed_at is null),
    'critical',    (select count(*) from public.ops_alerts where closed_at is null and severity='critical'),
    'checked_at',  now()
  ) into _out;
  return _out;
end;
$fn$;

revoke all on function public.ops_alert(text, text, text, jsonb) from public, anon, authenticated;
revoke all on function public.ops_alert_clear(text) from public, anon, authenticated;
revoke all on function public.ops_check() from public, anon;
grant execute on function public.ops_check() to authenticated, service_role;
-- authenticated مسموح يستدعيها، بس الحماية اللي فوق بترفض أي حد مش أدمن (42501).
