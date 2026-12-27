/**
 * The invoice-payment methods, once — the app-side half.
 *
 * The authority is the database enum public.payment_method; these five are its values, and the
 * form schema, the dialog's select, the API client's types and the Edge function all read from a
 * list shaped like this one. supabase/functions/_shared/payment-methods.ts is the Edge copy
 * (a Deno function cannot import from src/); a unit test fails if the two lists ever disagree.
 *
 * An expense's payment method is a different domain — public.expenses.payment_method is TEXT with
 * CHECK (payment_method IN ('cash','bank','card')). EXPENSE_PAYMENT_METHODS below is that one, and
 * it is not interchangeable with the invoice list.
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

export const INVOICE_PAYMENT_METHOD_LABELS: Record<InvoicePaymentMethod, string> = {
  cash: 'نقدي',
  bank_transfer: 'تحويل بنكي',
  credit: 'آجل',
  advance_payment: 'دفعة مقدمة',
  installment: 'تقسيط',
};

export const EXPENSE_PAYMENT_METHODS = ['cash', 'bank', 'card'] as const;
export type ExpensePaymentMethod = (typeof EXPENSE_PAYMENT_METHODS)[number];
