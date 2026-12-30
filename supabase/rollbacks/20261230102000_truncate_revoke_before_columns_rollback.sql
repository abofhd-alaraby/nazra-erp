-- rollback: 20261230102000_truncate_revoke_before_columns
alter table if exists private.truncate_revoke_before
  drop column if exists acl_before,
  drop column if exists obj_oid,
  drop column if exists relkind,
  drop column if exists nspname;
