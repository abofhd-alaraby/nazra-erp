-- 20261230190600 · حارس الاعتماد: إذن التسليم المربوط لازم يكون مرحّلًا
--
-- قبل الإصلاح: الحارس بيفحص وجود صف إذن تسليم مربوط بس. إذن مسودة (draft) كان بيخلّي
-- الفاتورة تعدّي: المخزون فضل ١٠٠ وأسطر التكلفة صفر، والإيراد اتقيد — فشل صامت.
-- بعد الإصلاح: إذن ملغى أو غير مرحّل (posted_at فاضي) → الاعتماد يترفض برسالة.
--
-- لا BEGIN/COMMIT هنا.

CREATE OR REPLACE FUNCTION public.apply_invoice_stock_on_post()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  _it record; _wh uuid; _cur numeric; _cost numeric;
begin
  -- الاعتماد بيتم على approval_status مش على status (approve_invoice_posted بتحدّث approval_status).
  if not (old.approval_status is distinct from new.approval_status and new.approval_status = 'approved') then
    return new;
  end if;

  -- إذن التسليم المربوط هو اللي بيصرف؛ الفاتورة مابتلمسش المخزون ولا التكلفة.
  -- الحارس بيفحص الحالة مش الوجود: إذن مربوط لكن غير مرحّل أو ملغى كان بيخلّي
  -- الفاتورة تعدّي بصمت — لا مخزون اتصرف ولا تكلفة اتسجلت، والإيراد اتقيد.
  -- القياس قبل الإصلاح: إذن `draft` → المخزون فضل ١٠٠ وأسطر التكلفة صفر.
  if exists (select 1 from public.delivery_notes dn
              where dn.invoice_id = new.id and dn.tenant_id = new.tenant_id) then
    if exists (select 1 from public.delivery_notes dn
                where dn.invoice_id = new.id and dn.tenant_id = new.tenant_id
                  and (dn.status = 'cancelled' or dn.posted_at is null)) then
      raise exception 'DELIVERY_NOTE_NOT_POSTED: الفاتورة مربوطة بإذن تسليم غير مرحّل — رحّل الإذن أو افصله قبل الاعتماد'
        using errcode = 'check_violation';
    end if;
    return new;
  end if;

  select id into _wh from public.warehouses
   where tenant_id = new.tenant_id order by created_at limit 1;
  if _wh is null then
    raise exception 'NO_WAREHOUSE: الشركة مالهاش مخزن — الفاتورة مش هتصرّف بضاعة';
  end if;

  for _it in select * from public.invoice_items where invoice_id = new.id loop
    _cost := public.product_cost_at(new.tenant_id, _it.product_id, coalesce(new.invoice_date, current_date));

    insert into public.stock_movements (tenant_id, product_id, from_warehouse_id, movement_type, quantity,
                                        reference_type, reference_id, notes, unit_cost)
    values (new.tenant_id, _it.product_id, _wh, 'out', _it.quantity, 'invoice', new.id,
            'صرف بفاتورة ' || new.invoice_number, _cost)
    on conflict do nothing;

    update public.product_stock
       set quantity = quantity - _it.quantity, updated_at = now()
     where product_id = _it.product_id and tenant_id = new.tenant_id and warehouse_id = _wh;
  end loop;

  return new;
end
$function$

;

do $gate$
declare _n int;
begin
  select count(*) into _n from pg_proc where proname='apply_invoice_stock_on_post' and prosrc ilike '%DELIVERY_NOTE_NOT_POSTED%';
  raise notice 'G6 — حارس الإذن المرحّل: % [%]', _n, case when _n=1 then 'PASS' else 'FAIL' end;
  if _n <> 1 then raise exception 'ACCEPTANCE_FAILED: G6'; end if;
end
$gate$;
