-- H08c v3 — أقفال الدوال اللي بتعدّل مبالغ (FOR NO KEY UPDATE).
--
-- ترتيب الأقفال المتبع في الملف ده:
--   credit_note_items -> credit_notes   (تريجر البند بيمسك البند ضمنًا وبعدين بيقفل الإشعار)
--   payments          -> invoices       (تريجر الدفعة بيمسك الدفعة ضمنًا وبعدين بيقفل الفاتورة)
--
-- المعروف والمتسجل: الترتيب المعاكس (الأب -> البنود) موجود طبيعي في مسار الإنشاء،
-- فدورة نظرية بين الاتنين ممكنة. الحزمة دي مابتغيّرش المنطق ومابتضيفش قفل تاني،
-- فمابتوسّعش الدورة — مسجّلة هنا كبند مفتوح في قايمة ترتيب الأقفال.

CREATE OR REPLACE FUNCTION public.recompute_invoice_paid_amount(_invoice_id uuid, _row_tenant uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_total  numeric;
  v_tenant uuid;
  v_paid   numeric;
  v_status public.payment_status;
begin
  if _invoice_id is null then
    return;
  end if;

  -- تحصين، مش عيب متقاس: الدفعتان المتزامنتان مااتقاسوش كعيب
  -- (`nz_payment_requires_approved_invoice` بيسلسل الإدخال على الفاتورة أصلًا).
  -- القفل هنا بيخلّي الثابتة محلية للدالة، مش مستعارة من تريجر تاني.
  -- FOR NO KEY UPDATE: نفس السبب — الدفعة الجديدة بتمسك KEY SHARE على الفاتورة.
  select i.total_amount, i.tenant_id into v_total, v_tenant
    from public.invoices i where i.id = _invoice_id for no key update;
  if not found then
    return;
  end if;

  -- the row that fired the trigger must belong to the invoice's tenant: the update below runs as
  -- definer and would otherwise bypass RLS on invoices.
  if _row_tenant is not null and v_tenant is distinct from _row_tenant then
    raise exception 'PAYMENT_INVOICE_TENANT_MISMATCH'
      using errcode = '42501',
            detail = 'row tenant ' || _row_tenant || ' vs invoice tenant ' || v_tenant;
  end if;

  select coalesce(sum(p.amount), 0) into v_paid
    from public.payments p where p.invoice_id = _invoice_id;

  select v_paid + coalesce(sum(c.amount), 0) into v_paid
    from public.credit_notes c
   where c.invoice_id = _invoice_id and c.status = 'confirmed';

  -- the cap the credit-note code already applied: never show more paid than the invoice total
  if v_total is not null then
    v_paid := least(v_total, v_paid);
  end if;

  v_status := case
                when v_total is not null and v_paid >= v_total then 'paid'::public.payment_status
                when v_paid > 0 then 'partial'::public.payment_status
                else 'pending'::public.payment_status
              end;

  -- the only writer: the BEFORE UPDATE guard on public.invoices lets a write through when this
  -- flag is set, and neutralises every other writer. The flag is transaction-local.
  -- It is cleared on the way out of the UPDATE on both paths: normally, and in an exception
  -- handler - a caller that catches the error must not be left holding an open flag.
  perform set_config('app.paid_writer', '1', true);

  begin
    update public.invoices i
       set paid_amount = v_paid,
           payment_status = v_status
     where i.id = _invoice_id
       and (i.paid_amount is distinct from v_paid or i.payment_status is distinct from v_status);
  exception
    when others then
      perform set_config('app.paid_writer', '0', true);
      raise;
  end;

  perform set_config('app.paid_writer', '0', true);
end;
$function$;
CREATE OR REPLACE FUNCTION public.sync_credit_note_amount()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_cn_id uuid;
  v_status text;
  v_total numeric;
BEGIN
  v_cn_id := COALESCE(NEW.credit_note_id, OLD.credit_note_id);

  -- 9.5: قفل صف الإشعار قبل قراءة الحالة وحساب المجموع.
  -- FOR NO KEY UPDATE مش FOR UPDATE: البند الجديد بيمسك KEY SHARE على الإشعار عن طريق
  -- المفتاح الأجنبي، وFOR UPDATE بيتعارض مع KEY SHARE فبيدخل في جمود مع إدخال متزامن
  -- على نفس الإشعار. FOR NO KEY UPDATE مابيتعارضش مع KEY SHARE، وبيسلسل الحساب برضه.
  SELECT status INTO v_status FROM public.credit_notes WHERE id = v_cn_id FOR NO KEY UPDATE;
  -- Only auto-sync while still draft; confirmed notes are immutable
  IF v_status IS DISTINCT FROM 'draft' THEN
    RETURN COALESCE(NEW, OLD);
  END IF;

  SELECT COALESCE(SUM(total_price), 0) INTO v_total
    FROM public.credit_note_items WHERE credit_note_id = v_cn_id;

  UPDATE public.credit_notes
     SET amount = ROUND(v_total::numeric, 2),
         updated_at = now()
   WHERE id = v_cn_id;

  RETURN COALESCE(NEW, OLD);
END;
$function$;
