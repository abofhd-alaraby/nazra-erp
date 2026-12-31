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
    insert into public.journals (tenant_id, fiscal_period_id, journal_date, description,
                                 source_type, source_id, is_posted, posted_at,
                                 total_debit, total_credit, reverses_journal_id)
    values (r.tenant_id, r.fiscal_period_id, current_date,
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
