begin;
select set_config('request.headers','{}',true);
-- fixture: مستخدم حقيقي على الشركة الافتراضية (البناء الكامل بيبدأ بشركة وبلا مستخدمين)
insert into auth.users (id, email) values ('11111111-1111-1111-1111-111111111111','fullbuild@example.test')
  on conflict (id) do nothing;
insert into public.user_tenants (user_id, tenant_id, is_default)
  values ('11111111-1111-1111-1111-111111111111','a0000000-0000-0000-0000-000000000001', true)
  on conflict do nothing;
insert into public.user_roles (user_id, role, tenant_id)
  values ('11111111-1111-1111-1111-111111111111','admin','a0000000-0000-0000-0000-000000000001')
  on conflict do nothing;
select set_config('request.jwt.claims', json_build_object('sub','11111111-1111-1111-1111-111111111111','role','authenticated')::text, true);
do $$
declare
  t uuid := 'a0000000-0000-0000-0000-000000000001';
  cust uuid; prod uuid; reg uuid; per uuid; jd date; inv uuid; res jsonb;
  m text; withreg boolean; bal0 numeric; bal1 numeric; ctx int; jtext text; ct int; pays int;
  methods text[] := array['cash','bank_transfer','advance_payment','installment'];
begin
  select id into cust from public.customers where tenant_id=t limit 1;
  if cust is null then insert into public.customers (tenant_id,name) values (t,'ع') returning id into cust; end if;
  select id into prod from public.products where tenant_id=t limit 1;
  if prod is null then insert into public.products (tenant_id,name) values (t,'م') returning id into prod; end if;
  select id, start_date into per, jd from public.fiscal_periods where tenant_id=t order by (start_date<=current_date and end_date>=current_date) desc, start_date desc limit 1;
  jd := least(greatest(jd, current_date-1), (select end_date from public.fiscal_periods where id=per));
  update public.cash_registers set is_active=false where tenant_id=t;
  insert into public.cash_registers (tenant_id,name,is_active) values (t,'خزنة ٨ صفوف',true) returning id into reg;

  foreach m in array methods loop
    foreach withreg in array array[true,false] loop
      insert into public.invoices (tenant_id, invoice_number, customer_id, status, payment_status, payment_method, total_amount, paid_amount, invoice_date)
      values (t,'M8-'||m||'-'||withreg, cust,'draft','pending','credit',1000,0,jd) returning id into inv;
      insert into public.invoice_items (invoice_id, product_id, quantity, unit_price, total_price, tenant_id) values (inv, prod, 1, 1000, 1000, t);
      update public.invoices set status='approved', approval_status='approved' where id=inv;

      select current_balance into bal0 from public.cash_registers where id=reg;
      begin
        res := public.create_payment_posted(jsonb_build_object(
          'invoice_id', inv, 'amount', 100, 'payment_method', m, 'payment_date', jd,
          'cash_register_id', CASE WHEN withreg THEN reg::text ELSE NULL END));
        select count(*) into ct from public.cash_transactions where reference_id=(res->>'payment_id')::uuid;
        select count(*) into pays from public.payments where id=(res->>'payment_id')::uuid;
        select string_agg(c.code||' '||CASE WHEN e.debit_amount>0 THEN 'D'||e.debit_amount ELSE 'C'||e.credit_amount END, ' / ' order by c.code)
          into jtext from public.journal_entries e join public.chart_of_accounts c on c.id=e.account_id
          where e.journal_id=(res->>'journal_id')::uuid;
        select current_balance into bal1 from public.cash_registers where id=reg;
        raise notice 'ROW method=%-8s register=%-5s => ACCEPTED payments=% journal[%] cash_tx=% balance % -> %', m, withreg, pays, coalesce(jtext,'-'), ct, bal0, bal1;
      exception when others then
        select count(*) into ct from public.cash_transactions where reference_id=inv;
        raise notice 'ROW method=%-8s register=%-5s => REFUSED % — %', m, withreg, sqlstate, split_part(sqlerrm,'—',1);
      end;
    end loop;
  end loop;
end $$;
rollback;
