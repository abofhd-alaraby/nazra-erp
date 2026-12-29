-- CORRECTIVE-236b — نقل رصيد المرتجعات من 4100 لـ4120
--
-- ده تصحيح لقرار محمد ٢٩ ديسمبر على حساب المرتجعات. الرجوع بقيد عكسي، مش بحذف.
--
-- **مش ميجريشن.** ملف تنفيذ يدوي بعد مراجعة الشريك. مش في supabase/migrations/
-- بقصد: الميجريشنز بتتنفّذ مع الدفع، وده بيكتب قيود على بيانات قائمة.
--
-- **الرقم مش في الملف.** بيتقرا من القاعدة وقت التشغيل، والمتوقع بييجي كمعامل.
-- الرقم الحقيقي بيتقال في قناة المراجعة، مش بيتكتب في ملف بيدخل ريبو.
--
-- التشغيل:
--   psql -d <db> \
--     -v expected_total=000000.00 \
--     -v expected_count=00 \
--     -v batch_ref=CORRECTIVE-236B \
--     -f CORRECTIVE-236b_sales_returns_4100_to_4120.sql
--
-- الضمانات:
--   · معامِلة واحدة: تنجح كلها أو ترجع كلها.
--   · idempotency: تشغيل تاني بيرمي ALREADY_APPLIED قبل أي كتابة.
--   · صفر ≠ نجاح: لو القاعدة فيها صفر والمتوقع مش صفر، بيرمي.
--   · القايمة مش الرقم: بيبني قايمة الـids، ويقارن عددها بالمتوقع، ويجمع مبالغها.
--   · مفيش فترة مقفولة على أي قيد داخل في التصحيح.
--   · القيود الأصلية: صفر UPDATE.
--   · فحص بعد التنفيذ على الرصيد الصافي (مدين - دائن): 4100 نقص، 4120 زاد، المجموع ثابت.

\set ON_ERROR_STOP on

begin;

create temp table _corr_params(expected_total numeric, expected_count int, batch_ref text) on commit drop;
insert into _corr_params values (
  :'expected_total'::numeric,
  :'expected_count'::int,
  :'batch_ref'
);

do $corr$
declare
  _p            record;
  _actual       numeric;
  _n            int;
  _ids          uuid[];
  _ids_text     text;
  _ten          uuid;
  _ten_amount   numeric;
  _ten_ids      uuid[];
  _j_id         uuid;
  _acc_4100     uuid;
  _acc_4120     uuid;
  _period       uuid;
  _year         int := extract(year from (now() at time zone 'Africa/Cairo'))::int;
  _b4100 numeric; _b4120 numeric; _a4100 numeric; _a4120 numeric;
  _total_before numeric; _total_after numeric;
  _closed int;
begin
  select * into _p from _corr_params;

  -- ١. idempotency: تشغيل تاني ممنوع
  if exists (select 1 from public.journals
              where source_type = 'correction'
                and description like '%' || _p.batch_ref || '%') then
    raise exception 'ALREADY_APPLIED: فيه قيد تصحيح موجود بالفعل بمرجع % — التصحيح مايتنفّذش مرتين', _p.batch_ref;
  end if;

  -- ٢. القايمة مش الرقم: نجمع الـids والعدد والمبلغ مع بعض
  select coalesce(sum(je.debit_amount), 0),
         count(distinct j.id),
         array_agg(distinct j.id order by j.id)
    into _actual, _n, _ids
    from public.journals j
    join public.journal_entries je on je.journal_id = j.id
    join public.chart_of_accounts c on c.id = je.account_id
   where j.source_type = 'credit_note' and c.code = '4100';

  -- ٣. صفر مش نجاح
  if _n = 0 or _actual = 0 then
    raise exception 'NOTHING_FOUND: القاعدة فيها % قيد بمبلغ % — والملف متوقع % على % قيد. صفر مش «مفيش حاجة»، صفر معناه الاستعلام مش لاقي حاجة',
      _n, _actual, _p.expected_total, _p.expected_count;
  end if;

  if _n <> _p.expected_count then
    raise exception 'CORRECTIVE_COUNT_MISMATCH: القاعدة فيها % قيد والملف متوقع % — القايمة هي الدليل مش الرقم',
      _n, _p.expected_count;
  end if;

  if _actual <> _p.expected_total then
    raise exception 'CORRECTIVE_AMOUNT_MISMATCH: القاعدة فيها % والملف متوقع % — مش بكتب حاجة',
      _actual, _p.expected_total;
  end if;

  -- ٤. مفيش فترة مقفولة على أي قيد داخل في التصحيح
  select count(*) into _closed
    from public.journals j
    join public.fiscal_periods fp on fp.id = j.fiscal_period_id
   where j.source_type = 'credit_note' and fp.is_closed;
  if _closed > 0 then
    raise exception 'CORRECTIVE_CLOSED_PERIOD: % قيد مرتجع على فترة مقفولة — محتاج قرار محاسبي', _closed;
  end if;

  select string_agg(x::text, ', ' order by x) into _ids_text from unnest(_ids) x;

  -- ٥. لكل شركة قيدها التصحيحي
  for _ten in
    select distinct j.tenant_id
      from public.journals j
      join public.journal_entries je on je.journal_id = j.id
      join public.chart_of_accounts c on c.id = je.account_id
     where j.source_type = 'credit_note' and c.code = '4100'
     order by 1
  loop
    select coalesce(sum(je.debit_amount), 0), array_agg(distinct j.id order by j.id)
      into _ten_amount, _ten_ids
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
     where tenant_id = _ten and not is_closed
       and start_date <= current_date and end_date >= current_date
     order by start_date desc limit 1;
    if _period is null then
      raise exception 'CORRECTIVE_NO_OPEN_PERIOD: مفيش فترة مفتوحة بتغطي النهاردة للشركة %', _ten;
    end if;

    -- الرصيد الصافي، مش مجموع المدين: القيد بيدين 4120 وبيداين 4100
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
       'قيد تصحيحي ' || _p.batch_ref || ': نقل مدين مرتجعات المبيعات من 4100 لـ4120. '
         || 'المرتجعات الأصلية (' || array_length(_ten_ids,1) || '): '
         || (select string_agg(x::text, ', ' order by x) from unnest(_ten_ids) x),
       true, now(), null, 'correction', _ten_ids[1], _ten_amount, _ten_amount)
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

    raise notice 'شركة %: مبلغ % · 4100 من % لـ% · 4120 من % لـ% · المجموع % ثابت · قيد التصحيح %',
      _ten, _ten_amount, _b4100, _a4100, _b4120, _a4120, _total_after, _j_id;
  end loop;

  raise notice 'التصحيح خلص: % قيد مرتجع، المبلغ %، المرجع %', _n, _actual, _p.batch_ref;
  raise notice 'القيود الأصلية: %', _ids_text;
end
$corr$;

commit;
