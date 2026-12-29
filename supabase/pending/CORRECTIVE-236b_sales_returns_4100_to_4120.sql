-- CORRECTIVE-236b — نقل رصيد المرتجعات من 4100 لـ4120
--
-- ده تصحيح لقرار محمد ٢٩ ديسمبر على حساب المرتجعات. الرجوع بقيد عكسي، مش بحذف.
--
-- **مش ميجريشن.** ده ملف تنفيذ يدوي بعد مراجعة الشريك. مش في supabase/migrations/
-- بقصد: الميجريشنز بتتنفّذ مع الدفع، وده بيكتب قيود على بيانات قائمة.
--
-- الشكل:
--   · معامِلة واحدة: تنجح كلها أو ترجع كلها.
--   · الرقم بيتقرا من القاعدة وقت التشغيل، مش مكتوب في الملف.
--   · بيتحقق إنه = المتوقع ± صفر. لو مختلف، بيرمي ومش بيكتب.
--   · بيتحقق إن مفيش فترة مقفولة على أي قيد داخل في التصحيح. لو فيه، بيرمي.
--   · القيد التصحيحي: مدين 4120 / دائن 4100، بتاريخ التصحيح، بمرجع للقيود الأصلية.
--   · القيود الأصلية: صفر UPDATE.
--   · فحص بعد التنفيذ: 4100 نقص بالمبلغ، 4120 زاد بنفسه، والمجموع الكلي ما اتغيرش.
--     أي اختلاف = raise، والـrollback بيرجّع كل حاجة.
--
-- التشغيل:
--   psql -d <db> -v expected_total=301265.00 -f CORRECTIVE-236b_sales_returns_4100_to_4120.sql

\set ON_ERROR_STOP on

begin;

-- psql مش بيستبدل المتغيرات جوه الـdollar-quoted block، فالمتغير بيتقرا هنا
-- ويتحط في جدول مؤقت، والبلوك بيقراه من الجدول.
create temp table _corr_params(expected numeric) on commit drop;
insert into _corr_params values (:'expected_total'::numeric);

do $corr$
declare
  _expected numeric;
  _actual   numeric;
  _n_journals int;
  _closed   int;
  _ten      uuid;
  _ten_amount numeric;
  _ten_journals uuid[];
  _j_id     uuid;
  _acc_4100 uuid;
  _acc_4120 uuid;
  _period   uuid;
  _year     int := extract(year from (now() at time zone 'Africa/Cairo'))::int;
  _total_before numeric;
  _total_after  numeric;
  _b4100 numeric; _b4120 numeric; _a4100 numeric; _a4120 numeric;
  _ids text;
