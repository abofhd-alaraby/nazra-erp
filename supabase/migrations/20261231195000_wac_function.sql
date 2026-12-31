-- WAC-01 — دالة المتوسط المرجّح.
--
-- new_cost = (الرصيد الحالي × التكلفة الحالية + الكمية المستلمة × تكلفة الوحدة) / (الرصيد + الكمية)
--
-- بتتنادى **قبل** زيادة الرصيد، فالرصيد اللي بتقراه هو «قبل الاستلام».
-- بترجع jsonb فيه القديم والجديد والفرق، عشان القياس يبان.
-- مفيش كتابة لو الكمية أو التكلفة صفر أو سالبة — تكلفة صفر مش متوسط، دي غياب بيانات.

create or replace function public.nz_apply_weighted_cost(
  _product_id uuid,
  _qty numeric,
  _unit_cost numeric
)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_qty_on_hand numeric;
  v_old_cost    numeric;
  v_new_cost    numeric(18,6);
  v_old_value   numeric;
  v_new_value   numeric;
begin
  if _product_id is null or coalesce(_qty,0) <= 0 or coalesce(_unit_cost,0) <= 0 then
    return jsonb_build_object('updated', false, 'reason', 'zero_or_negative_input');
  end if;

  select coalesce(sum(s.quantity),0) into v_qty_on_hand
    from public.product_stock s where s.product_id = _product_id;

  select p.cost_price into v_old_cost
    from public.products p where p.id = _product_id;

  if v_old_cost is null then
    return jsonb_build_object('updated', false, 'reason', 'product_not_found');
  end if;

  -- ٩) المقام غير صالح: رصيد سالب + كمية مستلمة ممكن يخلي المقام صفر أو سالب.
  -- متوسط على مقام صفر أو سالب مش متوسط — بيطلّع تكلفة وهمية بتتكرر على كل صرف بعد كده.
  -- بنوقف التحديث وبنقول السبب، بدل ما نكتب رقم غلط.
  if (v_qty_on_hand + _qty) <= 0 then
    return jsonb_build_object(
      'updated', false,
      'reason', 'invalid_denominator',
      'qty_on_hand', v_qty_on_hand,
      'received_qty', _qty,
      'denominator', v_qty_on_hand + _qty,
      'note', 'الرصيد السالب بيساوي أو بيكبر الكمية المستلمة — المتوسط مش معرّف، والتكلفة ما اتغيّرتش');
  end if;

  v_old_value := v_qty_on_hand * v_old_cost;
  v_new_value := v_old_value + (_qty * _unit_cost);
  v_new_cost  := round(v_new_value / (v_qty_on_hand + _qty), 6);

  update public.products
     set cost_price = v_new_cost,
         updated_at = now()
   where id = _product_id;

  return jsonb_build_object(
    'updated', true,
    'qty_on_hand', v_qty_on_hand,
    'received_qty', _qty,
    'unit_cost', _unit_cost,
    'old_cost', v_old_cost,
    'new_cost', v_new_cost,
    'old_value', v_old_value,
    'new_value', v_new_value
  );
end;
$function$;
