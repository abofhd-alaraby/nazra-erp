-- ملف تراجع: بيتشنّط بالإيد بـ `psql -f`. الغلاف مطلوب.
BEGIN;
select set_config('app.writer', 'rollback_20261230190600', true);
select set_config('request.jwt.claims', '{}', true);
-- إرجاع apply_invoice_stock_on_post لتعريفها قبل حارس الإذن المرحّل.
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
  if exists (select 1 from public.delivery_notes dn
              where dn.invoice_id = new.id and dn.tenant_id = new.tenant_id) then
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
$function$;
COMMIT;
