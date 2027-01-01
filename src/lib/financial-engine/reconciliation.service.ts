/**
 * Reconciliation Service — reads the customer balance discrepancies computed by the database.
 * customers.current_balance is maintained by triggers; a row here means the stored value
 * differs from opening balance + invoices - payments - confirmed credit notes.
 */
import { supabase } from "@/integrations/supabase/client";

export interface ReconciliationReport {
  customer_id: string;
  customer_name: string;
  invoiced_total: number;
  paid_total: number;
  credit_notes_total: number;
  expected_balance: number;
  recorded_balance: number;
  discrepancy: number;
}

export async function reconcileCustomerBalances(): Promise<
  ReconciliationReport[]
> {
  const { data, error } = await supabase.rpc(
    "get_customer_balance_discrepancies",
  );
  if (error) throw error;
  return (data || []).map((r) => ({
    customer_id: r.customer_id,
    customer_name: r.customer_name,
    invoiced_total: Number(r.invoiced_total),
    paid_total: Number(r.paid_total),
    credit_notes_total: Number(r.credit_notes_total),
    expected_balance: Number(r.expected_balance),
    recorded_balance: Number(r.recorded_balance),
    discrepancy: Number(r.discrepancy),
  }));
}
