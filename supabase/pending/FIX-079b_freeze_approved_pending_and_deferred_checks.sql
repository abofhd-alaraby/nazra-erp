-- معرّفات محجوبة من المستودع العام — قيم وهمية صريحة، تتحدد من الهدف وقت التشغيل
-- FIX-079 part 2. NOT APPLIED.
-- Scope of Mohamed's decision (12:48, clarified 12:49): editing lines of APPROVED SALES INVOICES stays allowed.
-- Freezing approved/pending lines for the OTHER document tables (purchase orders, sales orders, quotes,
-- quotations, ...) is still prepared and undecided. Section (A) below is therefore NOT enabled for invoice_items,
-- and stays open for the other tables. Posted-only freeze is part 1 (migration 20261204370000, applied).
-- (B) Deferred commit-time checks (data integrity, no behaviour change for valid data).
-- Both are written for review; test inside BEGIN ... ROLLBACK before applying.

-- (A) approved/pending freeze
CREATE OR REPLACE FUNCTION public.guard_child_lines_approved()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'public','pg_temp' AS $$
DECLARE _parent text := TG_ARGV[0]; _fk text := TG_ARGV[1]; _pid uuid; _status text;
BEGIN
  IF current_user IN ('postgres','supabase_admin') THEN RETURN COALESCE(NEW, OLD); END IF;
  FOR _pid IN SELECT DISTINCT x FROM (
      SELECT CASE WHEN TG_OP IN ('UPDATE','DELETE') THEN (to_jsonb(OLD)->>_fk)::uuid END AS x
      UNION ALL SELECT CASE WHEN TG_OP IN ('INSERT','UPDATE') THEN (to_jsonb(NEW)->>_fk)::uuid END) s
    WHERE x IS NOT NULL
  LOOP
    _status := public._parent_doc_status(_parent, _pid);
    IF _status IS NOT NULL AND _status NOT IN ('draft') THEN
      RAISE EXCEPTION 'DOCUMENT_LINES_FROZEN: % % is %', _parent, _pid, _status USING ERRCODE='check_violation';
    END IF;
  END LOOP;
  RETURN COALESCE(NEW, OLD);
END $$;
-- Enable per table after review (examples, not executed):
-- CREATE TRIGGER trg_guard_child_lines_approved BEFORE INSERT OR UPDATE OR DELETE ON public.invoice_items
--   FOR EACH ROW EXECUTE FUNCTION public.guard_child_lines_approved('invoices','invoice_id');
-- Same for purchase_order_items('purchase_orders','order_id'), sales_order_items('sales_orders','order_id'),
-- quote_items('quotes','quote_id') [note: quote statuses sent/accepted are not 'draft'], quotation_items, etc.
-- Known cost: save_invoice_with_items / save_quotation_with_items on a non-draft parent will be rejected;
-- the UI must route edits through "return to draft". Default status of orders/invoices is 'pending', not 'draft':
-- decide whether 'pending' means editable before enabling.

-- (B) deferred checks
CREATE OR REPLACE FUNCTION public.check_document_total_matches_lines()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'public','pg_temp' AS $$
DECLARE _id uuid := COALESCE(NEW.id, OLD.id); _sum numeric; _lines text := TG_ARGV[0]; _fk text := TG_ARGV[1];
BEGIN
  EXECUTE format('SELECT COALESCE(SUM(total_price),0) FROM public.%I WHERE %I = $1', _lines, _fk) INTO _sum USING _id;
  IF abs(COALESCE(NEW.subtotal,0) - _sum) > 0.01 THEN
    RAISE EXCEPTION 'TOTAL_MISMATCH: subtotal % <> sum of lines %', NEW.subtotal, _sum USING ERRCODE='check_violation';
  END IF;
  RETURN NULL;
END $$;
-- CREATE CONSTRAINT TRIGGER trg_total_matches_lines AFTER INSERT OR UPDATE OF subtotal ON public.invoices
--   DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.check_document_total_matches_lines('invoice_items','invoice_id');
-- Existing violations to clean first: sales_orders ZZ-CTRL-SO (00000000-0000-4000-8000-000000000002) and
-- purchase_orders ZZ-CTRL-PO (00000000-0000-4000-8000-000000000001): test control rows, created 2026-12-04.
-- Journal balance (debit = credit) is already checked by validate_journal_before_post / trg_journal_posted_balance.
