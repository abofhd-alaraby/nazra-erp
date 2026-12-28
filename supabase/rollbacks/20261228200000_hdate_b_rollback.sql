-- رجوع (ب) — بيرجّع journal_date وfiscal_period_id مع بعض.
-- مرّر وقت تنفيذ الحزمة: psql -v cutoff="'2026-12-28 20:00:00+02'" -f hdate-b-rollback.sql
\if :{?cutoff}
\else
  \echo 'STOP: مرّر وقت تنفيذ الحزمة بـ -v cutoff=... — الرجوع مش هيمشي بلا حصر دقيق.'
  \quit
\endif
begin;
alter table public.journals disable trigger trg_prevent_posted_journal_mutation;
update public.journals j
   set journal_date = '2026-12-26',
       fiscal_period_id = (select fp.id from public.fiscal_periods fp
                            where fp.tenant_id = j.tenant_id and fp.status='open'
                              and '2026-12-26'::date between fp.start_date and fp.end_date
                            order by fp.start_date limit 1)
  from public.invoices i
 where j.source_type='invoice' and j.source_id=i.id
   and j.journal_date = i.invoice_date
   and i.invoice_date <> '2026-12-26'
   and j.created_at < :cutoff;
update public.journals j
   set journal_date = '2026-12-26',
       fiscal_period_id = (select fp.id from public.fiscal_periods fp
                            where fp.tenant_id = j.tenant_id and fp.status='open'
                              and '2026-12-26'::date between fp.start_date and fp.end_date
                            order by fp.start_date limit 1)
  from public.expenses x
 where j.source_type='expense' and j.source_id=x.id
   and j.journal_date = x.expense_date
   and x.expense_date <> '2026-12-26'
   and j.created_at < :cutoff;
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
  begin
    update public.journals set journal_date = journal_date + 1 where id = _jid;
  exception when others then _blocked := true;
  end;
  if not _blocked then
    raise exception 'GUARD_NOT_ENFORCING: تعديل قيد مرحّل عدّى بعد الرجوع — وقف';
  end if;
  select count(*) into _bad from public.journals j
    left join public.fiscal_periods fp on fp.id = j.fiscal_period_id
   where j.source_type in ('invoice','expense')
     and (fp.id is null or j.journal_date not between fp.start_date and fp.end_date);
  if _bad > 0 then
    raise exception 'PERIOD_DATE_INCONSISTENT بعد الرجوع: % — وقف', _bad;
  end if;
  raise notice 'الرجوع سليم: العلم % · التعديل الممنوع اترفض · صفوف غير متسقة: %', _en, _bad;
end $$;
commit;