begin
  select expected into _expected from _corr_params;

  -- ١. الرقم الحقيقي من القاعدة
  select coalesce(sum(je.debit_amount), 0), count(distinct j.id)
    into _actual, _n_journals
    from public.journals j
    join public.journal_entries je on je.journal_id = j.id
    join public.chart_of_accounts c on c.id = je.account_id
   where j.source_type = 'credit_note' and c.code = '4100';

  if _actual = 0 then
    raise notice 'مفيش مرتجعات مرحّلة على 4100 — مفيش حاجة تتصحح';
    return;
  end if;

  if _actual <> _expected then
    raise exception 'CORRECTIVE_AMOUNT_MISMATCH: القاعدة فيها % والملف متوقع % — مش بكتب حاجة',
      _actual, _expected;
  end if;

  -- ٢. مفيش فترة مقفولة على أي قيد داخل في التصحيح
  select count(*) into _closed
    from public.journals j
    join public.fiscal_periods fp on fp.id = j.fiscal_period_id
   where j.source_type = 'credit_note' and fp.is_closed;
  if _closed > 0 then
    raise exception 'CORRECTIVE_CLOSED_PERIOD: % قيد مرتجع على فترة مقفولة — محتاج قرار محاسبي', _closed;
  end if;

  -- ٣. لكل شركة قيدها التصحيحي
  for _ten in
    select distinct j.tenant_id from public.journals j
      join public.journal_entries je on je.journal_id = j.id
      join public.chart_of_accounts c on c.id = je.account_id
     where j.source_type = 'credit_note' and c.code = '4100'
     order by 1
  loop
    select coalesce(sum(je.debit_amount), 0),
           array_agg(distinct j.id order by j.id)
      into _ten_amount, _ten_journals
      from public.journals j
      join public.journal_entries je on je.journal_id = j.id
      join public.chart_of_accounts c on c.id = je.account_id
     where j.tenant_id = _ten and j.source_type = 'credit_note' and c.code = '4100';

    if _ten_amount = 0 then continue; end if;

    select id into _acc_4100 from public.chart_of_accounts where tenant_id = _ten and code = '4100';
    select id into _acc_4120 from public.chart_of_accounts where tenant_id = _ten and code = '4120';
    if _acc_4100 is null or _acc_4120 is null then
      raise exception 'CORRECTIVE_ACCOUNT_MISSING: شركة % ناقصة 4100 أو 4120', _ten;
    end if;

    select id into _period from public.fiscal_periods
     where tenant_id = _ten
       and not is_closed
       and start_date <= current_date and end_date >= current_date
     order by start_date desc limit 1;
    if _period is null then
      raise exception 'CORRECTIVE_NO_OPEN_PERIOD: مفيش فترة مفتوحة بتغطي النهاردة للشركة %', _ten;
    end if;

    select string_agg(x::text, ', ' order by x) into _ids from unnest(_ten_journals) x;

    -- الرصيد الصافي (مدين - دائن)، مش مجموع المدين: القيد التصحيحي بيدين 4120
    -- وبيداين 4100، فمجموع المدين على 4100 ما بيتغيرش — الرصيد هو اللي بيتغير.
    select coalesce(sum(je.debit_amount - je.credit_amount), 0) into _b4100
      from public.journal_entries je where je.account_id = _acc_4100;
    select coalesce(sum(je.debit_amount - je.credit_amount), 0) into _b4120
      from public.journal_entries je where je.account_id = _acc_4120;
    select coalesce(sum(je.debit_amount - je.credit_amount), 0) into _total_before
      from public.journal_entries je join public.journals j2 on j2.id = je.journal_id
     where j2.tenant_id = _ten;

    insert into public.journals
      (tenant_id, fiscal_period_id, journal_number, journal_date, description,
       is_posted, posted_at, created_by, source_type, source_id, total_debit, total_credit)
    values
      (_ten, _period, public.next_doc_number(_ten, 'JRN', _year), current_date,
       'قيد تصحيحي 236ب: نقل مدين مرتجعات المبيعات من 4100 لـ4120. المرتجعات الأصلية: ' || _ids,
       true, now(), null, 'correction', _ten_journals[1], _ten_amount, _ten_amount)
    returning id into _j_id;

    insert into public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
    values
      (_ten, _j_id, _acc_4120, 1, _ten_amount, 0, 'تصحيح 236ب: مرتجعات على حسابها'),
      (_ten, _j_id, _acc_4100, 2, 0, _ten_amount, 'تصحيح 236ب: إخراج المرتجعات من حساب الإيراد');

    select coalesce(sum(je.debit_amount - je.credit_amount), 0) into _a4100
      from public.journal_entries je where je.account_id = _acc_4100;
    select coalesce(sum(je.debit_amount - je.credit_amount), 0) into _a4120
      from public.journal_entries je where je.account_id = _acc_4120;
    select coalesce(sum(je.debit_amount - je.credit_amount), 0) into _total_after
      from public.journal_entries je join public.journals j2 on j2.id = je.journal_id
     where j2.tenant_id = _ten;

    if round(_a4100, 2) <> round(_b4100 - _ten_amount, 2) then
      raise exception 'CORRECTIVE_POSTCHECK: 4100 قبل % بعد % والمتوقع %', _b4100, _a4100, _b4100 - _ten_amount;
    end if;
    if round(_a4120, 2) <> round(_b4120 + _ten_amount, 2) then
      raise exception 'CORRECTIVE_POSTCHECK: 4120 قبل % بعد % والمتوقع %', _b4120, _a4120, _b4120 + _ten_amount;
    end if;
    if round(_total_after, 2) <> round(_total_before, 2) then
      raise exception 'CORRECTIVE_TOTAL_CHANGED: المجموع الكلي للدليل اتغير من % لـ%', _total_before, _total_after;
    end if;

    raise notice 'شركة %: مبلغ % · 4100 من % لـ% · 4120 من % لـ% · المجموع % ثابت',
      _ten, _ten_amount, _b4100, _a4100, _b4120, _a4120, _total_after;
  end loop;

  raise notice 'التصحيح خلص: % قيد مرتجع، المبلغ %', _n_journals, _actual;
end
$corr$;

commit;
