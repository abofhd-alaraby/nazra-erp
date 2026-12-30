-- 20261230104000_shape_parity_pkey_and_status_chk
-- فرقين شكليين بين الشغّالة والبناء (اتقاسوا ٣٠ ديسمبر):
--   1) private.truncate_revoke_before: الـpkey على الشغّالة (obj_oid, role_name)،
--      وفي البناء (relname, role_name).
--   2) public.backup_runs_status_chk: الشغّالة بتسمح 'abandoned' والبناء لأ.
--
-- ملاحظة على (١): مفيش أي insert في الريبو أو التطبيق بيستخدم
-- on conflict (relname, role_name) بعد الميجريشن دي — الـinsert الوحيد في
-- 20261229021000 وبينفذ قبل تبديل الـpkey، فالتبديل مش بيكسر حاجة.

do $pk$
begin
  if to_regclass('private.truncate_revoke_before') is not null then
    if exists (
      select 1 from pg_constraint
       where conrelid = 'private.truncate_revoke_before'::regclass
         and conname = 'truncate_revoke_before_pkey'
         and pg_get_constraintdef(oid) <> 'PRIMARY KEY (obj_oid, role_name)'
    ) then
      execute 'alter table private.truncate_revoke_before drop constraint truncate_revoke_before_pkey';
    end if;

    if not exists (
      select 1 from pg_constraint
       where conrelid = 'private.truncate_revoke_before'::regclass
         and conname = 'truncate_revoke_before_pkey'
    ) then
      execute 'alter table private.truncate_revoke_before add constraint truncate_revoke_before_pkey primary key (obj_oid, role_name)';
    end if;
  end if;
end
$pk$;

-- backup_runs_status_chk يتوسّع لـ'abandoned' (تعريف الشغّالة حرفيًا)
do $chk$
begin
  if to_regclass('public.backup_runs') is not null then
    execute 'alter table public.backup_runs drop constraint if exists backup_runs_status_chk';
    execute 'alter table public.backup_runs add constraint backup_runs_status_chk check (status = any (array[''running'',''ok'',''failed'',''abandoned'']))';
  end if;
end
$chk$;
