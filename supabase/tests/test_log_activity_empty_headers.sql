-- اختبار انحدار: الكتابة على جدول عليه تريجر log_activity بتشتغل لما request.headers
-- تكون سلسلة فاضية.
--
-- العيب اللي بيقفله: log_activity بتعمل current_setting('request.headers', true)::json،
-- والإعداد ده في جلسة عادية موجود وقيمته '' مش NULL، فـ''::json بترمي
-- invalid input syntax for type json وتمنع الكتابة.
--
-- قبل الميجريشن: قيد العكس مش بيتعمل — النداء بيرمي invalid input syntax for type json.
-- بعدها: قيد عكسي مرحّل ومتوازن بسطوره وحركته، وأي كتابة تانية على جدول مدقَّق بتعدّي.
--
-- التشغيل: psql -q -v ON_ERROR_STOP=1 -d <build> -f supabase/tests/test_log_activity_empty_headers.sql

begin;

select set_config('request.headers', '{}', true);
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111","role":"authenticated"}', true);

do $$
declare
  t uuid := 'a0000000-0000-0000-0000-000000000001';
  a1 uuid; a2 uuid; j uuid; rev uuid;
  d numeric; c numeric; n int; rev_rows int; flagged boolean; cust int;
begin
  select id into a1 from public.chart_of_accounts where tenant_id = t order by code limit 1;
  select id into a2 from public.chart_of_accounts where tenant_id = t order by code offset 1 limit 1;
  if a1 is null or a2 is null then
    raise exception 'ASSERT SETUP: محتاج حسابين على الأقل للشركة %', t;
  end if;

  insert into public.journals(tenant_id,fiscal_period_id,journal_date,description,source_type,created_by,is_posted,total_debit,total_credit)
  select t, fp.id, current_date, 'قيد اختبار عكس', 'test', auth.uid(), false, 200, 200
    from public.fiscal_periods fp
   where fp.tenant_id = t and fp.is_closed is not true
     and current_date between fp.start_date and fp.end_date
   limit 1
  returning id into j;
  if j is null then raise exception 'ASSERT SETUP: مفيش فترة مفتوحة للشركة %', t; end if;

  insert into public.journal_entries(tenant_id,journal_id,account_id,line_number,debit_amount,credit_amount,memo)
  values (t,j,a1,1,200,0,'مدين'), (t,j,a2,2,0,200,'دائن');
  update public.journals set is_posted = true where id = j;

  -- من هنا: الهيدرز فاضية — ده اللي كان بيكسر التريجر
  perform set_config('request.headers', '', true);

  rev := public.create_journal_reversal(j, 'عكس اختباري للتحقق', current_date);

  if rev is null then raise exception 'ASSERT 1: مفيش قيد عكسي'; end if;
  if not exists (select 1 from public.journals where id = rev) then
    raise exception 'ASSERT 1: القيد العكسي % مش موجود', rev; end if;
  if not (select is_posted from public.journals where id = rev) then
    raise exception 'ASSERT 1: القيد العكسي مش مرحّل'; end if;

  select coalesce(sum(debit_amount),0), coalesce(sum(credit_amount),0), count(*)
    into d, c, n from public.journal_entries where journal_id = rev;
  if d <> 200 or c <> 200 then raise exception 'ASSERT 2: العكسي غير متوازن % / %', d, c; end if;
  if n <> 2 then raise exception 'ASSERT 2: العكسي % سطر مش 2', n; end if;

  select reversed_by_journal_id = rev into flagged from public.journals where id = j;
  if not coalesce(flagged,false) then raise exception 'ASSERT 3: القيد الأصلي مش معلَّم كمعكوس'; end if;

  select count(*) into rev_rows from public.journal_reversals where original_journal_id = j;
  if rev_rows < 1 then raise exception 'ASSERT 3: مفيش صف في journal_reversals'; end if;

  -- مسار تاني بيستخدم نفس التريجر: الكتابة على customers لازم تعدّي بالهيدرز الفاضية
  insert into public.customers(tenant_id, name) values (t, 'عميل اختبار التريجر');
  update public.customers set name = 'عميل اختبار التريجر 2' where tenant_id = t;
  get diagnostics cust = row_count;
  if cust < 1 then raise exception 'ASSERT 4: تحديث customers ما أثرش على أي صف'; end if;

  raise notice 'PASS: قيد عكسي % متوازن 200/200 بسطرين · الأصل معلَّم · journal_reversals=% · customers rows=%',
    rev, rev_rows, cust;
end $$;

rollback;
