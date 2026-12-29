/**
 * v5 invoice screen — which new invoice fields can the database actually store?
 *
 * `save_invoice_with_items` writes a fixed column list and silently drops any
 * key it does not know (see
 * supabase/migrations/20261205220000_save_invoice_with_items_live_baseline.sql).
 * Four approved v5 fields need columns the `invoices` table does not have yet:
 * `credit_override_reason` (item 1), `warehouse_id` (item 5), `sales_rep_id`
 * and `customer_reference` (item 7).
 *
 * Until migration v6 adds them, typing into those fields would be accepted by
 * the screen and thrown away by the database. So the screen probes the columns
 * and, when one is missing, renders that field as not-available-yet and refuses
 * input, instead of losing it.
 */
import { supabase } from "@/integrations/supabase/client";

export interface V5Persistence {
  creditOverrideReason: boolean;
  invoiceWarehouse: boolean;
  salesRep: boolean;
  customerReference: boolean;
}

export const V5_PERSISTENCE_MISSING: V5Persistence = {
  creditOverrideReason: false,
  invoiceWarehouse: false,
  salesRep: false,
  customerReference: false,
};

export async function probeV5Persistence(): Promise<V5Persistence> {
  const probe = (column: string) =>
    supabase.from("invoices").select(column).limit(1);
  const [reason, warehouse, salesRep, customerReference] = await Promise.all([
    probe("credit_override_reason"),
    probe("warehouse_id"),
    probe("sales_rep_id"),
    probe("customer_reference"),
  ]);
  return {
    creditOverrideReason: !reason.error,
    invoiceWarehouse: !warehouse.error,
    salesRep: !salesRep.error,
    customerReference: !customerReference.error,
  };
}
