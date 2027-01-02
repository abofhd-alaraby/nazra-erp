-- حارس واحد لكل مستند، على مستوى الجدول كله.
--
-- الحارس الموجود دلوقتي جزئي: ux_journals_expense_source بيغطي source_type='expense' بس
-- (20270101230000). باقي الأنواع — invoice · purchase_invoice · payment · goods_receipt ·
-- delivery_note · credit_note · credit_note_inventory · opening_balance — مفيش عليها أي
-- حارس، فكاتبين مختلفين يقدروا يكتبوا قيدين لنفس المستند ومحدش يمنعهم.
--
-- الحارس هنا معمّم على الجدول كله. مفيش DROP للفهرست الجزئي (ux_journals_expense_source)؛
-- فيه DROP لـidx_journals_source لأنه بقى مكرّر حرفيًا بعد الفهرست الفريد.
--
-- قيود العكس مش بتتصادم: create_journal_reversal بيكتب source_type='reversal' و
-- source_id = معرّف القيد الأصلي، مش معرّف المستند، وكل قيد بيتعكس مرة واحدة بس
-- (الحارس في الدالة نفسها: reversed_by_journal_id IS NOT NULL).

-- 1. الفحص قبل الإنشاء: البناء يفشل لو فيه تكرار، ومش بيفشل بالاسم بس.
do $$
declare
  dup_groups       int;
  null_source_type int;
  sample           text;
begin
  select count(*) into dup_groups
  from (
    select source_type, source_id
    from public.journals
    where source_id is not null
    group by 1, 2
    having count(*) > 1
  ) d;

  if dup_groups > 0 then
    select string_agg(
             format('%s / %s ×%s', coalesce(source_type, '<null>'), source_id, c),
             ' · ' order by c desc
           )
      into sample
    from (
      select source_type, source_id, count(*) as c
      from public.journals
      where source_id is not null
      group by 1, 2
      having count(*) > 1
      order by count(*) desc
      limit 5
    ) s;

    raise exception using
      errcode = 'unique_violation',
      message = format(
        'الفهرست الفريد ماتعملش: journals(source_type, source_id) فيه %s مجموعة مكرّرة. أمثلة: %s',
        dup_groups, coalesce(sample, '(مفيش عيّنة)')
      ),
      hint = 'افحص التكرار: select source_type, source_id, count(*) from public.journals where source_id is not null group by 1,2 having count(*) > 1;';
  end if;

  -- source_type فاضي بيكسر الحارس: (NULL, 'doc') مرتين بيعدّوا، لأن الـnulls متمايزة في
  -- فهرست btree الفريد. الفحص بيفشل البناء لو فيه صف واحد بالشكل ده قبل ما نلزم العمود.
  select count(*) into null_source_type
  from public.journals
  where source_type is null;

  if null_source_type > 0 then
    raise exception using
      errcode = 'not_null_violation',
      message = format(
        'مش هنلزم source_type بـNOT NULL: فيه %s صف في journals.source_type فاضي، والحارس بيسيبهم بره',
        null_source_type
      ),
      hint = 'افحص: select id, journal_number, source_id from public.journals where source_type is null;';
  end if;
end $$;

-- 2. إلزام source_type قبل الفهرست: العمود الفاضي بيسيب الصفوف بره الحارس.
--    كل الكاتبان على المنشورة (١٣ دالة + create-journal) بيكتبوا source_type،
--    و٠ صف على المنصورة فاضي — فالإلزام بيمشي نضيف وبيسدّ الخرم من أصله.
alter table public.journals alter column source_type set not null;

-- 3. الحارس.
create unique index if not exists ux_journals_source_document
  on public.journals (source_type, source_id);

-- 4. الفهرست غير الفريد اللي على نفس العمودين بقى مكرّر حرفيًا بعد اللي فوق: نفس المفتاح
--    بلا قيد، وتكلفته كتابة على كل صف بلا أي فايدة. بيتشال في نفس الحزمة.
--    ux_journals_expense_source مش داخل هنا: بيغطي صفوف المصروف بس، ومش مكرّر لنفس السبب
--    اللي بيخلي الفهرست الجديد مش بديل عنه في حالة المصروف وحدها.
drop index if exists public.idx_journals_source;

comment on index public.ux_journals_source_document is
  'قيد واحد لكل مستند مصدر، لكل الأنواع. القيود اليدوية (source_id فاضي) مش متأثرة: الـnulls متمايزة في فهرست btree الفريد.';
