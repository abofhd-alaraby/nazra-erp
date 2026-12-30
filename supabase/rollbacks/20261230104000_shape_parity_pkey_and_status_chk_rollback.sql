-- rollback: 20261230104000_shape_parity_pkey_and_status_chk
-- ملاحظة: رجوع backup_runs_status_chk بيفشل لو فيه صفوف بحالة 'abandoned'.
do $chk$
begin
  if to_regclass('public.backup_runs') is not null then
    execute 'alter table public.backup_runs drop constraint if exists backup_runs_status_chk';
    execute 'alter table public.backup_runs add constraint backup_runs_status_chk check (status = any (array[''running'',''ok'',''failed'']))';
  end if;
end
$chk$;
do $pk$
begin
  if to_regclass('private.truncate_revoke_before') is not null then
    execute 'alter table private.truncate_revoke_before drop constraint if exists truncate_revoke_before_pkey';
    execute 'alter table private.truncate_revoke_before add constraint truncate_revoke_before_pkey primary key (relname, role_name)';
  end if;
end
$pk$;
