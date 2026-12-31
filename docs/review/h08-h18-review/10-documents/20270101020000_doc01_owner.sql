-- DOC-01 — «الإذن لو موجود، والفاتورة لو مش موجود».
--
-- المشكلة المقاسة: صفر كود بيربط الفاتورة بحركة المخزون. 159 من 175 فاتورة معتمدة بلا إذن تسليم،
-- فبضاعة اتقالت وما خرجتش من الدفتر، والهوية (sum(كمية × تكلفة) = رصيد 1140) بتتكسر مع أول فاتورة.
--
-- النموذج:
--   الفاتورة عليها إذن تسليم  ⇒ الإذن بيحرّك المخزون والتكلفة. الفاتورة **ما تعملش** سطر 5100/1140.
--   الفاتورة بلا إذن          ⇒ الفاتورة هي اللي بتحرّك المخزون وبتسجّل التكلفة.
--   إذن اتفتح بعد ما الفاتورة حرّكت ⇒ الإذن بيتخطى الحركة (حارس منع الصرف المزدوج).
--
-- الهوية بتفضل قائمة في الحالتين: كل وحدة بتخرج مرة واحدة، وبتتحاسب مرة واحدة.

create or replace function public.nz_invoice_owns_stock(_invoice_id uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public', 'pg_temp'
as $function$
  -- الفاتورة «بتملك» حركة المخزون لو مفيش إذن تسليم عليها.
  select not exists (
    select 1 from public.delivery_notes d where d.invoice_id = _invoice_id
  );
$function$;

comment on function public.nz_invoice_owns_stock(uuid) is
  'DOC-01: الفاتورة بتملك حركة المخزون لو مفيش إذن تسليم عليها.';

create or replace function public.nz_invoice_move_stock(_invoice_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_inv   record;
  _it     record;
  _wh     uuid;
  _moved  int := 0;
  _uid    uuid := auth.uid();
begin
  select i.id, i.tenant_id, i.invoice_number, i.created_by into v_inv
    from public.invoices i where i.id = _invoice_id;
  if v_inv.id is null then
    return jsonb_build_object('moved', 0, 'reason', 'invoice_not_found');
  end if;

  -- مفيش حركة تانية لنفس الفاتورة
  if exists (select 1 from public.stock_movements s
              where s.reference_type = 'invoice' and s.reference_id = _invoice_id) then
    return jsonb_build_object('moved', 0, 'reason', 'already_moved');
  end if;

  -- مفيش إذن تسليم: الفاتورة هي المالك
  if not public.nz_invoice_owns_stock(_invoice_id) then
    return jsonb_build_object('moved', 0, 'reason', 'delivery_note_owns');
  end if;

  select id into _wh from public.warehouses
   where tenant_id = v_inv.tenant_id and is_active = true
   order by created_at asc limit 1;
  if _wh is null then
    return jsonb_build_object('moved', 0, 'reason', 'no_warehouse');
  end if;

  for _it in
    select ii.product_id, ii.variant_id, ii.quantity
      from public.invoice_items ii
     where ii.invoice_id = _invoice_id and ii.product_id is not null
  loop
    -- الصف لازم يكون موجود قبل الخصم — الحارس بيرفض السالب على UPDATE
    insert into public.product_stock (tenant_id, product_id, variant_id, warehouse_id, quantity, updated_at)
    values (v_inv.tenant_id, _it.product_id, _it.variant_id, _wh, 0, now())
    on conflict (product_id, coalesce(variant_id,'00000000-0000-0000-0000-000000000000'::uuid), warehouse_id)
    do nothing;

    update public.product_stock
       set quantity = quantity - _it.quantity,
           updated_at = now()
     where product_id = _it.product_id
       and coalesce(variant_id,'00000000-0000-0000-0000-000000000000'::uuid) = coalesce(_it.variant_id,'00000000-0000-0000-0000-000000000000'::uuid)
       and warehouse_id = _wh;

    insert into public.stock_movements
      (tenant_id, product_id, variant_id, from_warehouse_id, movement_type, quantity,
       reference_type, reference_id, notes, created_by)
    values
      (v_inv.tenant_id, _it.product_id, _it.variant_id, _wh, 'out', _it.quantity,
       'invoice', _invoice_id, 'INV ' || coalesce(v_inv.invoice_number, _invoice_id::text), _uid);

    _moved := _moved + 1;
  end loop;

  return jsonb_build_object('moved', _moved, 'warehouse_id', _wh);
end;
$function$;
