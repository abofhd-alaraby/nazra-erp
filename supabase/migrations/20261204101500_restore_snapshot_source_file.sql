-- FIX-057 (2/3): the restore log recorded who, when, which tables and how many rows,
-- but not which file was restored. Add the file name so the log answers "من أي ملف".
alter table public.restore_snapshots add column if not exists source_file text;
comment on column public.restore_snapshots.source_file is 'اسم ملف النسخة الذي تمت استعادته (FIX-057)';
