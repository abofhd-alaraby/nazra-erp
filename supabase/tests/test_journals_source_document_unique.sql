-- اختبار: الفهرست الفريد على journals(source_type, source_id) موجود، وبيمنع، وبيسيب الـnulls.
--
-- قبل الميجريشن: الكتابة التانية لنفس المستند بتنجح، فالاختبار بيفشل عند أول تأكيد.
-- بعدها: بترمي unique_violation (23505)، والقيد اليدوي (source_id فاضي) بيتكرر عادي.
--
-- التشغيل (التوقع من قراءة pg_indexes قبل التطبيق، مش بعده):
--   psql "$DB_URL" -v ON_ERROR_STOP=1 \
--        -c "select set_config('nazra.expect_expense_source_idx','no',false)" \
--        -f supabase/tests/test_journals_source_document_unique.sql

begin;

select set_config('request.headers', '{}', true);
-- الهوية: مستخدم حقيقي من الشركة لو موجود. على قاعدة فيها حارس حساب (get_current_tenant
-- بيرمي ACCOUNT_INACTIVE على مستخدم مش موجود) الهوية الوهمية بتوقف الاختبار عند تريجر
-- مالهوش علاقة بالفهرست.
select set_config(
  'request.jwt.claims',
  json_build_object(
    'sub', coalesce(
      (select user_id::text from public.user_tenants
        where tenant_id = 'a0000000-0000-0000-0000-000000000001'
        limit 1),
      '11111111-1111-1111-1111-111111111111'
    ),
    'role', 'authenticated'
  )::text,
  true
);

do $$
declare
  t        uuid := 'a0000000-0000-0000-0000-000000000001';
  per      uuid;
  per_from date;
  per_to   date;
  jdate    date;
  doc_a    uuid := '99999999-0000-0000-0000-00000000000a';
  doc_b    uuid := '99999999-0000-0000-0000-00000000000b';
  j        uuid;
  idx      text;
  caught   text;
  expect   text;
