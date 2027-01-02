-- اختبار: الفهرست الفريد على journals(source_type, source_id) موجود، وبيمنع، وبيسيب الـnulls.
--
-- قبل الميجريشن: الكتابة التانية لنفس المستند بتنجح، فالاختبار بيفشل عند أول تأكيد.
-- بعدها: بترمي unique_violation (23505)، والقيد اليدوي (source_id فاضي) بيتكرر عادي.
--
-- التشغيل: psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/test_journals_source_document_unique.sql

begin;

select set_config('request.headers', '{}', true);
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111","role":"authenticated"}', true);

do $$
declare
  t        uuid := 'a0000000-0000-0000-0000-000000000001';
  per      uuid;
  doc_a    uuid := '99999999-0000-0000-0000-00000000000a';
  doc_b    uuid := '99999999-0000-0000-0000-00000000000b';
  j        uuid;
  idx      text;
  caught   text;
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

  -- الحارس الجزئي القديم ما اتشالش.
  if not exists (select 1 from pg_indexes
                  where schemaname='public' and tablename='journals'
                    and indexname='ux_journals_expense_source') then
    raise exception 'فشل: ux_journals_expense_source اتشال، والميجريشن مش المفروض تحذفه';
  end if;

  select id into per from public.fiscal_periods where tenant_id = t order by start_date limit 1;
  if per is null then
    insert into public.fiscal_periods (name, start_date, end_date, tenant_id, status)
    values ('اختبار الفهرست الفريد', date '2027-01-01', date '2027-12-31', t, 'open')
    returning id into per;
  end if;

  -- القيد الأول للمستند A.
  insert into public.journals (tenant_id, fiscal_period_id, journal_number, journal_date,
                               description, source_type, source_id, total_debit, total_credit)
  values (t, per, 'T-UNIQ-1', date '2027-01-02', 'اختبار الفهرست الفريد', 'invoice', doc_a, 100, 100)
  returning id into j;
  if j is null then
    raise exception 'فشل: القيد الأول ماتكتبش';
  end if;

  -- التاني لنفس المستند: لازم يترفض بـ23505.
  caught := null;
  begin
    insert into public.journals (tenant_id, fiscal_period_id, journal_number, journal_date,
                                 description, source_type, source_id, total_debit, total_credit)
    values (t, per, 'T-UNIQ-2', date '2027-01-02', 'تكرار', 'invoice', doc_a, 100, 100);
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
  values (t, per, 'T-UNIQ-3', date '2027-01-02', 'مستند مختلف', 'invoice', doc_b, 50, 50);

  -- قيدين يدويين بلا مصدر: لازم يعدّوا الاتنين (الـnulls متمايزة).
  insert into public.journals (tenant_id, fiscal_period_id, journal_number, journal_date,
                               description, source_type, source_id, total_debit, total_credit)
  values (t, per, 'T-UNIQ-4', date '2027-01-02', 'يدوي 1', 'manual', null, 10, 10);
  insert into public.journals (tenant_id, fiscal_period_id, journal_number, journal_date,
                               description, source_type, source_id, total_debit, total_credit)
  values (t, per, 'T-UNIQ-5', date '2027-01-02', 'يدوي 2', 'manual', null, 10, 10);

  -- source_type فاضي: لازم يترفض بـ23502، لأن الفهرست بيسيبه بره لو عدّى.
  caught := null;
  begin
    insert into public.journals (tenant_id, fiscal_period_id, journal_number, journal_date,
                                 description, source_type, source_id, total_debit, total_credit)
    values (t, per, 'T-UNIQ-6', date '2027-01-02', 'بلا نوع', null, doc_b, 10, 10);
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
