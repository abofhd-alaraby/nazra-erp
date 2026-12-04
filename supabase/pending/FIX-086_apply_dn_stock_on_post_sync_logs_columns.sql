-- FIX-086 (APPLIED 2026-12-04 14:01:48 Cairo; file content as of commit 85b4803f; the file is kept in pending/ only as the record): apply_dn_stock_on_post writes to sync_logs columns that do not exist.
-- OPEN (partner 14:04): the "all three NULL" branch skips the sync_logs row and only RAISE WARNINGs, which is practically silent.
-- When FIX-084 lands it must also write that case to the visible failure path (posting_failures / the error the user sees).
-- Measured 2026-12-04 13:40 (ROLLBACK): posting a delivery note whose delivered_qty exceeds stock fails with
-- 42703 (column "tenant_id" of relation "sync_logs" does not exist). The warning branch is meant to log and
-- continue ("allow negative"), so the post must succeed and leave a log row.
-- sync_logs columns (live): id, user_id NOT NULL, table_name, operation, record_id, status, error_message,
-- synced_at, created_at. No tenant_id, level, endpoint, message or metadata. It is a per-user sync log, so no
-- schema change is proposed: the INSERT is rewritten to the real columns, user_id = posted_by (else created_by),
-- details folded into error_message. If a tenant-scoped operational warning log is wanted, that is a design
-- decision (new table), not part of this fix.
-- user_id: COALESCE(posted_by, created_by, auth.uid()). If all three are NULL the log row is skipped with a
-- RAISE WARNING, never a placeholder: user_id has FK sync_logs_user_id_fkey -> auth.users, so NEW.id would fail it.
-- ON CONFLICT in the product_stock upsert matches the real unique index ux_product_stock_pvw
-- (product_id, COALESCE(variant_id, zero-uuid), warehouse_id); checked in pg_indexes 14:01.
-- Only the INSERT (and one variable) changes. Nothing else in the function changes.
-- Rollback: previous definition (see live catalog before applying).

CREATE OR REPLACE FUNCTION public.apply_dn_stock_on_post()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _it record;
  _current numeric;
  _uid uuid;
BEGIN
  IF NOT ((OLD.status IN ('draft','in_transit')) AND NEW.status = 'delivered') THEN
    RETURN NEW;
  END IF;

  FOR _it IN SELECT * FROM public.delivery_note_items WHERE delivery_id = NEW.id LOOP
    -- Check current stock
    SELECT COALESCE(quantity, 0) INTO _current
    FROM public.product_stock
    WHERE product_id = _it.product_id
      AND COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid) = COALESCE(_it.variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
      AND warehouse_id = NEW.warehouse_id;

    -- Warn if would go negative
    IF COALESCE(_current, 0) < _it.delivered_qty THEN
      _uid := COALESCE(NEW.posted_by, NEW.created_by, auth.uid());
      IF _uid IS NOT NULL THEN
        INSERT INTO public.sync_logs (user_id, table_name, operation, record_id, status, error_message)
        VALUES (
          _uid, 'delivery_notes', 'stock_warning', NEW.id, 'warning',
          'Stock would go negative for product ' || _it.product_id::text
            || ' (DN ' || NEW.delivery_number || ', warehouse ' || NEW.warehouse_id::text
            || ', requested ' || _it.delivered_qty::text || ', available ' || COALESCE(_current, 0)::text
            || ', deficit ' || (_it.delivered_qty - COALESCE(_current, 0))::text || ')'
        );
      ELSE
        -- sync_logs.user_id is NOT NULL and has a foreign key to auth.users, so a placeholder id (for example the
        -- delivery note id) would fail the FK and abort the post. With no user known the warning goes to the
        -- server log instead; the post itself must never fail because of a warning.
        RAISE WARNING 'Stock would go negative for product % (DN %, requested %, available %)',
          _it.product_id, NEW.delivery_number, _it.delivered_qty, COALESCE(_current, 0);
      END IF;
    END IF;

    -- Insert stock movement (out)
    INSERT INTO public.stock_movements
      (tenant_id, product_id, variant_id, from_warehouse_id, movement_type, quantity, reference_type, reference_id, notes, created_by)
    VALUES
      (NEW.tenant_id, _it.product_id, _it.variant_id, NEW.warehouse_id, 'out', _it.delivered_qty,
       'delivery_note', NEW.id,
       'DN ' || NEW.delivery_number, NEW.posted_by);

    -- Decrement product_stock (allow negative)
    INSERT INTO public.product_stock (tenant_id, product_id, variant_id, warehouse_id, quantity, updated_at)
    VALUES (NEW.tenant_id, _it.product_id, _it.variant_id, NEW.warehouse_id, -_it.delivered_qty, now())
    ON CONFLICT (product_id, COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid), warehouse_id)
    DO UPDATE SET quantity = public.product_stock.quantity - _it.delivered_qty, updated_at = now();
  END LOOP;

  RETURN NEW;
END $function$;
