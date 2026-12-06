/**
 * Guard for payments taken against an invoice.
 *
 * A payment belongs to an approved invoice only. Money recorded against a draft
 * has no accounting document behind it: the draft is not part of any journal,
 * sale or receivable, so the payment would sit on nothing.
 *
 * The rule is the same one the rest of the system uses for money figures
 * (`public.is_approved_invoice(status, approval_status)` in the database,
 * `src/lib/queries/invoiceFilters.ts` in the client): approved and not cancelled.
 *
 * Kept in _shared, free of Deno-only imports, so it can be unit tested with node.
 */

export interface InvoiceApprovalState {
  invoice_number?: string | null;
  status?: string | null;
  approval_status?: string | null;
}

/** Returns the user-facing reason to refuse, or null when the payment may proceed. */
export function paymentBlockedReason(invoice: InvoiceApprovalState): string | null {
  const number = invoice.invoice_number ? ` ${invoice.invoice_number}` : '';

  if (invoice.status === 'cancelled') {
    return `الفاتورة${number} ملغاة، مينفعش يتسجل عليها دفعة.`;
  }

  if (invoice.approval_status !== 'approved') {
    return `الفاتورة${number} مش معتمدة. لازم تعتمدها الأول قبل تسجيل أي دفعة عليها.`;
  }

  return null;
}
