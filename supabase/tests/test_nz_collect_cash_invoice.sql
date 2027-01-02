-- اختبار: تريجر تحصيل الفاتورة النقدية عند الاعتماد موجود، وبيسلك التلات مسارات.
--
-- قبل الميجريشن: التريجر مش موجود، فالتأكيد الأول بيفشل، والفاتورة بتتاعمد بلا دفعة ولا قيد.
-- بعدها: (١) فاتورة نقدية بلا دفعات وخزنة واحدة ⇒ دفعة + قيد بمبلغ الإجمالي
--         (٢) أكتر من خزنة نشطة ⇒ مفيش دفعة (التحصيل مؤجّل)
--
-- مسار «فيه دفعة موجودة ⇒ مفيش تحصيل تلقائي» مش متغطّي هنا: الدفعة نفسها على المنشورة
-- مالهاش مسار إلا على فاتورة معتمدة (INVOICE_NOT_APPROVED)، فالحالة مش قابلة للبناء
-- بشكل مشروع. الحارس في جسم الدالة مقيس بالقراءة، مش بالاختبار.
--
-- التشغيل: psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/test_nz_collect_cash_invoice.sql

begin;

select set_config('request.headers', '{}', true);
select set_config('request.jwt.claims', json_build_object(
  'sub', coalesce((select user_id::text from public.user_tenants
                    where tenant_id = 'a0000000-0000-0000-0000-000000000001' limit 1),
                  '11111111-1111-1111-1111-111111111111'),
  'role', 'authenticated')::text, true);

do $$
declare
  t uuid := 'a0000000-0000-0000-0000-000000000001';
  cust uuid; prod uuid; reg uuid; reg2 uuid;
  inv1 uuid; inv2 uuid; inv3 uuid;
  per uuid; jd date;
  n_pay int; n_jour int; j_debit numeric; pay_sum numeric;
begin
  -- ١) الكتالوج: الدالة والتريجر بالبصمة المنشورة
  if not exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = 'nz_collect_cash_invoice_on_approval'
       and md5(regexp_replace(btrim(p.prosrc), '\s+', ' ', 'g')) = 'f70c47a51042ec994540dcf279376164') then
    raise exception 'ASSERT 0: nz_collect_cash_invoice_on_approval مش موجودة أو جسمها اتغيّر (البصمة بعد تطبيع المسافات)';
  end if;

  if not exists (
    select 1 from pg_trigger tr join pg_class c on c.oid = tr.tgrelid
     join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relname = 'invoices'
       and tr.tgname = 'trg_nz_collect_cash_invoice'
       and tr.tgenabled = 'O'
       and pg_get_triggerdef(tr.oid) ilike '%AFTER UPDATE OF status, approval_status%'
       and pg_get_triggerdef(tr.oid) ilike '%FOR EACH ROW%') then
    raise exception 'ASSERT 0: trg_nz_collect_cash_invoice مش موجود أو تعريفه اتغيّر';
  end if;

  -- الـfixtures
  select id into cust from public.customers where tenant_id = t limit 1;
  if cust is null then
    insert into public.customers (tenant_id, name) values (t, 'عميل اختبار التحصيل') returning id into cust;
  end if;
  select id into prod from public.products where tenant_id = t limit 1;
  if prod is null then
    insert into public.products (tenant_id, name) values (t, 'منتج اختبار التحصيل') returning id into prod;
  end if;
  select id, start_date into per, jd from public.fiscal_periods where tenant_id = t
   order by (start_date <= current_date and end_date >= current_date) desc, start_date desc limit 1;
  if per is null then raise exception 'ASSERT SETUP: مفيش فترة مالية للشركة %', t; end if;
  jd := least(greatest(jd, current_date - 1),
              (select end_date from public.fiscal_periods where id = per));

  -- ٢) خزنة نشطة واحدة
  update public.cash_registers set is_active = false where tenant_id = t;
  insert into public.cash_registers (tenant_id, name, is_active)
  values (t, 'خزنة اختبار التحصيل', true) returning id into reg;

  insert into public.invoices (tenant_id, invoice_number, customer_id, status, payment_status,
                               payment_method, total_amount, paid_amount, invoice_date)
  values (t, 'TEST-COLLECT-1', cust, 'draft', 'pending', 'cash', 1000, 0, jd) returning id into inv1;
  insert into public.invoice_items (invoice_id, product_id, quantity, unit_price, total_price, tenant_id)
  values (inv1, prod, 1, 1000, 1000, t);

  update public.invoices set status = 'approved', approval_status = 'approved' where id = inv1;

  select count(*) into n_pay from public.payments where invoice_id = inv1;
  if n_pay <> 1 then
    raise exception 'ASSERT 1: المتوقع دفعة واحدة على فاتورة نقدية معتمدة وخزنة واحدة، والموجود %', n_pay;
  end if;

  select count(*), coalesce(sum(j.total_debit), 0) into n_jour, j_debit
    from public.journals j
   where j.source_type = 'payment'
     and j.source_id in (select id from public.payments where invoice_id = inv1);
  if n_jour <> 1 then
    raise exception 'ASSERT 1: المتوقع قيد واحد للدفعة، والموجود %', n_jour;
  end if;
  if j_debit <> 1000 then
    raise exception 'ASSERT 1: قيد الدفعة مدين % والمتوقع 1000', j_debit;
  end if;
  if (select paid_amount from public.invoices where id = inv1) <> 1000 then
    raise exception 'ASSERT 1: paid_amount بعد التحصيل مش 1000';
  end if;

  -- ٣) أكتر من خزنة نشطة ⇒ مفيش تحصيل
  insert into public.cash_registers (tenant_id, name, is_active)
  values (t, 'خزنة تانية للاختبار', true) returning id into reg2;

  insert into public.invoices (tenant_id, invoice_number, customer_id, status, payment_status,
                               payment_method, total_amount, paid_amount, invoice_date)
  values (t, 'TEST-COLLECT-2', cust, 'draft', 'pending', 'cash', 500, 0, jd) returning id into inv2;
  insert into public.invoice_items (invoice_id, product_id, quantity, unit_price, total_price, tenant_id)
  values (inv2, prod, 1, 500, 500, t);
  update public.invoices set status = 'approved', approval_status = 'approved' where id = inv2;

  select count(*) into n_pay from public.payments where invoice_id = inv2;
  if n_pay <> 0 then
    raise exception 'ASSERT 2: خزنتين نشطتين والمتوقع صفر تحصيل، والموجود %', n_pay;
  end if;
  if (select paid_amount from public.invoices where id = inv2) <> 0 then
    raise exception 'ASSERT 2: paid_amount اتحرك والتحصيل كان المفروض يتأجّل';
  end if;

  raise notice 'نجح: التريجر موجود، والتحصيل بيتم بخزنة واحدة، وبيتأجّل مع خزنتين';
end $$;

rollback;
