-- ملف تراجع: بيتشنّط بالإيد بـ `psql -f`. الغلاف مطلوب.
BEGIN;
select set_config('app.writer', 'rollback_20261230190400', true);
select set_config('request.jwt.claims', '{}', true);
-- إرجاع تعريفات 190300 كما كانت (بتوقيع p_tenant) — الشركة من البارامتر تاني.
drop function if exists public.income_statement_cost(date, date);
drop function if exists public.income_statement_reconciliation(date, date);
create or replace function public.income_statement_cost(p_from date, p_to date, p_tenant uuid default public.get_current_tenant())
returns numeric
language sql
stable
security definer
set search_path to 'public'
as $fn$
  select coalesce(sum(e.debit_amount - e.credit_amount), 0)
    from public.journals j
    join public.journal_entries e on e.journal_id = j.id
    join public.chart_of_accounts a on a.id = e.account_id
   where j.tenant_id = p_tenant
     and j.journal_date between p_from and p_to
     and (a.account_type = 'expense' or a.code = '4.2.2');
$fn$;
create or replace function public.income_statement_reconciliation(
  p_tenant uuid, p_from date, p_to date)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare
  _report_rev numeric := 0; _ledger_rev numeric := 0;
  _report_ret numeric := 0;
  _ledger_cost numeric := 0; _report_cost numeric := 0;
  _diff_rev numeric; _diff_cost numeric;
begin
  select coalesce(sum(coalesce(i.subtotal,0) - coalesce(i.discount_amount,0)), 0)
    into _report_rev
    from public.invoices i
   where i.tenant_id = p_tenant and i.status in ('approved','completed')
     and i.invoice_date between p_from and p_to;

  select coalesce(sum(cn.amount), 0) into _report_ret
    from public.credit_notes cn
   where cn.tenant_id = p_tenant and cn.status = 'confirmed'
     and cn.created_at::date between p_from and p_to;

  _report_rev := _report_rev - _report_ret;

  select coalesce(sum(e.credit_amount - e.debit_amount), 0)
    into _ledger_rev
    from public.journals j
    join public.journal_entries e on e.journal_id = j.id
    join public.chart_of_accounts a on a.id = e.account_id
   where j.tenant_id = p_tenant and j.journal_date between p_from and p_to
     and a.account_type = 'revenue'
     -- خصم المشتريات المكتسب (4.2.2) مش إيراد بيع: هو تخفيض تكلفة، وبيتحسب تحت في _ledger_cost.
     and a.code <> '4.2.2';

  select coalesce(sum(e.debit_amount - e.credit_amount), 0)
    into _ledger_cost
    from public.journals j
    join public.journal_entries e on e.journal_id = j.id
    join public.chart_of_accounts a on a.id = e.account_id
   where j.tenant_id = p_tenant and j.journal_date between p_from and p_to
     and (a.account_type = 'expense' or a.code = '4.2.2');

  -- تكلفة قائمة الدخل بقت من الدفتر (نفس المصدر اللي التقرير بيقرأ منه)،
  -- والفحص بيقارن الدالة اللي التقرير بيناديها بإعادة حساب مستقلة من journal_entries.
  -- الفرق بيظهر لو الدالة اتغيّرت أو اتكسرت، مش لو البيانات مختلفة.
  _report_cost := public.income_statement_cost(p_from, p_to, p_tenant);

  _diff_rev  := _report_rev  - _ledger_rev;
  _diff_cost := _report_cost - _ledger_cost;

  if _diff_cost <> 0 then
    raise exception 'RECONCILIATION_FAILED: التكلفة — التقرير % والدفتر % — الفرق %',
      _report_cost, _ledger_cost, _diff_cost using errcode = 'check_violation';
  end if;

  if _diff_rev <> 0 then
    raise exception 'RECONCILIATION_FAILED: صافي الإيراد — التقرير % والدفتر % — الفرق %',
      _report_rev, _ledger_rev, _diff_rev using errcode = 'check_violation';
  end if;

  return jsonb_build_object(
    'result','PASS',
    'report_net_revenue', _report_rev,
    'ledger_net_revenue', _ledger_rev,
    'returns', _report_ret,
    'report_cost', _report_cost,
    'ledger_cost', _ledger_cost,
    'difference', _diff_rev,
    'cost_difference', _diff_cost);
end
$fn$;
COMMIT;
