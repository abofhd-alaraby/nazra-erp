/**
 * The invoice-payment methods, once.
 *
 * These five are the values of the database enum public.payment_method, which is the authority:
 * a value outside the enum cannot be stored in public.payments at all. The Edge function checks
 * the same list at run time before it calls the RPC, so a bad value comes back as
 * PAYMENT_METHOD_INVALID (400) instead of a Postgres 22P02 from three layers down.
 *
 * src/domain/payments/paymentMethods.ts mirrors this list for the app bundle, which cannot import
 * a Deno module. src/__tests__/unit/domain/paymentMethods.test.ts fails if the two ever drift.
 *
 * Not the same list as an expense's payment method: public.expenses.payment_method is TEXT with
 * CHECK (payment_method IN ('cash','bank','card')) — a separate, older three-value domain that
 * 20260424190033 maps to CASH/BANK for the journal. Do not merge the two.
 */
export const INVOICE_PAYMENT_METHODS = [
  'cash',
  'bank_transfer',
  'credit',
  'advance_payment',
  'installment',
] as const;

export type InvoicePaymentMethod = (typeof INVOICE_PAYMENT_METHODS)[number];

export const PAYMENT_METHOD_INVALID = 'PAYMENT_METHOD_INVALID';

export function isInvoicePaymentMethod(v: unknown): v is InvoicePaymentMethod {
  return typeof v === 'string' && (INVOICE_PAYMENT_METHODS as readonly string[]).includes(v);
}
