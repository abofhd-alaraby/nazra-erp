-- 20261230190400 · التكلفة بحساباتها بالاسم، والشركة من الجلسة مش من بارامتر
--
-- (١) الحصر: كان `account_type = 'expense' or code = '4.2.2'` — يعني كل حسابات
--     المصروف، فالإيجار والرواتب كانوا بيدخلوا تكلفة المبيعات، والتقرير يخصمهم
--     تاني في بند المصروفات التشغيلية → خصم مزدوج.
--     القياس قبل الإصلاح: تكلفة ٥×٦٠=٣٠٠ + إيجار ٥٠٠ → الدالة رجّعت ٨٠٠،
--     وصافي الربح −١٠٠٠ بدل −٥٠٠.
--     بعد الإصلاح: الحصر بالاسم — شجرة 5100 وتوابعها، و4.2.2 كحساب مقابل.
--
-- (٢) العزل: الدالتان كانتا بتاخدوا p_tenant وتنفّذوه زي ما هو، فأي مستخدم
--     مسجّل يقدر يقرا تكلفة شركة تانية. الشركة بقت من get_current_tenant()،
--     والبارامتر اتشال من التوقيع العام.
--
-- لا BEGIN/COMMIT هنا.

drop function if exists public.income_statement_cost(date, date, uuid);
drop function if exists public.income_statement_cost(uuid, date, date);
drop function if exists public.income_statement_reconciliation(uuid, date, date);

create or replace function public.income_statement_cost(p_from date, p_to date)
returns numeric
language sql
stable
security definer
set search_path to 'public'
as $fn$
  with _cost_accounts as (
    select a.id
      from public.chart_of_accounts a
     where a.code = '5100'
        or a.parent_id in (select p.id from public.chart_of_accounts p where p.code = '5100')
        or a.code = '4.2.2'   -- خصم المشتريات المكتسب: حساب مقابل، طبيعته دائنة
  )
  select coalesce(sum(e.debit_amount - e.credit_amount), 0)
    from public.journals j
    join public.journal_entries e on e.journal_id = j.id
   where j.tenant_id = public.get_current_tenant()
     and j.journal_date between p_from and p_to
     and e.account_id in (select id from _cost_accounts);
$fn$;

create or replace function public.income_statement_reconciliation(p_from date, p_to date)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare
  _tenant uuid := public.get_current_tenant();
  _report_rev numeric := 0; _ledger_rev numeric := 0; _report_ret numeric := 0;
  _ledger_cost numeric := 0; _report_cost numeric := 0;
begin
  if _tenant is null then
    raise exception 'TENANT_REQUIRED' using errcode = '42501';
  end if;

  select coalesce(sum(coalesce(i.subtotal,0) - coalesce(i.discount_amount,0)), 0)
    into _report_rev
    from public.invoices i
   where i.tenant_id = _tenant and i.status in ('approved','completed')
     and i.invoice_date between p_from and p_to;

  select coalesce(sum(cn.amount), 0) into _report_ret
    from public.credit_notes cn
   where cn.tenant_id = _tenant and cn.status = 'confirmed'
     and cn.created_at::date between p_from and p_to;

  _report_rev := _report_rev - _report_ret;

  select coalesce(sum(e.credit_amount - e.debit_amount), 0)
    into _ledger_rev
    from public.journals j
    join public.journal_entries e on e.journal_id = j.id
    join public.chart_of_accounts a on a.id = e.account_id
   where j.tenant_id = _tenant and j.journal_date between p_from and p_to
     and a.account_type = 'revenue'
     and a.code <> '4.2.2';

  select coalesce(sum(e.debit_amount - e.credit_amount), 0)
    into _ledger_cost
    from public.journals j
    join public.journal_entries e on e.journal_id = j.id
    join public.chart_of_accounts a on a.id = e.account_id
   where j.tenant_id = _tenant and j.journal_date between p_from and p_to
     and (a.code = '5100'
          or a.parent_id in (select p.id from public.chart_of_accounts p where p.code = '5100')
          or a.code = '4.2.2');

  _report_cost := public.income_statement_cost(p_from, p_to);

  if abs(_report_rev - _ledger_rev) > 0.01 then
    raise exception 'RECONCILIATION_FAILED: الإيراد — التقرير % والدفتر % — الفرق %',
      _report_rev, _ledger_rev, _report_rev - _ledger_rev;
  end if;
  if abs(_report_cost - _ledger_cost) > 0.01 then
    raise exception 'RECONCILIATION_FAILED: التكلفة — التقرير % والدفتر % — الفرق %',
      _report_cost, _ledger_cost, _report_cost - _ledger_cost;
  end if;

  return jsonb_build_object(
    'result', 'PASS', 'returns', _report_ret,
    'ledger_net_revenue', _ledger_rev, 'report_net_revenue', _report_rev,
    'difference', _report_rev - _ledger_rev,
    'ledger_cost', _ledger_cost, 'report_cost', _report_cost,
    'cost_difference', _report_cost - _ledger_cost
  );
end
$fn$;

do $gate$
declare _two int; _three int; _bytype int;
begin
  select count(*) into _two from pg_proc where proname='income_statement_cost' and pronargs=2;
  select count(*) into _three from pg_proc where proname='income_statement_cost' and pronargs=3;
  select count(*) into _bytype from pg_proc where proname='income_statement_cost' and prosrc ilike '%account_type%';
  raise notice 'G4 — توقيع (date,date): % · توقيع بالتينانت: % · تجميع بالنوع: % [%]',
    _two, _three, _bytype,
    case when _two=1 and _three=0 and _bytype=0 then 'PASS' else 'FAIL' end;
  if not (_two=1 and _three=0 and _bytype=0) then raise exception 'ACCEPTANCE_FAILED: G4'; end if;
end
$gate$;
