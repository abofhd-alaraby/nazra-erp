-- 20261229160000_migration_apply_phase
--
-- المشكلة: migration_log على المنشورة فيه صفّين لـ٣٢٤ ملف. الجدول موجود،
-- والقاعدة اللي بتدفع الملفات مش بتكتب فيه. يعني السجل مش بيسجّل، والسجل
-- اللي مش بيسجّل أسوأ من مفيش سجل: بيدّي ثقة مش مستحقة.
--
-- الجدول ده بيسجّل دورة حياة كل ملف: صف قبل التنفيذ وصف بعده. الفرق بين
-- الاتنين هو اللي بيقول الملف خلص ولا وقع في النص.
--
-- migration_log مش بيتلمس: مفتاحه الفريد (filename, file_sha256) بيمنع صفّين
-- لنفس الملف، وده مقصود — هو الليدجر. الجدول ده بيحمل الأطوار.
--
-- append-only بنفس أسلوب repair_log/migration_log: صف بيتكتب مرة، ومفيش
-- تعديل ولا حذف ولا تفريغ. لو الأطوار كانت قابلة للتعديل، صف «قبل» بيتحوّل
-- لـ«بعد» وتبقى الشهادة على التنفيذ بلا معنى.

create table if not exists public.migration_apply_phase (
  id          bigserial primary key,
  filename    text        not null,
  file_sha256 text        not null,
  phase       text        not null,
  environment text        not null,
  applied_at  timestamptz not null default now(),
  applied_by  text        not null default session_user,
  note        text,
  constraint migration_apply_phase_phase_chk check (phase in ('before','after')),
  constraint migration_apply_phase_env_chk   check (environment in ('published','copy'))
);

create index if not exists migration_apply_phase_file_idx
  on public.migration_apply_phase (filename, phase);

create or replace function public.migration_apply_phase_append_only()
returns trigger
language plpgsql
as $fn$
begin
  raise exception 'MIGRATION_APPLY_PHASE_APPEND_ONLY: % على % مرفوض. الجدول ده سجل تنفيذ.',
    TG_OP, TG_TABLE_NAME
    using errcode = '42501';
end
$fn$;

drop trigger if exists migration_apply_phase_no_update on public.migration_apply_phase;
create trigger migration_apply_phase_no_update
  before update on public.migration_apply_phase
  for each row execute function public.migration_apply_phase_append_only();

drop trigger if exists migration_apply_phase_no_delete on public.migration_apply_phase;
create trigger migration_apply_phase_no_delete
  before delete on public.migration_apply_phase
  for each row execute function public.migration_apply_phase_append_only();

drop trigger if exists migration_apply_phase_no_truncate on public.migration_apply_phase;
create trigger migration_apply_phase_no_truncate
  before truncate on public.migration_apply_phase
  for each statement execute function public.migration_apply_phase_append_only();

alter table public.migration_apply_phase enable row level security;
-- service_role كمان: الجدول ده اتنشأ في الـbootstrap قبل الميجريشن، فمنح
-- env الافتراضي كان بيديه كل الصلاحيات. السجل بيتقرأ، مش بيتكتب.
revoke all on public.migration_apply_phase from public, anon, authenticated, service_role;
grant select on public.migration_apply_phase to service_role;
grant usage on sequence public.migration_apply_phase_id_seq to service_role;
