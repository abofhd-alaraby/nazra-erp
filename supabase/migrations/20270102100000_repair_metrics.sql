-- 20270102100000_repair_metrics.sql
-- repair_metrics() موجودة على القاعدة المنشورة وغايبة عن المستودع.
-- دالة قراءة فقط (SQL · STABLE · security invoker) بترجّع ٩ مقاييس لكل مستأجر،
-- وسطحها RPC على PostgREST لأن authenticated عنده EXECUTE عليها.
-- النص منسوخ من pg_get_functiondef على المنشورة، مع إضافة واحدة: فلتر صريح على الشركة الحالية
-- في آخر الدالة. الحماية كانت كلها من RLS، ولو الدالة اتحوّلت SECURITY DEFINER يوم ما التسريب بيرجع
-- بصفر تعديل في المنطق. الفلتر بيسيب service_role زي ما هو (get_current_tenant() بترجّع null بلا هوية).
-- مفيش منادي ليها لا في كود المستودع ولا في أي دالة تانية على المنشورة — القياس وقت الحاجة بس.

CREATE OR REPLACE FUNCTION public.repair_metrics()
 RETURNS TABLE(metric text, tenant_id uuid, value numeric)
 LANGUAGE sql
 STABLE
AS $function$
  select * from (
  with cash as (
    select a.tenant_id, sum(coalesce(e.debit_amount,0) - coalesce(e.credit_amount,0)) v
    from chart_of_accounts a left join journal_entries e on e.account_id = a.id
    where a.code in ('1110','1120') group by 1),
  ar as (
    select a.tenant_id, sum(coalesce(e.debit_amount,0) - coalesce(e.credit_amount,0)) v
    from chart_of_accounts a left join journal_entries e on e.account_id = a.id
    where a.code = '1130' group by 1),
  inv as (
    select a.tenant_id, sum(coalesce(e.debit_amount,0) - coalesce(e.credit_amount,0)) v
    from chart_of_accounts a left join journal_entries e on e.account_id = a.id
    where a.code = '1140' group by 1),
  rev as (
    select a.tenant_id, sum(coalesce(e.credit_amount,0) - coalesce(e.debit_amount,0)) v
    from chart_of_accounts a left join journal_entries e on e.account_id = a.id
    where a.account_type = 'revenue' group by 1),
  exp as (
    select a.tenant_id, sum(coalesce(e.debit_amount,0) - coalesce(e.credit_amount,0)) v
    from chart_of_accounts a left join journal_entries e on e.account_id = a.id
    where a.account_type = 'expense' group by 1),
  csh as (select tenant_id, sum(case when transaction_type::text = 'income' then amount else -amount end) v
          from cash_transactions group by 1),
  tb as (select j.tenant_id, sum(e.debit_amount) d, sum(e.credit_amount) c
         from journal_entries e join journals j on j.id = e.journal_id group by 1)
  select 'gl_cash', c.tenant_id, round(c.v,2) from cash c
  union all select 'gl_receivable', a.tenant_id, round(a.v,2) from ar a
  union all select 'gl_inventory', i.tenant_id, round(i.v,2) from inv i
  union all select 'revenue', r.tenant_id, round(r.v,2) from rev r
  union all select 'expense', x.tenant_id, round(x.v,2) from exp x
  union all select 'net_profit', r.tenant_id, round(coalesce(r.v,0) - coalesce(x.v,0),2) from rev r full join exp x using (tenant_id)
  union all select 'cash_book_net', s.tenant_id, round(s.v,2) from csh s
  union all select 'trial_debit', t.tenant_id, round(t.d,2) from tb t
  union all select 'trial_credit', t.tenant_id, round(t.c,2) from tb t
  ) m
  where public.get_current_tenant() is null
     or m.tenant_id = public.get_current_tenant();
$function$

;
revoke all on function public.repair_metrics() from public;
revoke all on function public.repair_metrics() from anon;
grant execute on function public.repair_metrics() to authenticated, service_role;
