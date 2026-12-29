-- TEST SEED — stage 3: purchasing, receipts, purchase invoices, supplier payments, expenses
do $$
declare
  v_tenant uuid; v_fp uuid; v_user uuid;
  v_sup record; v_prod uuid; v_prod2 uuid;
  v_po uuid; v_gr uuid; v_pi uuid; v_wh uuid;
  i int := 0;
begin
  select id into v_tenant from public.tenants where name = 'اختبار - شركة البذور' limit 1;
  if v_tenant is null then raise exception 'run 01_master_data.sql first'; end if;

  -- مستخدم مالك للبذرة + عضوية + دور admin، وبعدها جلسة مصادقة.
  -- ليه؟ `record_supplier_payment` بتحرسها check_section_permission(auth.uid(),
  -- 'suppliers','edit') — وده سلوك صح للدالة. من غير هوية النداء بيترفض
  -- PERMISSION_DENIED والبذرة بتتخطاه بصمت، فمدفوعات الموردين ما كانتش بتتزرع خالص.
  declare
    v_uid uuid;
  begin
    select id into v_uid from auth.users where email = 'seed-owner@example.test';
    if v_uid is null then
      insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
      values (gen_random_uuid(), 'seed-owner@example.test', now(), jsonb_build_object('full_name','مالك البذرة'))
      returning id into v_uid;
    end if;

    insert into public.profiles (id, full_name) values (v_uid, 'مالك البذرة')
    on conflict (id) do nothing;

    insert into public.user_tenants (user_id, tenant_id, role, is_default)
    values (v_uid, v_tenant, 'owner', true)
    on conflict do nothing;

    insert into public.user_roles (user_id, role, tenant_id)
    select v_uid, 'admin', v_tenant
    where not exists (select 1 from public.user_roles where user_id = v_uid and tenant_id = v_tenant);

    perform set_config('request.jwt.claims',
      jsonb_build_object('sub', v_uid, 'role', 'authenticated')::text, true);
  end;

  select id into v_fp from fiscal_periods where tenant_id=v_tenant and current_date between start_date and end_date and status='open' order by start_date limit 1;
  select user_id into v_user from user_roles where tenant_id=v_tenant order by created_at limit 1;
  select id into v_prod  from products where tenant_id=v_tenant and sku='TST-FEED-5T';
  select id into v_prod2 from products where tenant_id=v_tenant and sku='TST-NIPPLE-100';
  select id into v_wh from warehouses where tenant_id=v_tenant order by created_at limit 1;
  if v_wh is null then
    insert into warehouses (tenant_id, name, location, description) values (v_tenant, 'اختبار - مخزن رئيسي', 'المنوفية', 'TEST-SEED') returning id into v_wh;
  end if;

  for v_sup in select id from suppliers where tenant_id=v_tenant and notes='TEST-SEED' order by name limit 4 loop
    i := i + 1;

    insert into purchase_orders (tenant_id, order_number, supplier_id, status, subtotal, tax_amount, total_amount, expected_date, notes, created_by)
    values (v_tenant, 'TST-PO-'||lpad(i::text,4,'0'), v_sup.id,
            (array['pending','approved','completed','completed'])[i]::document_status,
            30000*i, 0, 30000*i, current_date + i, 'TEST-SEED', v_user)
    returning id into v_po;
    insert into purchase_order_items (tenant_id, order_id, product_id, quantity, unit_price, total_price)
    values (v_tenant, v_po, case when i % 2 = 0 then v_prod2 else v_prod end, i, 30000, 30000*i);

    -- receipts for the two received orders
    if i >= 3 then
      insert into goods_receipts (tenant_id, receipt_number, purchase_order_id, supplier_id, warehouse_id, received_date, status, notes, posted_at, posted_by, created_by)
      values (v_tenant, 'TST-GR-'||lpad(i::text,4,'0'), v_po, v_sup.id, v_wh, current_date - (10 - i), 'posted', 'TEST-SEED', now(), v_user, v_user)
      returning id into v_gr;
      insert into goods_receipt_items (tenant_id, receipt_id, product_id, ordered_qty, received_qty, unit_cost)
      values (v_tenant, v_gr, case when i % 2 = 0 then v_prod2 else v_prod end, i, i, 30000);

      -- purchase invoice linked to the received order, posted through the real function
      insert into purchase_invoices (tenant_id, invoice_number, supplier_id, purchase_order_id, invoice_date, due_date,
                                     subtotal, tax_amount, discount_amount, total_amount, paid_amount, status, payment_status, notes, created_by)
      values (v_tenant, 'TST-PINV-'||lpad(i::text,4,'0'), v_sup.id, v_po, current_date - (8 - i), current_date + 22,
              30000*i, 0, 0, 30000*i, 0, 'draft', 'pending', 'TEST-SEED', v_user)
      returning id into v_pi;

      insert into purchase_invoice_items (tenant_id, invoice_id, product_id, quantity, unit_price, total_price)
      values (v_tenant, v_pi, case when i % 2 = 0 then v_prod2 else v_prod end, i, 30000, 30000*i);

      begin
        perform set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
        perform post_purchase_invoice(v_pi);
      exception when others then
        raise exception 'post_purchase_invoice failed for % : %', v_pi, sqlerrm;
      end;
    end if;
  end loop;

  -- supplier payments through the real function (which now also posts a journal)
  i := 0;
  for v_sup in select id from suppliers where tenant_id=v_tenant and notes='TEST-SEED' order by name limit 3 loop
    i := i + 1;
    begin
      perform set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
      perform record_supplier_payment(v_sup.id, 5000 * i, 'cash', current_date - (5 - i), 'TST-PAY-'||lpad(i::text,4,'0'), 'TEST-SEED');
    exception when others then
      -- التخطّي مش نتيجة: أي خطوة بتفشل في الـseed لازم توقف السكربت. الإشعار
      -- اللي بيكمّل كان بيخلّي مدفوعات الموردين ما تتزرعش أبدًا والتقرير يقول
      -- stage3 done.
      raise exception 'record_supplier_payment failed for % : %', v_sup.id, sqlerrm;
    end;
  end loop;

  -- expenses
  insert into expenses (tenant_id, expense_number, amount, payment_method, expense_date, description, status, created_by)
  values
    (v_tenant,'TST-EXP-0001', 1800, 'cash', current_date - 6, 'TEST-SEED وقود سيارات النقل', 'approved', v_user),
    (v_tenant,'TST-EXP-0002', 950,  'cash', current_date - 4, 'TEST-SEED صيانة معدات التركيب', 'approved', v_user),
    (v_tenant,'TST-EXP-0003', 4200, 'bank', current_date - 2, 'TEST-SEED إيجار مخزن', 'pending', v_user);

  raise notice 'stage3 done';
end $$;
