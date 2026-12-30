-- 20261229170000_migration_log_corrections
--
-- migration_log append-only بتريجر (migration_log_no_update بيرمي استثناء)، وده
-- مقصود: السجل اللي بيتعدّل مش سجل. فتصحيح صف غلط بيتضاف، مش بيتكتب فوقه —
-- نفس منطق القيد العكسي في المحاسبة.
--
-- الحالة اللي ولّدت الجدول: أربع ملفات *_meta_command_removed بتكتب صف ليدجر
-- بـenvironment='published' جوّه أي بناء، لأن الميجريشن ما تعرفش هي بتشتغل فين.
-- الرانر عارف، فالتصحيح بيتكتب من عنده، والصف الأصلي بيفضل زي ما هو.

create table if not exists public.migration_log_corrections (
  id                    bigserial primary key,
  filename              text        not null,
  recorded_environment  text        not null,
  actual_environment    text        not null,
  reason                text        not null,
  corrected_at          timestamptz not null default now(),
  corrected_by          text        not null default session_user
);

create index if not exists migration_log_corrections_file_idx
  on public.migration_log_corrections (filename, actual_environment);

create or replace function public.migration_log_corrections_append_only()
returns trigger
language plpgsql
set search_path to 'public'
as $fn$
begin
  raise exception 'MIGRATION_LOG_CORRECTIONS_APPEND_ONLY: % على % مرفوض. الجدول ده سجل تصحيحات.',
    TG_OP, TG_TABLE_NAME
    using errcode = '42501';
end
$fn$;

drop trigger if exists migration_log_corrections_no_update on public.migration_log_corrections;
create trigger migration_log_corrections_no_update
  before update on public.migration_log_corrections
  for each row execute function public.migration_log_corrections_append_only();

drop trigger if exists migration_log_corrections_no_delete on public.migration_log_corrections;
create trigger migration_log_corrections_no_delete
  before delete on public.migration_log_corrections
  for each row execute function public.migration_log_corrections_append_only();

drop trigger if exists migration_log_corrections_no_truncate on public.migration_log_corrections;
create trigger migration_log_corrections_no_truncate
  before truncate on public.migration_log_corrections
  for each statement execute function public.migration_log_corrections_append_only();

alter table public.migration_log_corrections enable row level security;
revoke all on public.migration_log_corrections from public, anon, authenticated, service_role;
grant select on public.migration_log_corrections to service_role;
grant usage on sequence public.migration_log_corrections_id_seq to service_role;
