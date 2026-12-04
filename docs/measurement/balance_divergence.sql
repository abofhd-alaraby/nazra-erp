-- Customer balance vs history (read-only). Model from the live code: invoice INSERT adds total_amount (trigger), payment lowers by amount
-- (atomic_customer_balance_update, which has never run: signature mismatch), confirmed credit note lowers by amount, payment delete adds back.
-- expected = sum(non-cancelled invoices.total_amount) - sum(payments.amount) - sum(confirmed credit_notes.amount)
-- Note: a cancelled invoice keeps its amount in the stored balance (void_invoice does not touch current_balance) -> shown separately.
with inv as (select customer_id, sum(total_amount) filter (where status<>'cancelled') live, sum(total_amount) filter (where status='cancelled') cancelled from invoices group by 1),
pay as (select customer_id, sum(amount) p from payments group by 1),
cn as (select customer_id, sum(amount) c from credit_notes where status='confirmed' group by 1)
select c.tenant_id, count(*) customers,
  count(*) filter (where c.current_balance is distinct from coalesce(inv.live,0)-coalesce(pay.p,0)-coalesce(cn.c,0)) with_diff,
  count(*) filter (where coalesce(pay.p,0)>0) with_payments,
  sum(c.current_balance) stored_total,
  sum(coalesce(inv.live,0)-coalesce(pay.p,0)-coalesce(cn.c,0)) expected_total,
  sum(coalesce(pay.p,0)) payments_total, sum(coalesce(inv.cancelled,0)) cancelled_invoices_total
from customers c left join inv on inv.customer_id=c.id left join pay on pay.customer_id=c.id left join cn on cn.customer_id=c.id
group by 1 order by 1;
