BEGIN;
ALTER TABLE public.document_posting_log ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS dpl_tenant_select ON public.document_posting_log;
CREATE POLICY dpl_tenant_select ON public.document_posting_log
  FOR SELECT TO authenticated USING (tenant_id = get_current_tenant());
ALTER POLICY "Authenticated can view customers" ON public.customers
  USING (tenant_id = get_current_tenant());
ALTER POLICY "Authenticated can view addresses" ON public.customer_addresses
  USING (tenant_id = get_current_tenant());
ALTER POLICY "Admins read dispatcher event executions" ON public.dispatcher_event_executions
  USING (has_role(auth.uid(), 'admin'::app_role) AND tenant_id = get_current_tenant());
REVOKE EXECUTE ON FUNCTION public.create_journal_for_purchase_invoice(uuid) FROM anon, public;
REVOKE EXECUTE ON FUNCTION public.recalc_account_balance(uuid) FROM anon, public;
REVOKE EXECUTE ON FUNCTION public.record_supplier_payment(uuid,numeric,text,date,text,text) FROM anon, public;
REVOKE EXECUTE ON FUNCTION public.trg_journal_entries_balance() FROM anon, public;
REVOKE EXECUTE ON FUNCTION public.trg_journal_posted_balance() FROM anon, public;
GRANT EXECUTE ON FUNCTION public.create_journal_for_purchase_invoice(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.recalc_account_balance(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.record_supplier_payment(uuid,numeric,text,date,text,text) TO authenticated, service_role;
COMMIT;
