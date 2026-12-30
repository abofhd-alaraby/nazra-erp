-- TEST SEED — stage 2: sales documents + opening cash balance (new test project only)
do $$
declare
  v_tenant uuid;
  v_cust record; v_prod record;
  v_quote uuid; v_order uuid; v_inv uuid;
  v_c1 uuid; v_c2 uuid; v_c3 uuid;
  v_p1 uuid; v_p2 uuid; v_p3 uuid;
  v_cash uuid; v_ar uuid; v_rev uuid; v_capital uuid;
  v_j uuid;
  v_fp uuid;
  i int := 0;
begin
  select id into v_tenant from public.tenants where name = 'اختبار - شركة البذور' limit 1;
  if v_tenant is null then raise exception 'run 01_master_data.sql first'; end if;

  -- Idempotent: this seed moves balances by direct UPDATE as well as by journal, so a
  -- second run used to double them (the test tenant ended up with bank 200000 against a
  -- single 100000 opening journal). The opening journal is the marker: if it exists, the
  -- stage has already run and nothing is written again.
  if exists (
    select 1 from journals j
    where j.tenant_id = v_tenant and j.journal_number = 'TST-JV-OPENING'
  ) then
    raise notice 'stage2 skipped: already seeded';
    return;
  end if;

  select id into v_cash from chart_of_accounts where tenant_id=v_tenant and code='1110';
  select id into v_ar   from chart_of_accounts where tenant_id=v_tenant and code='1130';
  select id into v_rev  from chart_of_accounts where tenant_id=v_tenant and code='4100';
  select id into v_capital from chart_of_accounts where tenant_id=v_tenant and code='3100';
  select id into v_fp from fiscal_periods where tenant_id=v_tenant and current_date between start_date and end_date and status='open' order by start_date limit 1;

  -- opening cash balance: 50,000 cash + 100,000 bank against capital
  insert into journals (tenant_id, fiscal_period_id, journal_number, journal_date, description, total_debit, total_credit, is_posted, posted_at, source_type)
  values (v_tenant, v_fp, 'TST-JV-OPENING', current_date - 30, 'TEST-SEED رصيد افتتاحي للخزينة والبنك', 150000, 150000, true, now(), 'manual')
  returning id into v_j;
  insert into journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  values (v_tenant, v_j, v_cash, 1, 50000, 0, 'TEST-SEED رصيد افتتاحي نقدية'),
         (v_tenant, v_j, (select id from chart_of_accounts where tenant_id=v_tenant and code='1120'), 2, 100000, 0, 'TEST-SEED رصيد افتتاحي بنك'),
         (v_tenant, v_j, v_capital, 3, 0, 150000, 'TEST-SEED رأس المال');
  update chart_of_accounts set current_balance = current_balance + 50000 where id = v_cash;
  update chart_of_accounts set current_balance = current_balance + 100000 where tenant_id=v_tenant and code='1120';
  update chart_of_accounts set current_balance = current_balance + 150000 where id = v_capital;

  -- quotes across all statuses
  for v_cust in select id, name from customers where tenant_id=v_tenant and notes='TEST-SEED' order by name limit 5 loop
    i := i + 1;
    insert into quotes (tenant_id, quote_number, customer_id, quote_date, valid_until, status, subtotal, discount_amount, tax_amount, total_amount, notes)
    values (v_tenant, 'TST-QT-'||lpad(i::text,4,'0'), v_cust.id, current_date - (30 - i*3), current_date + (15 - i),
            (array['draft','sent','accepted','rejected','expired'])[i]::quote_status,
            10000*i, 0, 0, 10000*i, 'TEST-SEED')
    returning id into v_quote;
    insert into quote_items (tenant_id, quote_id, product_id, quantity, unit_price, discount_percentage, total_price)
    select v_tenant, v_quote, p.id, 1, 10000*i, 0, 10000*i
      from products p where p.tenant_id=v_tenant and p.sku='TST-FEED-3T' limit 1;
  end loop;

  -- sales orders
  for v_cust in select id from customers where tenant_id=v_tenant and notes='TEST-SEED' order by name limit 3 loop
    i := i + 1;
    insert into sales_orders (tenant_id, order_number, customer_id, status, subtotal, discount_amount, tax_amount, total_amount, delivery_date, notes)
    values (v_tenant, 'TST-SO-'||lpad((i-5)::text,4,'0'), v_cust.id, 'pending', 20000, 0, 0, 20000, current_date + 5, 'TEST-SEED')
    returning id into v_order;
    insert into sales_order_items (tenant_id, order_id, product_id, quantity, unit_price, discount_percentage, total_price)
    select v_tenant, v_order, p.id, 2, 10000, 0, 20000 from products p
     where p.tenant_id=v_tenant and p.sku='TST-HOUSE-630' limit 1;
  end loop;

  -- invoices: paid / partial / pending / overdue, each with a posted journal (AR debit, revenue credit)
  select id into v_p1 from products where tenant_id=v_tenant and sku='TST-HOUSE-630';
  select id into v_p2 from products where tenant_id=v_tenant and sku='TST-FEED-3T';
  select id into v_p3 from products where tenant_id=v_tenant and sku='TST-WATER-100';

  i := 0;
  for v_cust in select id from customers where tenant_id=v_tenant and notes='TEST-SEED' order by name limit 8 loop
    i := i + 1;
    declare
      v_total numeric := (array[135000,25000,6400,18500,37000,12800,9000,5400])[i];
      v_paid  numeric := (array[135000,10000,6400,0,0,5000,9000,0])[i];
      v_status payment_status := (array['paid','partial','paid','pending','pending','partial','paid','overdue'])[i]::payment_status;
      v_doc_status document_status := (array['approved','approved','approved','approved','pending','approved','approved','approved'])[i]::document_status;
      v_due date := current_date + (array[0,10,-2,-5,-12,15,0,-20])[i];
    begin
      insert into invoices (tenant_id, invoice_number, customer_id, status, payment_status, payment_method,
                            subtotal, discount_amount, tax_amount, total_amount, paid_amount, due_date, notes)
      values (v_tenant, 'TST-INV-'||lpad(i::text,4,'0'), v_cust.id, v_doc_status, v_status, 'credit',
              v_total, 0, 0, v_total, v_paid, v_due, 'TEST-SEED')
      returning id into v_inv;

      insert into invoice_items (tenant_id, invoice_id, product_id, quantity, unit_price, discount_percentage, total_price)
      values (v_tenant, v_inv, case when i % 3 = 1 then v_p1 when i % 3 = 2 then v_p2 else v_p3 end, 1, v_total, 0, v_total);

      if v_doc_status = 'approved' then
        insert into journals (tenant_id, fiscal_period_id, journal_number, journal_date, description, total_debit, total_credit, is_posted, posted_at, source_type)
        values (v_tenant, v_fp, 'TST-JV-INV-'||lpad(i::text,4,'0'), current_date - (20 - i), 'TEST-SEED فاتورة مبيعات TST-INV-'||lpad(i::text,4,'0'),
                v_total, v_total, true, now(), 'sales_invoice')
        returning id into v_j;
        insert into journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
        values (v_tenant, v_j, v_ar, 1, v_total, 0, 'TEST-SEED ذمم عميل'),
               (v_tenant, v_j, v_rev, 2, 0, v_total, 'TEST-SEED إيراد مبيعات');
        update chart_of_accounts set current_balance = current_balance + v_total where id = v_ar;
        update chart_of_accounts set current_balance = current_balance + v_total where id = v_rev;
        update customers set current_balance = current_balance + (v_total - v_paid) where id = v_cust.id;
      end if;

      -- cash collected for the paid part
      if v_paid > 0 then
        insert into journals (tenant_id, fiscal_period_id, journal_number, journal_date, description, total_debit, total_credit, is_posted, posted_at, source_type)
        values (v_tenant, v_fp, 'TST-JV-RCPT-'||lpad(i::text,4,'0'), current_date - (15 - i), 'TEST-SEED تحصيل TST-INV-'||lpad(i::text,4,'0'),
                v_paid, v_paid, true, now(), 'payment')
        returning id into v_j;
        insert into journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
        values (v_tenant, v_j, v_cash, 1, v_paid, 0, 'TEST-SEED نقدية'),
               (v_tenant, v_j, v_ar, 2, 0, v_paid, 'TEST-SEED تسوية ذمم');
        update chart_of_accounts set current_balance = current_balance + v_paid where id = v_cash;
        update chart_of_accounts set current_balance = current_balance - v_paid where id = v_ar;
      end if;
    end;
  end loop;

  raise notice 'stage2 done';
end $$;
