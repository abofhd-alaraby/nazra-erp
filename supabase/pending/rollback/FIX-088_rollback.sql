-- Rollback of FIX-088 (log-only parent trigger): drops the triggers and every private object it created. The state_log content is lost.
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['invoices','purchase_invoices','goods_receipts','delivery_notes','sales_orders','purchase_orders','quotations','quotes'] LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS trg_state_log_parent ON public.%I', t);
  END LOOP;
END $$;
DROP FUNCTION IF EXISTS private.state_log_trg();
DROP FUNCTION IF EXISTS private.state_log_write(text,text,uuid,uuid,text[],jsonb,jsonb,uuid,text,text,text,boolean,text);
DROP FUNCTION IF EXISTS private.state_log_purge(int);
DROP TABLE IF EXISTS private.state_log;
DROP TABLE IF EXISTS private.writer_allowlist;
