/**
 * Invoice Domain Service Layer
 * Centralized business logic for invoice operations.
 */

import { supabase } from "@/integrations/supabase/client";
import type { InsertOf } from "@/integrations/supabase/insertTypes";
import { verifyPermissionOnServer } from "@/lib/api/secureOperations";
import type { Database } from "@/integrations/supabase/types";

type Invoice = Database["public"]["Tables"]["invoices"]["Row"];
type InvoiceInsert = Database["public"]["Tables"]["invoices"]["Insert"];
type InvoiceItemInsert =
  Database["public"]["Tables"]["invoice_items"]["Insert"];

// ============================================
// Save (single atomic RPC: header + items)
// ============================================

export interface SaveInvoiceInput {
  id?: string; // undefined = create
  // tenant_id / invoice_number are filled by BEFORE INSERT triggers, so they are optional here.
  header: InsertOf<InvoiceInsert>;
  items: Array<InsertOf<Omit<InvoiceItemInsert, "invoice_id">>>;
}

/**
 * Persists an invoice header + its items inside ONE PostgreSQL transaction
 * via the `save_invoice_with_items` RPC. Permission is enforced DB-side
 * (`check_section_permission('invoices', 'create' | 'edit')`), so we no
 * longer round-trip through `verifyPermissionOnServer` here.
 *
 * If any step (header upsert, item wipe, item insert) fails, the entire
 * change rolls back atomically — no partial writes possible.
 */
export async function saveInvoiceWithItems(
  input: SaveInvoiceInput,
): Promise<string> {
  const { data, error } = await supabase.rpc("save_invoice_with_items", {
    p_id: (input.id ?? null) as string, // RPC treats null as "create new"
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    p_header: input.header as any,
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    p_items: input.items as any,
  });
  if (error) throw error;
  if (!data) throw new Error("save_invoice_with_items returned no id");
  return data as unknown as string;
}

// ============================================
// Permission Checks
// ============================================

export async function canDeleteInvoice(): Promise<boolean> {
  return verifyPermissionOnServer("invoices", "delete");
}

// ============================================
// Validation
// ============================================

/** Check if invoice has linked payments before deletion */
export async function validateBeforeDelete(
  invoiceId: string,
): Promise<{ safe: boolean; reason?: string }> {
  const { count, error } = await supabase
    .from("payments")
    .select("*", { count: "exact", head: true })
    .eq("invoice_id", invoiceId);

  if (error)
    return { safe: false, reason: "خطأ في التحقق من المدفوعات المرتبطة" };
  if (count && count > 0) {
    return { safe: false, reason: `يوجد ${count} دفعة مرتبطة بهذه الفاتورة` };
  }
  return { safe: true };
}

// ============================================
// Operations
// ============================================

/**
 * Delete an invoice: verify permission → delete the invoice (items cascade).
 * Triggers in DB automatically reverse customer balance/stats.
 */
/**
 * Turns a database refusal into a message the user can act on.
 *
 * The database is the authority here: a payment row blocks the parent delete
 * through payments_invoice_id_fkey (23503), and trg_prevent_approved_invoice_mutation
 * blocks a posted invoice (23514 with the journal message). Anything else keeps the
 * database's own Arabic text instead of hiding it behind a generic line.
 */
function invoiceDeleteErrorMessage(error: {
  code?: string;
  message?: string;
}): string {
  const code = error.code;
  const message = error.message ?? "";

  if (code === "23503") {
    return "الفاتورة عليها دفعات مسجّلة، مينفعش تتحذف.";
  }
  if (code === "23514" && message.includes("قيد محاسبي")) {
    return "الفاتورة مرحّلة محاسبيًا، استخدم الإلغاء بدل الحذف.";
  }
  if (message) return message;
  return "تعذّر حذف الفاتورة.";
}

export async function deleteInvoice(id: string): Promise<void> {
  const hasPermission = await canDeleteInvoice();
  if (!hasPermission) throw new Error("UNAUTHORIZED");

  // invoice_items.invoice_id is ON DELETE CASCADE, so deleting the invoice is a
  // single atomic statement. Deleting the items first (as this used to do) left a
  // window where the items were gone and the invoice survived, e.g. whenever a
  // payment row blocked the parent delete.
  const { error } = await supabase.from("invoices").delete().eq("id", id);
  if (error)
    throw new Error(
      invoiceDeleteErrorMessage(error as { code?: string; message?: string }),
    );
}

// ============================================
// Statistics
// ============================================

export interface InvoiceStats {
  total: number;
  unpaid: number;
  totalValue: number;
  unpaidValue: number;
}

export function calculateInvoiceStats(
  invoices: Pick<Invoice, "total_amount" | "paid_amount" | "payment_status">[],
): InvoiceStats {
  return {
    total: invoices.length,
    unpaid: invoices.filter((i) => i.payment_status === "pending").length,
    totalValue: invoices.reduce((sum, i) => sum + Number(i.total_amount), 0),
    unpaidValue: invoices
      .filter((i) => i.payment_status !== "paid")
      .reduce(
        (sum, i) => sum + (Number(i.total_amount) - Number(i.paid_amount || 0)),
        0,
      ),
  };
}
