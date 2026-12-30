-- rollback: 20261230103000_security_parity_rls_and_invoker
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
