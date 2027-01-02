-- اختبار انحدار: عكس قيد إشعار دائن لازم يستخدم الفترة اللي فيها تاريخ القيد،
-- مش الفترة المفتوحة الأحدث.
--
-- العيب اللي الاختبار ده بيقفله: reverse_journal_for_credit_note كانت بتختار
-- الفترة بـ ORDER BY end_date DESC LIMIT 1 بلا مطابقة تاريخ، وتكتب القيد
-- بتاريخ CURRENT_DATE. فأي مستأجر عنده فترتين مفتوحتين (2027 و2028) كان
-- بياخد القيد على 2028، وتريجر trg_enforce_fiscal_period_open يرفض،
-- وcancel_credit_note ترجّع CANCEL_FAILED — يعني إلغاء الإشعار مستحيل.
--
-- على الكود قبل الإصلاح الاختبار بيفشل عند assertion رقم ٢ (القيد مش موجود)،
-- وبعده بيعدّي. مفيش بيانات إنتاج ولا مفاتيح ترحيل مطلوبة: القيد والحركة
-- بيتعملوا بإدخال مباشر، والدالة هي اللي تحت الاختبار.
--
-- التشغيل: psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/test_credit_note_cancel_period.sql

begin;

-- log_activity() بيحوّل current_setting('request.headers', true) لـjson، والاتصال
-- المباشر بيسيبها سلسلة فاضية فالتحويل بيرمي. الاختبار مش بيقيس العيب ده،
-- فبيمرّر كائن فاضي عشان يقدر يوصل للنداء اللي بيقيسه.
select set_config('request.headers', '{}', true);

do $$
declare
  v_tenant uuid := '00000000-0000-4000-8000-00000000c001';
  v_user uuid := '00000000-0000-4000-8000-00000000c002';
  v_acct_d uuid;
  v_acct_c uuid;
  v_cn uuid := '00000000-0000-4000-8000-00000000c003';
  v_customer uuid;
  v_invoice uuid;
  v_journal uuid;
  v_orig_date date := date '2027-03-15';
  v_res jsonb;
  v_reversal uuid;
  v_reversal_date date;
  v_reversal_period uuid;
begin
  -- مستأجر ومستخدم وفترتين مفتوحتين: 2027 (فيها تاريخ القيد) و2028 (الأحدث)
  insert into public.tenants(id, name, slug)
  values (v_tenant, 'اختبار عكس الإشعار', 'test-credit-note-period');

  insert into auth.users(id, email, email_confirmed_at)
  values (v_user, 'credit-note-period@example.test', now())
  on conflict (id) do nothing;

  insert into public.profiles(id) values (v_user) on conflict (id) do nothing;
  insert into public.user_tenants(user_id, tenant_id, is_default) values (v_user, v_tenant, true);
  insert into public.user_roles(user_id, role, tenant_id) values (v_user, 'admin', v_tenant);

  insert into public.chart_of_accounts(tenant_id, code, name, account_type, normal_balance)
  values (v_tenant, 'T-RET', 'مرتجعات اختبار', 'revenue', 'debit') returning id into v_acct_d;
  insert into public.chart_of_accounts(tenant_id, code, name, account_type, normal_balance)
  values (v_tenant, 'T-AR', 'ذمم اختبار', 'asset', 'debit') returning id into v_acct_c;

  -- المستأجر الجديد بياخد فترة السنة الحالية من تريجر، فبنكمّل اللي ناقص بس.
  if not exists (
    select 1 from public.fiscal_periods fp
    where fp.tenant_id = v_tenant and v_orig_date between fp.start_date and fp.end_date
  ) then
    insert into public.fiscal_periods(tenant_id, name, start_date, end_date, status)
    values (v_tenant, 'اختبار 2027', date '2027-01-01', date '2027-12-31', 'open');
  end if;

  if not exists (
    select 1 from public.fiscal_periods fp
    where fp.tenant_id = v_tenant and date '2028-06-01' between fp.start_date and fp.end_date
  ) then
    insert into public.fiscal_periods(tenant_id, name, start_date, end_date, status)
    values (v_tenant, 'اختبار 2028', date '2028-01-01', date '2028-12-31', 'open');
  end if;

  -- فاتورة وفشل الإشعار: القيد الأصلي بيتعمل بإدخال مباشر، فمفيش مفاتيح ترحيل مطلوبة
  insert into public.customers(tenant_id, name)
  values (v_tenant, 'عميل اختبار الفترة') returning id into v_customer;

  insert into public.invoices(tenant_id, invoice_number, customer_id, invoice_date, status, total_amount, subtotal)
  values (v_tenant, 'TEST-INV-PERIOD', v_customer, v_orig_date, 'draft', 50, 50)
  returning id into v_invoice;

  insert into public.credit_notes(id, tenant_id, credit_note_number, invoice_id, customer_id, amount, status)
  values (v_cn, v_tenant, 'TEST-CN-PERIOD', v_invoice, v_customer, 50, 'confirmed');

  insert into public.journals(tenant_id, fiscal_period_id, journal_date, description,
                              source_type, source_id, created_by, is_posted)
  select v_tenant, fp.id, v_orig_date, 'قيد مرتجع اختبار', 'credit_note', v_cn, v_user, true
  from public.fiscal_periods fp
  where fp.tenant_id = v_tenant and v_orig_date between fp.start_date and fp.end_date
  returning id into v_journal;

  insert into public.journal_entries(tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  values (v_tenant, v_journal, v_acct_d, 1, 50, 0, 'مرتجع اختبار');
  insert into public.journal_entries(tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  values (v_tenant, v_journal, v_acct_c, 2, 0, 50, 'تخفيض ذمم اختبار');

  -- النداء تحت الاختبار
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
  v_res := public.reverse_journal_for_credit_note(v_cn);

  -- ١) الدالة لازم ترجّع نجاح
  if not coalesce((v_res->>'success')::boolean, false) then
    raise exception 'ASSERTION 1 FAILED: reverse_journal_for_credit_note رجعت %', v_res::text;
  end if;

  -- ٢) القيد العكسي موجود فعلًا
  v_reversal := (v_res->>'reversal_journal_id')::uuid;
  select j.journal_date, j.fiscal_period_id into v_reversal_date, v_reversal_period
  from public.journals j where j.id = v_reversal;
  if v_reversal_date is null then
    raise exception 'ASSERTION 2 FAILED: مفيش قيد عكسي بالمعرّف %', v_reversal;
  end if;

  -- ٣) القيد العكسي واقع في فترة 2027 — مش في الأحدث (2028)
  if not exists (
    select 1 from public.fiscal_periods fp
    where fp.id = v_reversal_period
      and fp.tenant_id = v_tenant
      and fp.start_date <= v_orig_date and fp.end_date >= v_orig_date
  ) then
    raise exception 'ASSERTION 3 FAILED: القيد العكسي بتاريخ % على فترة %، مش على فترة القيد الأصلي %',
      v_reversal_date, v_reversal_period, v_orig_date;
  end if;

  -- ٤) وتاريخ القيد جوه فترته
  if not exists (
    select 1 from public.fiscal_periods fp
    where fp.id = v_reversal_period and v_reversal_date between fp.start_date and fp.end_date
  ) then
    raise exception 'ASSERTION 4 FAILED: تاريخ القيد العكسي % بره فترته %', v_reversal_date, v_reversal_period;
  end if;

  raise notice 'PASS: عكس القيد وقع في فترة % بتاريخ % (الأصل %)', v_reversal_period, v_reversal_date, v_orig_date;
end $$;

rollback;
