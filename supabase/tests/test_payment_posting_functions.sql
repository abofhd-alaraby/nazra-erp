-- اختبار انحدار: دوال ترحيل الدفعة موجودة وبتشتغل، مش بس موجودة بالاسم.
--
-- العيب اللي بيقفله: create_payment_posted و_payment_row_and_journal و_assert_cash_register
-- موجودين على المنشورة ومش في المستودع، وprocess-payment بينادي الأولى. أي قاعدة
-- مبنية من المستودع كانت كل دفعة فيها بتفشل: function does not exist.
--
-- قبل الميجريشن: النداء بيرمي «function ... does not exist» فالاختبار بيفشل.
-- بعدها: بيرجّع صف دفعة وقيد بسطرين، وبيعدّل invoices.paid_amount.
--
-- التشغيل: psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/test_payment_posting_functions.sql

begin;
\set ON_ERROR_STOP on

-- log_activity()/guard_tenant_write() بيحوّلوا current_setting لـjson، والاتصال المباشر
-- بيسيب القيم فاضية فالتحويل بيرمي. الاختبار مش بيقيس العيب ده.
select set_config('request.headers', '{}', true);
-- الهوية: مستخدم حقيقي في الشركة الافتراضية بدور admin. الهوية الوهمية 1111… كانت بتوقف
-- الاختبار عند حارس الحساب قبل أول تأكيد، فالفشل مكانش عن الدفع.
do $$
declare
  t uuid := 'a0000000-0000-0000-0000-000000000001';
  u uuid;
begin
  if not exists (select 1 from public.tenants where id = t) then
    raise exception 'FIXTURE FAILED: الشركة الافتراضية % مش موجودة على القاعدة دي', t;
  end if;
  select ut.user_id into u from public.user_tenants ut where ut.tenant_id = t and ut.is_default limit 1;
  if u is null then
    u := 'b0000000-0000-4000-8000-000000000001';
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_user_meta_data, created_at, updated_at)
    values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
            'sql-test-payment@nazra-test.local', 'x', now(), '{"full_name":"مستخدم اختبار الدفع"}', now(), now());
    insert into public.profiles (id, full_name, is_active) values (u, 'مستخدم اختبار الدفع', true)
      on conflict (id) do update set is_active = true;
    insert into public.user_tenants (user_id, tenant_id, role, is_default) values (u, t, 'admin', true);
    insert into public.user_roles (user_id, role, tenant_id) values (u, 'admin', t);
  end if;
  -- مفاتيح الترحيل: الشركة الافتراضية على بناء من الريبو مالهاش الحسابات اللي الترحيل
  -- بيحلها (INVENTORY · VAT_RECEIVABLE · GR_IR_CLEARING · PURCHASE_DISCOUNT)، فالاختبار
  -- كان بيوقف بـNOT_FOUND جوه approve_invoice_posted قبل أول تأكيد — عيب مالهوش دعوة بالدفع.
  -- بنزرع الحسابات الناقصة ثم المفاتيح، زي ما تجهيز شركة بيعمل.
  insert into public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance)
  select t, v.code, v.name, v.atype::public.account_type, v.nb::public.balance_type
    from (values
      ('1110','النقدية','asset','debit'), ('1120','البنك','asset','debit'),
      ('1130','ذمم العملاء','asset','debit'), ('1140','المخزون','asset','debit'),
      ('2110','ذمم الموردين','liability','credit'), ('2120','ضريبة مستحقة','liability','credit'),
      ('4100','إيرادات','revenue','credit'), ('4110','خصم مبيعات مسموح به','revenue','debit'),
      ('5100','تكلفة المبيعات','expense','debit'), ('5900','مصروفات أخرى','expense','debit'),
      ('1.1.6','ضريبة قيمة مضافة (مدخلات)','asset','debit'),
      ('2.1.5','بضاعة في الطريق','asset','debit'),
      ('4.2.2','خصم المشتريات المكتسب','revenue','credit')
    ) as v(code, name, atype, nb)
   where not exists (select 1 from public.chart_of_accounts c where c.tenant_id = t and c.code = v.code);
  perform private.seed_posting_accounts(t);
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
end $$;

do $$
declare
  t  uuid := 'a0000000-0000-0000-0000-000000000001';
  t2 uuid;
  c uuid; p uuid; reg uuid; reg_off uuid; reg2 uuid;
  inv uuid; inv_draft uuid; inv2 uuid;
  jdate date;
  r jsonb; pay uuid; j uuid;
  paid_before numeric; paid_after numeric; st public.payment_status;
  ok boolean;
