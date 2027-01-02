-- H19 · OPEN-07 — إلغاء الدفعة لازم يكتب قيد عكسي
-- الطريقة الوحيدة المسموحة: public.cancel_payment(payment_id, reason)
-- البوابة بتقفل مش بتفتح: أي UPDATE مباشر على payments.status = 'cancelled' بيترفض.
-- بلا BEGIN/COMMIT — الرانر بيلفّ الملف في معاملة واحدة. التشغيل اليدوي: psql --single-transaction.

do $precheck$
declare
  _cols int;
begin
  if to_regclass('public.payments') is null then
    raise exception 'PRECHECK: public.payments مش موجود';
  end if;
  if to_regclass('public.journal_reversals') is null then
    raise exception 'PRECHECK: public.journal_reversals مش موجود';
  end if;
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                  where n.nspname = 'public' and p.proname = 'create_journal_reversal') then
    raise exception 'PRECHECK: public.create_journal_reversal مش موجود';
  end if;
  select count(*) into _cols
    from information_schema.columns
   where table_schema = 'public' and table_name = 'payments'
     and column_name in ('status','cancelled_at','cancelled_by','cancellation_reason');
  if _cols <> 4 then
    raise exception 'PRECHECK: أعمدة الإلغاء ناقصة في payments (لقيت % من 4)', _cols;
  end if;
  if exists (select 1 from pg_trigger where tgname = 'trg_guard_payment_cancel' and not tgisinternal) then
    raise exception 'PRECHECK: الحزمة متطبقة قبل كده (trg_guard_payment_cancel موجود)';
  end if;
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname = 'public' and p.proname = 'cancel_payment') then
    raise exception 'PRECHECK: public.cancel_payment موجود بالفعل';
  end if;
end $precheck$;

-- 1) الحارس: منع أي إلغاء بيعدي من غير الدالة
create or replace function public.guard_payment_cancel_writer()
returns trigger
language plpgsql
as $fn$
begin
  if new.status = 'cancelled' and coalesce(old.status, '') <> 'cancelled' then
    if current_setting('app.writer', true) is distinct from 'cancel_payment' then
      raise exception 'PAYMENT_CANCEL_BYPASS: إلغاء الدفعة لازم يعدي من public.cancel_payment(payment_id, reason) — عشان القيد العكسي يتكتب.'
        using errcode = '42501';
    end if;
    if nullif(btrim(coalesce(new.cancellation_reason, '')), '') is null then
      raise exception 'PAYMENT_CANCEL_REASON: سبب الإلغاء مطلوب.' using errcode = '22023';
    end if;
  end if;
  if old.status = 'cancelled' and new.status <> 'cancelled' then
    raise exception 'PAYMENT_UNCANCEL: مفيش رجوع عن إلغاء دفعة — اعمل دفعة جديدة بدل ما ترجّع القديمة.'
      using errcode = '42501';
  end if;
  return new;
end $fn$;

drop trigger if exists trg_guard_payment_cancel on public.payments;
create trigger trg_guard_payment_cancel
  before update of status on public.payments
  for each row execute function public.guard_payment_cancel_writer();

-- 2) الطريقة الوحيدة: قيد عكسي + عكس حركة الخزنة + الحالة، في معاملة واحدة
create or replace function public.cancel_payment(p_payment_id uuid, p_reason text, p_reversal_date date default null)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $fn$
declare
  v_tenant  uuid := public.get_current_tenant();
  v_user    uuid := auth.uid();
  v_pay     public.payments%rowtype;
  v_journal uuid;
  v_rev     uuid;
  v_cash    boolean := false;
  v_date    date;
  v_start   date;
  v_end     date;
begin
  perform set_config('app.writer', 'cancel_payment', true);

  if v_user is null or v_tenant is null then
    raise exception 'Not authenticated' using errcode = '42501';
  end if;
  if p_reason is null or length(btrim(p_reason)) < 5 then
    raise exception 'REASON_REQUIRED: سبب الإلغاء لازم 5 أحرف على الأقل.' using errcode = '22023';
  end if;
  if not (public.has_role(v_user, 'admin'::public.app_role)
          or public.has_role(v_user, 'accountant'::public.app_role)) then
    raise exception 'Insufficient privileges' using errcode = '42501';
  end if;

  select * into v_pay
    from public.payments
   where id = p_payment_id and tenant_id = v_tenant
   for update;
  if not found then
    return jsonb_build_object('success', false, 'error', 'not_found');
  end if;
  if v_pay.status = 'cancelled' then
    return jsonb_build_object('success', false, 'error', 'already_cancelled');
  end if;

  -- القيد العكسي: واحد بس، للقيد المرحّل غير المعكوس
  select j.id into v_journal
    from public.journals j
   where j.tenant_id = v_tenant
     and j.source_type = 'payment'
     and j.source_id = v_pay.id
     and j.is_posted
     and j.reversed_by_journal_id is null
   order by j.created_at desc
   limit 1;

  if v_journal is not null then
    -- تاريخ العكس لازم يقع جوه فترة القيد الأصلي: create_journal_reversal بتنسخ
    -- fiscal_period_id من الأصل، فتاريخ برّه الفترة بيترفض من enforce_fiscal_period_open.
    select fp.start_date, fp.end_date into v_start, v_end
      from public.journals j join public.fiscal_periods fp on fp.id = j.fiscal_period_id
     where j.id = v_journal;

    v_date := coalesce(p_reversal_date, current_date);

    if v_start is not null and (v_date < v_start or v_date > v_end) then
      raise exception 'REVERSAL_DATE_OUT_OF_PERIOD: تاريخ العكس % برّه فترة القيد الأصلي (%—%). مرّر p_reversal_date جوه الفترة، أو القيد محتاج تجاوز فترة — وده بند لوحده عند مالك الترحيل.',
        v_date, v_start, v_end
        using errcode = '22023';
    end if;

    v_rev := public.create_journal_reversal(
      v_journal,
      'إلغاء دفعة ' || coalesce(v_pay.payment_number, v_pay.id::text) || ' — ' || btrim(p_reason),
      v_date);
  end if;

  -- عكس حركة الخزنة: حركة معاكسة (نفس نمط إصلاح 27-12)، مش حذف — الأثر يفضل موجود
  if v_pay.cash_register_id is not null
     and exists (select 1 from public.cash_transactions c
                  where c.tenant_id = v_tenant and c.reference_type = 'payment' and c.reference_id = v_pay.id)
     and not exists (select 1 from public.cash_transactions c
                      where c.tenant_id = v_tenant and c.reference_type = 'payment_cancellation' and c.reference_id = v_pay.id)
  then
    insert into public.cash_transactions
      (tenant_id, register_id, transaction_type, amount, balance_after,
       reference_type, reference_id, description, created_by)
    values
      (v_tenant, v_pay.cash_register_id, 'expense', v_pay.amount, 0,
       'payment_cancellation', v_pay.id,
       'إلغاء دفعة ' || coalesce(v_pay.payment_number, v_pay.id::text) || ' — ' || btrim(p_reason),
       v_user);
    v_cash := true;
  end if;

  update public.payments
     set status = 'cancelled',
         cancelled_at = now(),
         cancelled_by = v_user,
         cancellation_reason = btrim(p_reason)
   where id = v_pay.id;

  return jsonb_build_object(
    'success', true,
    'payment_id', v_pay.id,
    'reversal_journal_id', v_rev,
    'cash_offset_created', v_cash);
end $fn$;

revoke all on function public.cancel_payment(uuid, text, date) from public;
grant execute on function public.cancel_payment(uuid, text, date) to authenticated;
