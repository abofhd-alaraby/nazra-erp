-- 20261205000800_doc_number_uniqueness_per_tenant
-- سبب الوجود: العدّاد بقى لكل شركة على حدة (tenant_id, prefix, doc_year)، لكن 7 جداول
-- لسه عندها UNIQUE على عمود الرقم لوحده، فأول مستند لشركة تانية بيصطدم برقم الشركة الأولى.
-- التعديل: القيد العالمي يتشال ويتحول لقيد مركّب (tenant_id, number).
-- ملاحظة: القيد المركّب أضعف من العالمي (بيسمح بتكرار الرقم بين شركتين مختلفتين)، فهو
-- مش هيقدر يفشل بسبب بيانات موجودة إلا لو فيه تكرار داخل نفس الشركة.
-- التراجع: supabase/rollbacks/20261205000800_doc_number_uniqueness_per_tenant.rollback.sql
begin;

do $$
declare
  r record;
  v_new text;
begin
  for r in
    select * from (values
      ('invoices',          'invoices_invoice_number_key',          'invoice_number'),
      ('journals',          'journals_journal_number_key',          'journal_number'),
      ('payments',          'payments_payment_number_key',          'payment_number'),
      ('purchase_orders',   'purchase_orders_order_number_key',     'order_number'),
      ('quotations',        'quotations_quotation_number_key',      'quotation_number'),
      ('expenses',          'expenses_expense_number_key',          'expense_number'),
      ('cash_transactions', 'cash_transactions_transaction_number_key', 'transaction_number')
    ) as t(tbl, con, col)
  loop
    v_new := r.tbl || '_tenant_id_' || r.col || '_key';

    if exists (select 1 from pg_constraint where conname = r.con and conrelid = format('public.%I', r.tbl)::regclass) then
      execute format('alter table public.%I drop constraint %I', r.tbl, r.con);
      raise notice 'dropped global unique % on %.%', r.con, r.tbl, r.col;
    end if;

    if not exists (select 1 from pg_constraint where conname = v_new and conrelid = format('public.%I', r.tbl)::regclass) then
      execute format('alter table public.%I add constraint %I unique (tenant_id, %I)', r.tbl, v_new, r.col);
      raise notice 'added composite unique % on (tenant_id, %)', v_new, r.col;
    end if;
  end loop;
end $$;

commit;
