-- WAC-01 rollback — يرجّع apply_gr_stock_on_post للأصل ويشيل دالة المتوسط.
-- ملاحظة: التكلفة اللي اتغيّرت بتفضل متغيّرة — الرجوع بيرجّع السلوك مش الأرقام.
begin;
CREATE OR REPLACE FUNCTION public.apply_gr_stock_on_post()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _it record;
BEGIN
  IF NOT (OLD.status = 'draft' AND NEW.status = 'posted') THEN
    RETURN NEW;
  END IF;

  FOR _it IN SELECT * FROM public.goods_receipt_items WHERE receipt_id = NEW.id LOOP
    -- Insert stock movement (in)
    INSERT INTO public.stock_movements
      (tenant_id, product_id, variant_id, to_warehouse_id, movement_type, quantity, reference_type, reference_id, notes, created_by)
    VALUES
      (NEW.tenant_id, _it.product_id, _it.variant_id, NEW.warehouse_id, 'in', _it.received_qty,
       'goods_receipt', NEW.id,
       'GR ' || NEW.receipt_number, NEW.posted_by);

    -- Upsert product_stock
    INSERT INTO public.product_stock (tenant_id, product_id, variant_id, warehouse_id, quantity, updated_at)
    VALUES (NEW.tenant_id, _it.product_id, _it.variant_id, NEW.warehouse_id, _it.received_qty, now())
    ON CONFLICT (product_id, COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid), warehouse_id)
    DO UPDATE SET quantity = public.product_stock.quantity + EXCLUDED.quantity, updated_at = now();
  END LOOP;

  RETURN NEW;
END $function$;
drop function if exists public.nz_apply_weighted_cost(uuid,numeric,numeric);
commit;
