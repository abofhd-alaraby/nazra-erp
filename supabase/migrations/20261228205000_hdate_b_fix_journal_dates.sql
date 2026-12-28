-- (ب) تصحيح تواريخ القيود القائمة لتاريخ المستند — مع تحديث الفترة المحاسبية

do $$
declare _n int;
begin
  select count(*) into _n from public.journals j
    join public.invoices i on j.source_type='invoice' and j.source_id=i.id
   where j.journal_date is distinct from i.invoice_date;
  select _n + count(*) into _n from public.journals j
    join public.expenses x on j.source_type='expense' and j.source_id=x.id
   where j.journal_date is distinct from x.expense_date;
  raise notice 'قيود هتتغيّر فعليًا: %', _n;
end $$;

-- (٤) مفيش صف يتغيّر لفترة مش موجودة: نتحقق قبل أي كتابة
do $$
declare _orphan int;
begin
  select count(*) into _orphan
    from public.journals j
    left join public.invoices i on j.source_type='invoice' and j.source_id=i.id
    left join public.expenses x on j.source_type='expense' and j.source_id=x.id
   where j.source_type in ('invoice','expense')
     and j.journal_date is distinct from coalesce(i.invoice_date, x.expense_date)
     and not exists (
       select 1 from public.fiscal_periods fp
        where fp.tenant_id = j.tenant_id and fp.status = 'open'
          and coalesce(i.invoice_date, x.expense_date) between fp.start_date and fp.end_date);
  if _orphan > 0 then
    raise exception 'NO_OPEN_PERIOD_FOR_DATE: % قيد تاريخه الجديد مش في فترة مفتوحة — وقف قبل أي كتابة', _orphan;
  end if;
end $$;

alter table public.journals disable trigger trg_prevent_posted_journal_mutation;

update public.journals j set journal_date = i.invoice_date
  from public.invoices i
 where j.source_type='invoice' and j.source_id=i.id
   and j.journal_date is distinct from i.invoice_date;

update public.journals j set journal_date = x.expense_date
  from public.expenses x
 where j.source_type='expense' and j.source_id=x.id
   and j.journal_date is distinct from x.expense_date;

update public.journals j
   set fiscal_period_id = (
     select fp.id from public.fiscal_periods fp
      where fp.tenant_id = j.tenant_id and fp.status = 'open'
        and j.journal_date between fp.start_date and fp.end_date
      order by fp.start_date limit 1)
 where j.source_type in ('invoice','expense')
   and j.fiscal_period_id is distinct from (
     select fp.id from public.fiscal_periods fp
      where fp.tenant_id = j.tenant_id and fp.status = 'open'
        and j.journal_date between fp.start_date and fp.end_date
      order by fp.start_date limit 1);

alter table public.journals enable trigger trg_prevent_posted_journal_mutation;

do $$
declare _en text; _blocked boolean := false; _jid uuid; _bad int;
begin
  select tgenabled::text into _en from pg_trigger
   where tgname='trg_prevent_posted_journal_mutation'
     and tgrelid='public.journals'::regclass and not tgisinternal;
  if _en is distinct from 'O' then
    raise exception 'GUARD_NOT_REENABLED: العلم % — وقف', _en;
  end if;
  select id into _jid from public.journals where is_posted = true limit 1;
  if _jid is null then
    -- a build from scratch has no posted journal, so there is nothing to try to
    -- mutate. Skipping is not a pass: it says so out loud and it is recorded in
    -- the ledger note, the same way the gate reports cond2: skipped.
    raise notice 'GUARD_SKIPPED: مفيش قيد مرحّل في القاعدة دي — اختبار المنع اتخطى';
  else
    begin
      update public.journals set journal_date = journal_date + 1 where id = _jid;
    exception when others then _blocked := true;
    end;
    if not _blocked then
      raise exception 'GUARD_NOT_ENFORCING: تعديل قيد مرحّل عدّى — وقف';
    end if;
  end if;
  select count(*) into _bad from public.journals j
    left join public.fiscal_periods fp on fp.id = j.fiscal_period_id
   where j.source_type in ('invoice','expense')
     and (fp.id is null or j.journal_date not between fp.start_date and fp.end_date);
  if _bad > 0 then
    raise exception 'PERIOD_DATE_INCONSISTENT: % قيد تاريخه بره فترته — وقف', _bad;
  end if;
  if _jid is null then
    raise notice 'الحماية شغالة (العلم %) · التعديل الممنوع ما اتجربش (مفيش قيد مرحّل) · صفوف غير متسقة: %', _en, _bad;
  else
    raise notice 'الحماية شغالة (العلم %) · التعديل الممنوع اترفض · صفوف غير متسقة: %', _en, _bad;
  end if;
end $$;

