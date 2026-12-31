-- CN21 rollback — عكس قيود التصحيح بقيد عكسي، مش حذف.
--
-- ليه مش حذف: قيد مرحّل ما بيتحذفش (prevent_posted_journal_entry_mutation)،
-- والحذف مش صح محاسبيًا أصلًا. العكس بيسيب أثر واضح إن فيه تصحيح اترجع.
--
-- بيعكس كل قيد source_type='credit_note_vat_fix' ما اتعملش له عكس قبل كده.

begin;

do $$
declare
  r record;
  v_rev uuid;
  v_ln int := 1;
  v_period uuid;
  v_date date;
  e record;
begin
  for r in
    select j.* from public.journals j
     where j.source_type = 'credit_note_vat_fix'
       and not exists (
         select 1 from public.journals x
          where x.source_type = 'credit_note_vat_fix_reversal'
            and x.reverses_journal_id = j.id)
  loop
    -- ١٢) الرجوع مش مستثنى من قواعد الفترات: العكس بيتكتب في فترة **مفتوحة**،
    -- مش في فترة القيد الأصلي (الممكن تكون مقفولة)، والتاريخ لازم يقع جواها.
    select id, greatest(start_date, current_date) into v_period, v_date
      from public.fiscal_periods
     where tenant_id = r.tenant_id
       and coalesce(is_closed, false) = false
       and current_date between start_date and end_date
     order by start_date desc limit 1;

    if v_period is null then
      raise exception 'CN21_RB_NO_OPEN_PERIOD: مفيش فترة مفتوحة فيها النهاردة للمستأجر % — الرجوع مش بيفتح فترة مقفولة ولا بيكتب بره الفترات', r.tenant_id;
    end if;

    insert into public.journals (tenant_id, fiscal_period_id, journal_date, description,
                                 source_type, source_id, is_posted, posted_at,
                                 total_debit, total_credit, reverses_journal_id)
    values (r.tenant_id, v_period, v_date,
            'عكس تصحيح ضريبة مرتجعات',
            'credit_note_vat_fix_reversal', r.source_id, true, now(),
            r.total_credit, r.total_debit, r.id)
    returning id into v_rev;

    v_ln := 1;
    for e in select account_id, debit_amount, credit_amount, memo
               from public.journal_entries where journal_id = r.id order by line_number
    loop
      insert into public.journal_entries (tenant_id, journal_id, account_id, line_number,
                                          debit_amount, credit_amount, memo)
      values (r.tenant_id, v_rev, e.account_id, v_ln,
              coalesce(e.credit_amount,0), coalesce(e.debit_amount,0), 'عكس: ' || coalesce(e.memo,''));
      v_ln := v_ln + 1;
    end loop;
  end loop;
end $$;

commit;
