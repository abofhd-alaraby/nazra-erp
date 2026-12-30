-- CORRECTIVE-236b — الرجوع
--
-- ده تصحيح لقرار محمد ٢٩ ديسمبر على حساب المرتجعات. الرجوع بقيد عكسي، مش بحذف.
--
-- القيد التصحيحي قيد عادي مرحّل. فإلغاؤه مش DELETE — ده قيد عكسي بنفس الشكل:
-- مدين 4100 / دائن 4120، بمرجع لقيد التصحيح اللي بيتعكسه.
-- القيود الأصلية (المرتجعات على 4100) مش بتتلمس هي كمان.
--
-- التشغيل:
--   psql -d <db> -v correction_journal_id=<uuid> -f CORRECTIVE-236b_rollback.sql
--
-- الرجوع مربوط بقيد التصحيح بالـid، مش بنوعه. WHERE على نوع عام بيعكس أي
-- تصحيح تاني في النظام، ومش تصحيحه.

\set ON_ERROR_STOP on
begin;

create temp table _rb_params(correction_id uuid) on commit drop;
insert into _rb_params values (:'correction_journal_id'::uuid);

do $rb$
declare
  _j record;
  _rev uuid;
  _acc_4100 uuid;
  _acc_4120 uuid;
  _period uuid;
  _year int := extract(year from (now() at time zone 'Africa/Cairo'))::int;
  _n int := 0;
  _dummy int;
begin
  select j.* into _j
    from public.journals j
   where j.id = (select correction_id from _rb_params);

  if _j.id is null then
    raise exception 'ROLLBACK_NOT_FOUND: مفيش قيد تصحيح بالمعرّف ده';
  end if;
  if _j.source_type <> 'correction' then
    raise exception 'ROLLBACK_NOT_A_CORRECTION: القيد % نوعه % مش correction', _j.id, _j.source_type;
  end if;
  if exists (select 1 from public.journals r
              where r.source_type = 'correction_reversal' and r.reverses_journal_id = _j.id) then
    raise exception 'ROLLBACK_ALREADY_DONE: القيد % معكوس بالفعل', _j.id;
  end if;

  for _dummy in 1..1 loop
    select id into _acc_4100 from public.chart_of_accounts where tenant_id = _j.tenant_id and code = '4100';
    select id into _acc_4120 from public.chart_of_accounts where tenant_id = _j.tenant_id and code = '4120';
    if _acc_4100 is null or _acc_4120 is null then
      raise exception 'ROLLBACK_ACCOUNT_MISSING: شركة % ناقصة 4100 أو 4120', _j.tenant_id;
    end if;

    select id into _period from public.fiscal_periods
     where tenant_id = _j.tenant_id and not is_closed
       and start_date <= current_date and end_date >= current_date
     order by start_date desc limit 1;
    if _period is null then
      raise exception 'ROLLBACK_NO_OPEN_PERIOD: مفيش فترة مفتوحة للشركة %', _j.tenant_id;
    end if;

    insert into public.journals
      (tenant_id, fiscal_period_id, journal_number, journal_date, description,
       is_posted, posted_at, created_by, source_type, source_id, total_debit, total_credit, reverses_journal_id)
    values
      (_j.tenant_id, _period, public.next_doc_number(_j.tenant_id, 'JRN', _year), current_date,
       'عكس القيد التصحيحي 236ب رقم ' || _j.journal_number || ' — رجوع بقيد عكسي، مش حذف',
       true, now(), null, 'correction_reversal', _j.id, _j.total_debit, _j.total_credit, _j.id)
    returning id into _rev;

    insert into public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
    values
      (_j.tenant_id, _rev, _acc_4100, 1, _j.total_debit, 0, 'عكس تصحيح 236ب: إرجاع المرتجعات لحساب الإيراد'),
      (_j.tenant_id, _rev, _acc_4120, 2, 0, _j.total_credit, 'عكس تصحيح 236ب: إخراج المرتجعات من حسابها');

    _n := _n + 1;
    raise notice 'عكس القيد % بمبلغ %', _j.journal_number, _j.total_debit;
  end loop;

  raise notice 'الرجوع خلص: % قيد عكسي', _n;
end
$rb$;

commit;