begin
  -- فهرس موجود بالتعريف الصح؟
  select indexdef into idx from pg_indexes
   where schemaname = 'public' and tablename = 'journals'
     and indexname = 'ux_journals_source_document';
  if idx is null then
    raise exception 'فشل: الفهرست ux_journals_source_document مش موجود على public.journals';
  end if;
  if idx not ilike 'CREATE UNIQUE INDEX%' or idx not ilike '%(source_type, source_id)%' then
    raise exception 'فشل: تعريف الفهرست مش زي المتوقع: %', idx;
  end if;

  -- الفهرست غير الفريد المكرّر لازم يكون اتشال في نفس الحزمة.
  if exists (select 1 from pg_indexes
              where schemaname='public' and tablename='journals'
                and indexname='idx_journals_source') then
    raise exception 'فشل: idx_journals_source لسه موجود، والميجريشن المفروض يشيله';
  end if;

  -- الحارس الجزئي القديم: التوقع بيتحدد من برّه، من قراءة pg_indexes *قبل* التطبيق.
  -- قراءة الحالة الحالية مش دليل: «مش موجود» بعد التطبيق معناها إما «ما كانش موجود»
  -- أو «الميجريشن حذفه» — والاتنين مش زي بعض.
  expect := nullif(current_setting('nazra.expect_expense_source_idx', true), '');
  if expect is null then
    raise exception 'فشل: التوقع مش متحدد. مرّر set_config(''nazra.expect_expense_source_idx'', ''yes''|''no'', false) قبل تشغيل الاختبار — القيمة من pg_indexes قبل التطبيق';
  end if;
  if expect not in ('yes', 'no') then
    raise exception 'فشل: التوقع لازم يكون yes أو no، وجاني: %', expect;
  end if;

  if expect = 'yes' then
    if not exists (select 1 from pg_indexes
                    where schemaname='public' and tablename='journals'
                      and indexname='ux_journals_expense_source') then
      raise exception 'فشل: التوقع إن ux_journals_expense_source كان موجود قبل التطبيق، ومش موجود بعده — يعني الميجريشن حذفه';
    end if;
    if not exists (select 1 from pg_indexes
                    where schemaname='public' and tablename='journals'
                      and indexname='ux_journals_expense_source'
                      and indexdef ilike '%UNIQUE%'
                      and indexdef ilike '%WHERE%') then
      raise exception 'فشل: ux_journals_expense_source موجود لكن تعريفه الجزئي-الفريد اتغيّر';
    end if;
  else
    if exists (select 1 from pg_indexes
                where schemaname='public' and tablename='journals'
                  and indexname='ux_journals_expense_source') then
      raise exception 'فشل: التوقع إن ux_journals_expense_source ما كانش موجود قبل التطبيق، وهو موجود بعده — يعني الميجريشن أنشأه';
    end if;
  end if;

  -- الفترة المالية: اللي بتغطي 2027-01-02 لو موجودة، وإلا الأحدث. وتاريخ القيد بيتحسب
  -- جوّا الفترة المختارة — تريجر enforce_fiscal_period_open بيرفض تاريخ برّاها.
  select id, start_date, end_date into per, per_from, per_to
  from public.fiscal_periods
  where tenant_id = t
  order by (start_date <= date '2027-01-02' and end_date >= date '2027-01-02') desc,
           start_date desc
  limit 1;

  if per is null then
    insert into public.fiscal_periods (name, start_date, end_date, tenant_id, status)
    values ('اختبار الفهرست الفريد', date '2027-01-01', date '2027-12-31', t, 'open')
    returning id, start_date, end_date into per, per_from, per_to;
  end if;

  jdate := least(greatest(per_from, date '2027-01-02'), per_to);

  -- القيد الأول للمستند A.
  insert into public.journals (tenant_id, fiscal_period_id, journal_number, journal_date,
                               description, source_type, source_id, total_debit, total_credit)
  values (t, per, 'T-UNIQ-1', jdate, 'اختبار الفهرست الفريد', 'invoice', doc_a, 100, 100)
  returning id into j;
  if j is null then
    raise exception 'فشل: القيد الأول ماتكتبش';
  end if;

  -- التاني لنفس المستند: لازم يترفض بـ23505.
  caught := null;
  begin
    insert into public.journals (tenant_id, fiscal_period_id, journal_number, journal_date,
                                 description, source_type, source_id, total_debit, total_credit)
    values (t, per, 'T-UNIQ-2', jdate, 'تكرار', 'invoice', doc_a, 100, 100);
  exception when others then
    caught := sqlstate;
  end;
  if caught is null then
    raise exception 'فشل: التكرار على نفس المستند عدّى — الحارس مش شغّال';
  end if;
  if caught <> '23505' then
    raise exception 'فشل: التكرار اترفض بكود غلط: % (المتوقع 23505)', caught;
  end if;

  -- مستند تاني بنفس النوع: لازم يعدّي.
  insert into public.journals (tenant_id, fiscal_period_id, journal_number, journal_date,
                               description, source_type, source_id, total_debit, total_credit)
  values (t, per, 'T-UNIQ-3', jdate, 'مستند مختلف', 'invoice', doc_b, 50, 50);

  -- قيدين يدويين بلا مصدر: لازم يعدّوا الاتنين (الـnulls متمايزة).
  insert into public.journals (tenant_id, fiscal_period_id, journal_number, journal_date,
                               description, source_type, source_id, total_debit, total_credit)
  values (t, per, 'T-UNIQ-4', jdate, 'يدوي 1', 'manual', null, 10, 10);
  insert into public.journals (tenant_id, fiscal_period_id, journal_number, journal_date,
                               description, source_type, source_id, total_debit, total_credit)
  values (t, per, 'T-UNIQ-5', jdate, 'يدوي 2', 'manual', null, 10, 10);

  -- source_type فاضي: لازم يترفض بـ23502، لأن الفهرست بيسيبه بره لو عدّى.
  caught := null;
  begin
    insert into public.journals (tenant_id, fiscal_period_id, journal_number, journal_date,
                                 description, source_type, source_id, total_debit, total_credit)
    values (t, per, 'T-UNIQ-6', jdate, 'بلا نوع', null, doc_b, 10, 10);
  exception when others then
    caught := sqlstate;
  end;
  if caught is null then
    raise exception 'فشل: source_type فاضي عدّى — الخرم لسه مفتوح';
  end if;
  if caught <> '23502' then
    raise exception 'فشل: source_type فاضي اترفض بكود غلط: % (المتوقع 23502)', caught;
  end if;

  -- والكتالوج بيقول إن العمود مش nullable.
  if exists (select 1 from information_schema.columns
              where table_schema='public' and table_name='journals'
                and column_name='source_type' and is_nullable='YES') then
    raise exception 'فشل: journals.source_type لسه بيقبل NULL';
  end if;

  raise notice 'نجح: الفهرست موجود، والتكرار اترفض بـ23505، واليدوي اتكرر عادي';
end $$;

rollback;
