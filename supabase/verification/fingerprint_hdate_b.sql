\pset tuples_only on
\pset format unaligned
select 'FP_LEDGER     = ' || md5(string_agg(x,'|' order by x)) from (
  select 'D:'||coalesce(sum(debit_amount),0)::text||' C:'||coalesce(sum(credit_amount),0)::text||' N:'||count(*)::text x from journal_entries
  union all select 'J:'||count(*)::text from journals) t;
select 'FP_DATES      = ' || md5(string_agg(k,'|' order by k)) from (
  select source_type||'|'||journal_date::text||'|'||c::text k
    from (select source_type, journal_date, count(*) c from journals where source_type in ('invoice','expense') group by 1,2) z) t;
select 'FP_DIST       = ' || coalesce(string_agg(m||':'||n||':'||amt, ' · ' order by m),'-') from (
  select to_char(j.journal_date,'YYYY-MM') m, count(distinct j.id) n, sum(e.credit_amount) amt
    from journals j join journal_entries e on e.journal_id=j.id join chart_of_accounts a on a.id=e.account_id
   where j.source_type='invoice' and a.code='4100' group by 1) t;
