-- rollback: 20261230102000_truncate_revoke_before_columns

-- حارس الأساس: الرجوع بيتوقف لو الميجريشن مش مطبّق على القاعدة دي.
-- السبب: على قاعدة الشغّالة الكائنات دي كانت موجودة قبل الميجريشن، فتنفيذ الرجوع
-- عليها بيسقط كائنات مالمسهاش الميجريشن. الحارس بيمنع التنفيذ على قاعدة مش مطبّق عليها.
do $$
begin
  if not exists (
    select 1 from public.migration_log
    where filename like '20261230102000_truncate_revoke_before_columns%'
  ) then
    raise exception 'rollback 20261230102000: الميجريشن مش مطبق على القاعدة دي — الرجوع متوقف';
  end if;
end $$;
alter table if exists private.truncate_revoke_before
  drop column if exists acl_before,
  drop column if exists obj_oid,
  drop column if exists relkind,
  drop column if exists nspname;