begin
  -- تاريخ الحركة: جوّه فترة مالية مفتوحة. التاريخ الثابت بيسقط لما السنة المالية تتغيّر،
  -- وتريجر enforce_fiscal_period_open بيرفض أي تاريخ برّا الفترات.
  select least(greatest(p.start_date, current_date), p.end_date) into jdate
    from public.fiscal_periods p
   where p.tenant_id = t and p.status = 'open'
   order by (p.start_date <= current_date and p.end_date >= current_date) desc, p.start_date desc
   limit 1;
  if jdate is null then
    raise exception 'FIXTURE FAILED: مفيش فترة مالية مفتوحة للشركة %', t;
  end if;

  select id into c from public.customers where tenant_id = t limit 1;
  if c is null then insert into public.customers(tenant_id,name) values (t,'عميل') returning id into c; end if;
  select id into p from public.products where tenant_id = t limit 1;
  if p is null then insert into public.products(tenant_id,name,sku,cost_price,selling_price) values (t,'منتج','SKU-P',60,100) returning id into p; end if;

  select id into reg from public.cash_registers where tenant_id = t and is_active limit 1;
  if reg is null then
    insert into public.cash_registers(tenant_id,name,is_active,current_balance,opening_balance)
      values (t,'خزنة',true,1000,1000) returning id into reg;
  end if;

  insert into public.cash_registers(tenant_id,name,is_active,current_balance,opening_balance)
    values (t,'خزنة مقفولة',false,0,0) returning id into reg_off;

  -- ===== 1) المسار السليم: دفعة نقدية على فاتورة معتمدة =====
  insert into public.invoices(tenant_id,invoice_number,customer_id,invoice_date,status,approval_status,total_amount,subtotal,paid_amount)
    values (t,'E2E-INV-1',c,jdate,'draft','pending',200,200,0) returning id into inv;
  insert into public.invoice_items(tenant_id,invoice_id,product_id,quantity,unit_price,total_price)
    values (t,inv,p,2,100,200);
  perform public.approve_invoice_posted(inv);
  select coalesce(paid_amount,0) into paid_before from public.invoices where id = inv;

  r := public.create_payment_posted(jsonb_build_object(
        'invoice_id', inv, 'customer_id', c, 'amount', 100, 'payment_method', 'cash',
        'payment_date', jdate, 'cash_register_id', reg, 'reference_number','E2E-1','notes','اختبار'));
  pay := (r->>'payment_id')::uuid; j := (r->>'journal_id')::uuid;

  if pay is null then raise exception 'ASSERTION FAILED: create_payment_posted ما رجّعتش payment_id'; end if;
  if not exists (select 1 from public.payments where id = pay) then
    raise exception 'ASSERTION FAILED: مفيش صف دفعة بالمعرّف %', pay;
  end if;
  if j is null or not exists (select 1 from public.journals where id = j) then
    raise exception 'ASSERTION FAILED: مفيش قيد بالمعرّف %', j;
  end if;
  if (select count(*) from public.journal_entries where journal_id = j) < 2 then
    raise exception 'ASSERTION FAILED: القيد % أقل من سطرين', j;
  end if;

  -- التغيير المالي الحقيقي: invoices.paid_amount
  select coalesce(paid_amount,0), payment_status into paid_after, st from public.invoices where id = inv;
  if paid_after <> paid_before + 100 then
    raise exception 'ASSERTION FAILED: paid_amount المتوقع % والفعلي %', paid_before + 100, paid_after;
  end if;
  if st <> 'partial'::public.payment_status then
    raise exception 'ASSERTION FAILED: payment_status المتوقع partial والفعلي %', st;
  end if;
  if paid_after > (select total_amount from public.invoices where id = inv) then
    raise exception 'ASSERTION FAILED: paid_amount % عدّى total_amount', paid_after;
  end if;
  raise notice 'PASS 1: دفعة % · قيد % · paid_amount % · الحالة %', pay, j, paid_after, st;

  -- ===== 2) سلبي: مبلغ أكبر من المتبقي (١ سنت زيادة) =====
  ok := false;
  begin
    perform public.create_payment_posted(jsonb_build_object(
      'invoice_id', inv, 'amount', 100.01, 'payment_method', 'cash',
      'payment_date', jdate, 'cash_register_id', reg));
  exception when others then
    if sqlerrm like 'AMOUNT_EXCEEDS_DUE%' then ok := true; else raise exception 'ASSERTION FAILED: متوقع AMOUNT_EXCEEDS_DUE وطلع: %', sqlerrm; end if;
  end;
  if not ok then raise exception 'ASSERTION FAILED: المبلغ الزائد عدّى بلا رفض'; end if;
  if (select coalesce(paid_amount,0) from public.invoices where id = inv) <> paid_after then
    raise exception 'ASSERTION FAILED: paid_amount اتغيّر بعد محاولة مرفوضة';
  end if;
  raise notice 'PASS 2: الزيادة اترفضت وpaid_amount ما اتغيّرش';

  -- ===== 3) سلبي: فاتورة مش معتمدة =====
  insert into public.invoices(tenant_id,invoice_number,customer_id,invoice_date,status,approval_status,total_amount,subtotal,paid_amount)
    values (t,'E2E-INV-DRAFT',c,jdate,'draft','pending',50,50,0) returning id into inv_draft;
  ok := false;
  begin
    perform public.create_payment_posted(jsonb_build_object(
      'invoice_id', inv_draft, 'amount', 10, 'payment_method', 'cash',
      'payment_date', jdate, 'cash_register_id', reg));
  exception when others then
    if sqlerrm like 'INVOICE_NOT_APPROVED%' then ok := true; else raise exception 'ASSERTION FAILED: متوقع INVOICE_NOT_APPROVED وطلع: %', sqlerrm; end if;
  end;
  if not ok then raise exception 'ASSERTION FAILED: فاتورة غير معتمدة عدّت'; end if;
  raise notice 'PASS 3: الفاتورة غير المعتمدة اترفضت';

  -- ===== 4) سلبي: صندوق مقفول =====
  ok := false;
  begin
    perform public.create_payment_posted(jsonb_build_object(
      'invoice_id', inv, 'amount', 10, 'payment_method', 'cash',
      'payment_date', jdate, 'cash_register_id', reg_off));
  exception when others then
    if sqlerrm like 'REGISTER_INACTIVE%' then ok := true; else raise exception 'ASSERTION FAILED: متوقع REGISTER_INACTIVE وطلع: %', sqlerrm; end if;
  end;
  if not ok then raise exception 'ASSERTION FAILED: صندوق مقفول عدّى'; end if;
  raise notice 'PASS 4: الصندوق المقفول اترفض';

  -- ===== 5) سلبي: تاريخ بره أي فترة مفتوحة =====
  ok := false;
  begin
    perform public.create_payment_posted(jsonb_build_object(
      'invoice_id', inv, 'amount', 10, 'payment_method', 'cash',
      'payment_date', date '2001-01-01', 'cash_register_id', reg));
  exception when others then
    if sqlerrm like 'PERIOD_NOT_OPEN%' then ok := true; else raise exception 'ASSERTION FAILED: متوقع PERIOD_NOT_OPEN وطلع: %', sqlerrm; end if;
  end;
  if not ok then raise exception 'ASSERTION FAILED: تاريخ بره الفترات عدّى'; end if;
  raise notice 'PASS 5: التاريخ بره الفترات اترفض';

  -- ===== 6) سلبي: فاتورة شركة تانية =====
  insert into public.tenants(name, slug) values ('شركة تانية للاختبار','e2e-t2') returning id into t2;
  perform set_config('request.jwt.claims',
    json_build_object('sub','11111111-1111-1111-1111-111111111111','role','authenticated','tenant_id',t2)::text, true);
  insert into public.invoices(tenant_id,invoice_number,customer_id,invoice_date,status,approval_status,total_amount,subtotal,paid_amount)
    values (t2,'E2E-INV-T2',c,jdate,'draft','pending',50,50,0) returning id into inv2;
  perform set_config('request.jwt.claims',
    json_build_object('sub','11111111-1111-1111-1111-111111111111','role','authenticated','tenant_id',t)::text, true);
  ok := false;
  begin
    perform public.create_payment_posted(jsonb_build_object(
      'invoice_id', inv2, 'amount', 10, 'payment_method', 'cash',
      'payment_date', jdate, 'cash_register_id', reg));
  exception when others then
    if sqlerrm like 'NOT_FOUND%' then ok := true; else raise exception 'ASSERTION FAILED: متوقع NOT_FOUND وطلع: %', sqlerrm; end if;
  end;
  if not ok then raise exception 'ASSERTION FAILED: فاتورة شركة تانية عدّت'; end if;
  if exists (select 1 from public.payments where invoice_id = inv2) then
    raise exception 'ASSERTION FAILED: اتكتب صف دفعة على فاتورة شركة تانية';
  end if;
  raise notice 'PASS 6: فاتورة الشركة التانية اترفضت';

  -- ===== 7) سلبي: دفعة بنكية بصندوق شركة تانية =====
  perform set_config('request.jwt.claims',
    json_build_object('sub','11111111-1111-1111-1111-111111111111','role','authenticated','tenant_id',t2)::text, true);
  insert into public.cash_registers(tenant_id,name,is_active,current_balance,opening_balance)
    values (t2,'خزنة الشركة التانية',true,0,0) returning id into reg2;
  perform set_config('request.jwt.claims',
    json_build_object('sub','11111111-1111-1111-1111-111111111111','role','authenticated','tenant_id',t)::text, true);
  ok := false;
  begin
    perform public.create_payment_posted(jsonb_build_object(
      'invoice_id', inv, 'amount', 10, 'payment_method', 'bank_transfer',
      'payment_date', jdate, 'cash_register_id', reg2));
  exception when others then
    if sqlerrm like 'REGISTER_TENANT_MISMATCH%' then ok := true; else raise exception 'ASSERTION FAILED: متوقع REGISTER_TENANT_MISMATCH وطلع: %', sqlerrm; end if;
  end;
  if not ok then raise exception 'ASSERTION FAILED: صندوق شركة تانية عدّى على دفعة بنكية'; end if;
  raise notice 'PASS 7: صندوق شركة تانية اترفض على دفعة بنكية';

  -- ===== 7ب) سلبي: مبلغ غير رقمي ⇒ كود مفهوم مش خطأ cast خام =====
  ok := false;
  begin
    perform public.create_payment_posted(jsonb_build_object(
      'invoice_id', inv, 'amount', 'abc', 'payment_method', 'cash',
      'payment_date', jdate, 'cash_register_id', reg));
  exception when others then
    if sqlerrm like 'INVALID_AMOUNT%' then ok := true;
    else raise exception 'ASSERTION FAILED: متوقع INVALID_AMOUNT وطلع: %', sqlerrm; end if;
  end;
  if not ok then raise exception 'ASSERTION FAILED: مبلغ غير رقمي عدّى'; end if;

  -- ===== 7ج) سلبي: طريقة دفع مش من الـenum ⇒ كود مفهوم =====
  ok := false;
  begin
    perform public.create_payment_posted(jsonb_build_object(
      'invoice_id', inv, 'amount', 10, 'payment_method', 'crypto',
      'payment_date', jdate, 'cash_register_id', reg));
  exception when others then
    if sqlerrm like 'INVALID_PAYMENT_METHOD%' then ok := true;
    else raise exception 'ASSERTION FAILED: متوقع INVALID_PAYMENT_METHOD وطلع: %', sqlerrm; end if;
  end;
  if not ok then raise exception 'ASSERTION FAILED: طريقة دفع غير معروفة عدّت'; end if;
  raise notice 'PASS 7ب-7ج: التحويلات الغلط بترجّع أكواد مفهومة';

  -- ===== 7د) المعرّفات والتاريخ الغلط ⇒ كود لكل واحد =====
  ok := false;
  begin
    perform public.create_payment_posted(jsonb_build_object(
      'invoice_id', 'not-a-uuid', 'amount', 10, 'payment_method', 'cash',
      'payment_date', jdate, 'cash_register_id', reg));
  exception when others then
    if sqlerrm like 'INVALID_INVOICE_ID%' then ok := true;
    else raise exception 'ASSERTION FAILED: متوقع INVALID_INVOICE_ID وطلع: %', sqlerrm; end if;
  end;
  if not ok then raise exception 'ASSERTION FAILED: invoice_id غلط عدّى'; end if;

  ok := false;
  begin
    perform public.create_payment_posted(jsonb_build_object(
      'invoice_id', inv, 'amount', 10, 'payment_method', 'cash',
      'payment_date', 'not-a-date', 'cash_register_id', reg));
  exception when others then
    if sqlerrm like 'INVALID_PAYMENT_DATE%' then ok := true;
    else raise exception 'ASSERTION FAILED: متوقع INVALID_PAYMENT_DATE وطلع: %', sqlerrm; end if;
  end;
  if not ok then raise exception 'ASSERTION FAILED: تاريخ غلط عدّى'; end if;

  ok := false;
  begin
    perform public.create_payment_posted(jsonb_build_object(
      'invoice_id', inv, 'amount', 10, 'payment_method', 'cash',
      'payment_date', jdate, 'cash_register_id', reg, 'customer_id', 'not-a-uuid'));
  exception when others then
    if sqlerrm like 'INVALID_CUSTOMER_ID%' then ok := true;
    else raise exception 'ASSERTION FAILED: متوقع INVALID_CUSTOMER_ID وطلع: %', sqlerrm; end if;
  end;
  if not ok then raise exception 'ASSERTION FAILED: customer_id غلط عدّى'; end if;

  ok := false;
  begin
    perform public.create_payment_posted(jsonb_build_object(
      'invoice_id', inv, 'amount', 10, 'payment_method', 'cash',
      'payment_date', jdate, 'cash_register_id', 'not-a-uuid'));
  exception when others then
    if sqlerrm like 'INVALID_CASH_REGISTER_ID%' then ok := true;
    else raise exception 'ASSERTION FAILED: متوقع INVALID_CASH_REGISTER_ID وطلع: %', sqlerrm; end if;
  end;
  if not ok then raise exception 'ASSERTION FAILED: cash_register_id غلط عدّى'; end if;
  raise notice 'PASS 7د: الأربعة الباقيين بيفحصوا كل واحد بكوده';

  -- ===== 8) الصلاحيات: الداخلية مش متاحة للمستخدمين =====
  if has_function_privilege('authenticated','public._payment_row_and_journal(uuid,uuid,numeric,text,date,text,text,uuid)','EXECUTE') then
    raise exception 'ASSERTION FAILED: authenticated يقدر ينادي _payment_row_and_journal';
  end if;
  if has_function_privilege('anon','public._payment_row_and_journal(uuid,uuid,numeric,text,date,text,text,uuid)','EXECUTE') then
    raise exception 'ASSERTION FAILED: anon يقدر ينادي _payment_row_and_journal';
  end if;
  if has_function_privilege('anon','public.create_payment_posted(jsonb)','EXECUTE') then
    raise exception 'ASSERTION FAILED: anon يقدر ينادي create_payment_posted';
  end if;
  if not has_function_privilege('authenticated','public.create_payment_posted(jsonb)','EXECUTE') then
    raise exception 'ASSERTION FAILED: authenticated مش قادر ينادي create_payment_posted — كل دفعة هتفشل';
  end if;
  raise notice 'PASS 8: الصلاحيات مقفولة صح على الداخلية ومفتوحة للمستخدم على العامة';

  -- ===== 9) الحزمة ما بترجّعش نسخة قديمة بصمت =====
  -- كل شرط هنا بيقفل تغييرًا مقصودًا؛ لو رجع في نسخة لاحقة، الاختبار بيفشل.
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname = 'public' and p.proname = '_payment_row_and_journal'
                and p.prosrc like '%v_new_paid%') then
    raise exception 'ASSERTION FAILED: _payment_row_and_journal رجعت للكتابة الميتة على paid_amount';
  end if;
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname = 'public' and p.proname = 'create_payment_posted'
                and p.prosrc like '%v_due + 0.01%') then
    raise exception 'ASSERTION FAILED: تسامح السنت رجع في مقارنة المتبقي';
  end if;
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                  where n.nspname = 'public' and p.proname = 'create_payment_posted'
                    and p.prosrc like '%AUTH_REQUIRED%') then
    raise exception 'ASSERTION FAILED: رسالة المصادقة مش AUTH_REQUIRED';
  end if;
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                  where n.nspname = 'public' and p.proname = '_payment_row_and_journal'
                    and p.prosrc like '%INVOICE_TENANT_MISMATCH%') then
    raise exception 'ASSERTION FAILED: حارس تبعية الفاتورة مش موجود';
  end if;

  -- ===== 10) search_path مثبّت في التلاتة =====
  select count(*) = 3 into ok
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname in ('create_payment_posted','_payment_row_and_journal','_assert_cash_register')
     and array_to_string(p.proconfig, ',') = 'search_path=public, pg_temp';
  if not ok then
    raise exception 'ASSERTION FAILED: search_path مش مثبّت على public,pg_temp في التلاتة';
  end if;
  raise notice 'PASS 9-10 (فحص نصي على prosrc، مش سلوكي): النسخة الجديدة مقصودة، وsearch_path مثبّت في التلاتة';

  raise notice 'ALL PASS: 12 مجموعة';
end $$;

rollback;
