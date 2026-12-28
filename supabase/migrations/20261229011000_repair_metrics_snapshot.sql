-- 20261229011000_repair_metrics_snapshot.sql
-- ============================================================================
-- سبب الملف: الجدول موجود على المنشورة ومش في الريبو (بحث محتوى على
-- origin/main: صفر ملفات)، ومفيش أي دالة في القاعدة بتقرأ منه. قاعدة مبنية من
-- الصفر بلا الجدول بتفقد مقارنة before/after لأي إصلاح.
--
-- الشكل منسوخ من المنشورة كما هو:
--   phase text · metric text · tenant_id uuid · value numeric · taken_at timestamptz default now()
--   كل الأعمدة nullable · صفر constraints · صفر indexes · RLS on · صفر policies
--
-- **الجدول مفيهوش مفتاح أساسي ولا أي قيد.** صفين بنفس
-- (phase, metric, tenant_id, taken_at) مسموحين ومش ممكن التفرقة بينهم — وأداة
-- بتقارن before بـafter ممكن تقرا صف مكرر وتحسبه قياسين.
-- القياس على المنشورة قبل القيد: total=36 · dupes=0 · distinct_combos=36 ·
-- null_tenant=0 · null_phase/metric/value=0. فالقيد بيتضاف بلا مخاطرة.
--
-- القيد unique (phase, metric, tenant_id, taken_at) — ومش PK: الجدول ملوش مفتاح
-- أصلي، واختراع واحد بيغيّر الشكل من غير سبب. القيد بيعمل اللي محتاجينه.
--
-- **حدّ القيد — مهم، عشان ما يتقريش أكتر من اللي هو:** `taken_at` افتراضيًا
-- `now()`، و`now()` وقت المعاملة مش وقت الصف. يعني:
--   · صفين بنفس المفتاح **في نفس المعاملة** ⇒ نفس taken_at ⇒ القيد بيمسكهم.
--   · صفين بنفس المفتاح **في معاملتين** ⇒ taken_at مختلف ⇒ القيد مش بيمسكهم.
-- فالقيد بيمنع التكرار جوّه التشغيل الواحد، ومش بيمنع تكرار قياس عبر تشغيلات.
-- الأداة اللي عايزة تمنع التاني لازم تمرّر taken_at صريح (معرّف التشغيل)،
-- وساعتها القيد بيبقى مفيد. قبل كده هو مش حماية من التكرار عموما.

-- **وtenant_id:** القيد ده معناها إن `NULL` في unique بتتعدّد افتراضيًا، فصفين
-- بـtenant_id NULL ونفس الباقي مش هيتلاقوا. النهاردة كل الصفوف (36) عندها
-- tenant_id، فالحد مش فعّال — بس مسجّل.
--
-- على المنشورة: create table if not exists = no-op. الشغل الحقيقي هو الحماية
-- والصلاحيات والتعليق.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

create table if not exists public.repair_metrics_snapshot (
  phase     text,
  metric    text,
  tenant_id uuid,
  value     numeric,
  taken_at  timestamptz default now()
);

-- المنشورة: RLS on وصفر policies — مش "مفتوح"، superuser-only.
alter table public.repair_metrics_snapshot enable row level security;
revoke all on public.repair_metrics_snapshot from anon, authenticated;

-- grant بيضيف مش بيسحب: على المنشورة service_role معاه ALL بالفعل.
revoke delete, truncate, update, trigger on public.repair_metrics_snapshot from service_role;
grant select, insert on public.repair_metrics_snapshot to service_role;

-- القيد: صف مكرر = قياس محسوب مرتين في مقارنة before/after.
do $uq$
begin
  if not exists (
    select 1 from pg_constraint
     where conrelid = 'public.repair_metrics_snapshot'::regclass
       and conname  = 'repair_metrics_snapshot_unique'
  ) then
    alter table public.repair_metrics_snapshot
      add constraint repair_metrics_snapshot_unique
      unique (phase, metric, tenant_id, taken_at);
  end if;
end
$uq$;

-- tenant_id مطلوب: NULL مش معناها «قياس للمنصة» بالسهو. الـ36 صف كلهم
-- عندهم tenant_id فالقيد بيتضاف بلا مخاطرة. لو احتجنا قياس عام بعدين، يبقى
-- عمود scope صريح — مش NULL.
do $tn$
begin
  if not exists (
    select 1 from pg_constraint
     where conrelid = 'public.repair_metrics_snapshot'::regclass
       and conname  = 'repair_metrics_snapshot_tenant_required'
  ) then
    alter table public.repair_metrics_snapshot
      add constraint repair_metrics_snapshot_tenant_required
      check (tenant_id is not null);
  end if;
end
$tn$;

-- append-only: قياس بيتاخد مرة. تعديل صف قياس بعد كده بيغيّر نتيجة مقارنة
-- اتعملت قبله.
create or replace function public.repair_metrics_snapshot_append_only()
returns trigger language plpgsql set search_path to 'public'
as $fn$
begin
  raise exception 'repair_metrics_snapshot append-only: % مرفوض', tg_op
    using errcode = '42501',
          hint = 'القياس الجديد بيتسجل كصف جديد، مش بتعديل صف قديم.';
end
$fn$;

drop trigger if exists repair_metrics_snapshot_no_update on public.repair_metrics_snapshot;
create trigger repair_metrics_snapshot_no_update
  before update on public.repair_metrics_snapshot
  for each row execute function public.repair_metrics_snapshot_append_only();

drop trigger if exists repair_metrics_snapshot_no_delete on public.repair_metrics_snapshot;
create trigger repair_metrics_snapshot_no_delete
  before delete on public.repair_metrics_snapshot
  for each row execute function public.repair_metrics_snapshot_append_only();

drop trigger if exists repair_metrics_snapshot_no_truncate on public.repair_metrics_snapshot;
create trigger repair_metrics_snapshot_no_truncate
  before truncate on public.repair_metrics_snapshot
  for each statement execute function public.repair_metrics_snapshot_append_only();

comment on table public.repair_metrics_snapshot is
  'قياسات before/after لإصلاح، مش سجل تشغيل. الـ36 صف اللي على المنشورة كلهم بنفس taken_at (2026-12-27 13:16:33.045058+00) — دفعة واحدة: 18 before و18 after. وrepair_log اتكتب في نفس الثانية بالظبط: الجدولين snapshot واحد اتقسم على جدولين، مش سجلين مستقلين. مفيش مفتاح أساسي.';
