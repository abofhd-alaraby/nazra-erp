/**
 * Single source of truth for "which invoices count in money figures".
 *
 * Mirrors the DB function `public.is_approved_invoice(status, approval_status)`:
 * an invoice counts only when its approval is `approved` and it is not cancelled.
 * Drafts (approval_status = 'draft' / 'pending' / 'rejected') stay visible in the
 * invoices screen and in listings, but never enter sales, receivables or balance.
 *
 * Use `onlyCountedInvoices(query)` on any query whose rows feed a sum, and
 * `isCountedInvoice(row)` when rows are already in memory.
 */

export const COUNTED_INVOICE_APPROVAL_STATUS = "approved";
export const CANCELLED_INVOICE_STATUS = "cancelled";

/** Applies the counted-invoice filter to a PostgREST query builder and returns it. */
export function onlyCountedInvoices<T>(query: T, columnPrefix = ""): T {
  const builder = query as unknown as {
    eq(column: string, value: string): unknown;
    neq(column: string, value: string): unknown;
  };
  builder.eq(`${columnPrefix}approval_status`, COUNTED_INVOICE_APPROVAL_STATUS);
  builder.neq(`${columnPrefix}status`, CANCELLED_INVOICE_STATUS);
  return query;
}

/** Same rule for rows already fetched (needs status + approval_status). */
export function isCountedInvoice(row: {
  status?: string | null;
  approval_status?: string | null;
}): boolean {
  return (
    row.approval_status === COUNTED_INVOICE_APPROVAL_STATUS &&
    row.status !== CANCELLED_INVOICE_STATUS
  );
}
