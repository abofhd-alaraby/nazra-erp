-- rollback: 20261230103000_security_parity_rls_and_invoker

-- حارس الأساس: الرجوع بيتوقف لو الميجريشن مش مطبّق على القاعدة دي.
-- السبب: على قاعدة الشغّالة الكائنات دي كانت موجودة قبل الميجريشن، فتنفيذ الرجوع
-- عليها بيسقط كائنات مالمسهاش الميجريشن. الحارس بيمنع التنفيذ على قاعدة مش مطبّق عليها.
do $$
begin
  if not exists (
    select 1 from public.migration_log
    where filename like '20261230103000_security_parity_rls_and_invoker%'
  ) then
    raise exception 'rollback 20261230103000: الميجريشن مش مطبق على القاعدة دي — الرجوع متوقف';
  end if;
end $$;
do $inv$
begin
  if to_regclass('public.v_invoice_totals_exceptions') is not null then
    execute 'alter view public.v_invoice_totals_exceptions reset (security_invoker)';
  end if;
end
$inv$;
do $rls$
begin
  if to_regclass('public.money_gate_baseline') is not null then
    execute 'alter table public.money_gate_baseline disable row level security';
  end if;
end
$rls$;
