-- 20261229010000_repair_log.sql
-- ============================================================================
-- سبب الملف: الجدول موجود على المنشورة ومش في الريبو (بحث محتوى على
-- origin/main: صفر إشارة إلى repair_log). قاعدة مبنية من الصفر بلا الجدول
-- بتفقد سجل الإصلاحات، وأي أداة إصلاح بتكتب فيه هتفشل.
--
-- الشكل منسوخ من المنشورة كما هو، بلا إعادة تصميم:
--   id bigint (serial, nextval) · PK وحده
--   step/entity/entity_id/outcome text not null · before_value/after_value jsonb
--   note text · actor text default CURRENT_USER · ts timestamptz not null default now()
--   RLS on · صفر policies · صفر grants لـanon/authenticated
--
-- **توأم الجدول ده:** `repair_metrics_snapshot` — الاتنين اتكتبوا في نفس الثانية
-- بالظبط (2026-12-27 13:16:33.045058+00). snapshot واحد اتقسم على جدولين، مش
-- سجلين مستقلين. اللي بيفتح الجدول ده لازم يعرف إن توأمه في جدول تاني.
--
-- على المنشورة: create table if not exists = no-op. الملف ده بيضيف الحماية
-- (التريجرات) وبيسحب صلاحيات الكتابة، وبيدوّن على الجدول حقيقته.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

create table if not exists public.repair_log (
  id           bigserial primary key,
  step         text not null,
  entity       text not null,
  entity_id    text not null,
  before_value jsonb,
  after_value  jsonb,
  outcome      text not null,
  note         text,
  actor        text default current_user,
  ts           timestamptz not null default now()
);

-- المنشورة: RLS on وصفر policies. مش "مفتوح" — superuser-only.
alter table public.repair_log enable row level security;
revoke all on public.repair_log from anon, authenticated;

-- grant بيضيف مش بيسحب: على المنشورة service_role معاه ALL بالفعل، فالسحب
-- لازم يجي الأول. التريجرات لوحدها شبكة بلا ظهر — أي disable trigger لصيانة
-- بينزّل الحماية كلها لو الصلاحية لسه موجودة.
revoke delete, truncate, update, trigger on public.repair_log from service_role;
grant select, insert on public.repair_log to service_role;

-- التسلسل بالدور مش بالاسم: لو التسلسل الافتراضي موجود من قبل باسم متعارض،
-- Postgres بيسمّي تسلسل الجدول الجديد repair_log_id_seq1 — وgrant بالاسم الثابت
-- بيقع على تسلسل تاني. pg_get_serial_sequence بيرجع التسلسل المملوك للعمود فعلًا.
do $do$
declare _seq text := pg_get_serial_sequence('public.repair_log','id');
begin
  if _seq is null then
    raise exception 'repair_log: مفيش تسلسل مملوك للعمود id';
  end if;
  execute format('grant usage, select on sequence %s to service_role', _seq);
end
$do$;

-- append-only: سجل إصلاح بيتكتب مرة، مش بيتعدّل.
create or replace function public.repair_log_append_only()
returns trigger language plpgsql set search_path to 'public'
as $fn$
begin
  raise exception 'repair_log append-only: % مرفوض', tg_op
    using errcode = '42501',
          hint = 'التصحيح بيتسجل كصف جديد، مش بتعديل صف قديم.';
end
$fn$;

drop trigger if exists repair_log_no_update on public.repair_log;
create trigger repair_log_no_update
  before update on public.repair_log
  for each row execute function public.repair_log_append_only();

drop trigger if exists repair_log_no_delete on public.repair_log;
create trigger repair_log_no_delete
  before delete on public.repair_log
  for each row execute function public.repair_log_append_only();

drop trigger if exists repair_log_no_truncate on public.repair_log;
create trigger repair_log_no_truncate
  before truncate on public.repair_log
  for each statement execute function public.repair_log_append_only();

-- الجدول ده اسمه بيوحي بحاجة مش صحيحة. اللي بيمنع القراية الغلط هو الجملة
-- اللي جوّه الجدول نفسه، مش الاسم — التعليق ده بيتقرأ في psql و\d+ وفي أي
-- تدقيق على المخطط.
comment on table public.repair_log is
  'صورة لحظية لنتيجة إصلاح، مش سجل تشغيل. الصفوف اللي على المنشورة (١٢٧) كلها actor=postgres وبنفس ts الواحد (2026-12-27 13:16:33.045058+00) — إدخال دفعي واحد. عدد الصفوف مش عدد عمليات إصلاح. الصفوف الجديدة بتتضاف بـappend-only.';

comment on column public.repair_log.actor is
  'مين كتب الصف. actor=postgres على الدفعة الأولى معناه كتابة مباشرة من مالك القاعدة، مش تشغيل أداة.';
