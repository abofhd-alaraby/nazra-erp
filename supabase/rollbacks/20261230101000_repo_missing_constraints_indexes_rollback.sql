-- rollback: 20261230101000_repo_missing_constraints_indexes

-- حارس الأساس: الرجوع بيتوقف لو الميجريشن مش مطبّق على القاعدة دي.
-- السبب: على قاعدة الشغّالة الكائنات دي كانت موجودة قبل الميجريشن، فتنفيذ الرجوع
-- عليها بيسقط كائنات مالمسهاش الميجريشن. الحارس بيمنع التنفيذ على قاعدة مش مطبّق عليها.
do $$
begin
  if not exists (
    select 1 from public.migration_log
    where filename like '20261230101000_repo_missing_constraints_indexes%'
  ) then
    raise exception 'rollback 20261230101000: الميجريشن مش مطبق على القاعدة دي — الرجوع متوقف';
  end if;
end $$;
drop index if exists public.idx_invoices_warehouse;
