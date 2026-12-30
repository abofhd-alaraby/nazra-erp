-- rollback: 20261230107000_grants_tenants_write_authenticated

-- حارس الأساس: الرجوع بيتوقف لو الميجريشن مش مطبّق على القاعدة دي.
-- السبب: على قاعدة الشغّالة الكائنات دي كانت موجودة قبل الميجريشن، فتنفيذ الرجوع
-- عليها بيسقط كائنات مالمسهاش الميجريشن. الحارس بيمنع التنفيذ على قاعدة مش مطبّق عليها.
do $$
begin
  if not exists (
    select 1 from public.migration_log
    where filename like '20261230107000_grants_tenants_write_authenticated%'
  ) then
    raise exception 'rollback 20261230107000: الميجريشن مش مطبق على القاعدة دي — الرجوع متوقف';
  end if;
end $$;
revoke insert, update, delete on table public.tenants      from authenticated;
revoke insert, update, delete on table public.user_tenants from authenticated;
