/**
 * Payment methods: one list, read by both sides of the contract.
 *
 * The authority is the database. public.payment_method is an ENUM
 * ('cash','bank_transfer','credit','installment','advance_payment') created in
 * supabase/migrations/20251224113132_*.sql. A value outside it cannot be stored in
 * public.payments at all.
 *
 * Before this file the same five values were written out five times: the payment dialog,
 * two zod schemas, a cast in the settlement screen, the Edge function's PaymentData type,
 * and a CASE in the journal migration. The Edge function's copy was a different set of four
 * (cash, credit_card, bank_transfer, check). Any deploy from main brought that older
 * contract back, and the three values the app actually sends (credit, advance_payment,
 * installment) fell through it.
 *
 * Both sides import this file:
 *   - the Edge function: import from '../_shared/payment-methods.ts'
 *   - the app bundle:     import from '../../../supabase/functions/_shared/payment-methods'
 * It imports nothing, so neither runtime needs anything else to load it.
 *
 * NOT the same domain as public.expenses.payment_method, which is TEXT with
 * CHECK (payment_method IN ('cash','bank','card')), an older three-value expense domain.
 * Nothing from that domain is accepted here. The two lists must not be merged.
 */

/** The five values of public.payment_method, in the enum's order. */
export const INVOICE_PAYMENT_METHODS = [
  'cash',
  'bank_transfer',
  'credit',
  'advance_payment',
  'installment',
] as const;

export type InvoicePaymentMethod = (typeof INVOICE_PAYMENT_METHODS)[number];

/** Arabic labels for the picker, kept next to the values so the two cannot drift apart. */
export const PAYMENT_METHOD_LABELS: Readonly<Record<InvoicePaymentMethod, string>> = {
  cash: 'نقدي',
  bank_transfer: 'تحويل بنكي',
  credit: 'آجل',
  advance_payment: 'دفعة مقدمة',
  installment: 'تقسيط',
};

export const PAYMENT_METHOD_OPTIONS: ReadonlyArray<{ value: InvoicePaymentMethod; label: string }> =
  INVOICE_PAYMENT_METHODS.map((value) => ({ value, label: PAYMENT_METHOD_LABELS[value] }));

/**
 * القيم اللي ممكن تكون طريقة تحصيل — دفعة دخلها فلوس.
 *
 * 'credit' (آجل) مش هنا، مع إنه من الخمسة: «آجل» شرط دفع على الفاتورة (الفاتورة تفضل على العميل)،
 * not a receipt: it records that no money came in and the invoice stays on the customer.
 * القاعدة كمان بترفضه: create_payment_posted بترجع PAYMENT_METHOD_NOT_A_RECEIPT.
 *
 * الفاتورة بتفضل تقبل الخمسة (شروط الدفع). الدفعة بتقبل الأربعة دول بس.
 */
export const PAYMENT_RECEIPT_METHODS = [
  'cash',
  'bank_transfer',
  'advance_payment',
  'installment',
] as const;

export type PaymentReceiptMethod = (typeof PAYMENT_RECEIPT_METHODS)[number];

export const PAYMENT_RECEIPT_OPTIONS: ReadonlyArray<{ value: PaymentReceiptMethod; label: string }> =
  PAYMENT_RECEIPT_METHODS.map((value) => ({ value, label: PAYMENT_METHOD_LABELS[value] }));

export const PAYMENT_METHOD_NOT_A_RECEIPT = 'PAYMENT_METHOD_NOT_A_RECEIPT';
/** القيمة الفاضية أو المسافات فقط: القاعدة بترمي PAYMENT_METHOD_REQUIRED، فالـEdge بنفس الكود. */
export const PAYMENT_METHOD_REQUIRED = 'PAYMENT_METHOD_REQUIRED';

export function isPaymentReceiptMethod(value: unknown): value is PaymentReceiptMethod {
  return typeof value === 'string' && (PAYMENT_RECEIPT_METHODS as readonly string[]).includes(value);
}

export type ReceiptResolution =
  | { ok: true; value: PaymentReceiptMethod }
  | { ok: false; code: string; received: string | null; allowed: readonly string[] };

/**
 * طريقة الدفع لدفعة: لازم تكون واحدة من الأربعة اللي دخلها فلوس.
 * 'credit' بيرجع NOT_A_RECEIPT برسالة مستقلة — مش INVALID: القيمة معروفة، بس مش دفعة.
 */
export function resolveReceiptMethod(input: unknown): ReceiptResolution {
  // نفس btrim: مسافات عادية بس. القاعدة بتعمل btrim قبل التحقق، فـ'cash ' بتتقبل هناك.
  // مسافات عادية بس — زي btrim في Postgres بالظبط. trim() في JS بيشيل tab وnewline كمان،
  // فـ'\t\n' كان بيبقى «فاضي» هنا و«غير معروف» في القاعدة: نفس المدخل، كودين.
  const value = typeof input === 'string' ? input.replace(/^ +| +$/g, '') : input;
  if (isPaymentReceiptMethod(value)) return { ok: true, value };
  // مسافات فقط أو سلسلة فاضية: القاعدة بترمي PAYMENT_METHOD_REQUIRED (بعد btrim)، مش INVALID.
  if (value === '') {
    return { ok: false, code: PAYMENT_METHOD_REQUIRED, received: '', allowed: PAYMENT_RECEIPT_METHODS };
  }
  if (value === 'credit') {
    return { ok: false, code: PAYMENT_METHOD_NOT_A_RECEIPT, received: 'credit', allowed: PAYMENT_RECEIPT_METHODS };
  }
  return {
    ok: false,
    code: PAYMENT_METHOD_INVALID,
    received: typeof value === 'string' ? value : null,
    allowed: PAYMENT_RECEIPT_METHODS,
  };
}

/**
 * Old names with NO value in the enum. The old Edge contract accepted credit_card and check,
 * and the expense domain has bank, card and debit_card, but public.payment_method has no
 * card, no cheque and no 'bank' value. They are refused with PAYMENT_METHOD_UNMAPPABLE
 * instead of being coerced into a value that means something else.
 *
 * 'bank' sits here by decision, not by accident: nothing in the app sends it (the picker has
 * always sent bank_transfer), the database rejects it, and accepting it would open a value
 * that was closed. A value is only accepted when a real, currently-sent name needs it.
 */
export const LEGACY_PAYMENT_METHODS_WITHOUT_EQUIVALENT = [
  'bank',
  'card',
  'credit_card',
  'debit_card',
  'check',
] as const;

/**
 * Old names that still mean a value the enum has. Empty today: no caller sends one. The map
 * stays so a future transition has one declared place to put an alias, and so that adding one
 * is a visible line in a diff rather than an inline coercion.
 */
export const LEGACY_PAYMENT_METHOD_ALIASES: Readonly<Record<string, InvoicePaymentMethod>> = {};

export const PAYMENT_METHOD_INVALID = 'PAYMENT_METHOD_INVALID';
export const PAYMENT_METHOD_UNMAPPABLE = 'PAYMENT_METHOD_UNMAPPABLE';

export function isInvoicePaymentMethod(value: unknown): value is InvoicePaymentMethod {
  return typeof value === 'string' && (INVOICE_PAYMENT_METHODS as readonly string[]).includes(value);
}

export type PaymentMethodResolution =
  | { ok: true; value: InvoicePaymentMethod; canonical: true }
  | { ok: true; value: InvoicePaymentMethod; canonical: false; alias: string }
  | {
      ok: false;
      code: typeof PAYMENT_METHOD_INVALID | typeof PAYMENT_METHOD_UNMAPPABLE;
      received: string | null;
      allowed: readonly string[];
    };

/**
 * Turn whatever a caller sent into the value the database will store, or say why it cannot.
 *
 * ok and canonical: one of the five, used as is.
 * ok and alias: a legacy name that means a value the enum has. Callers log it so the old
 *   client can be found and fixed.
 * not ok: nothing is written. 'unmappable' means a known legacy name with no enum
 *   equivalent; 'invalid' means the value is not recognised at all (typo, empty, wrong type).
 */
export function resolvePaymentMethod(input: unknown): PaymentMethodResolution {
  if (isInvoicePaymentMethod(input)) {
    return { ok: true, value: input, canonical: true };
  }

  if (typeof input === 'string') {
    if (Object.prototype.hasOwnProperty.call(LEGACY_PAYMENT_METHOD_ALIASES, input)) {
      return {
        ok: true,
        value: LEGACY_PAYMENT_METHOD_ALIASES[input],
        canonical: false,
        alias: input,
      };
    }
    if ((LEGACY_PAYMENT_METHODS_WITHOUT_EQUIVALENT as readonly string[]).includes(input)) {
      return {
        ok: false,
        code: PAYMENT_METHOD_UNMAPPABLE,
        received: input,
        allowed: INVOICE_PAYMENT_METHODS,
      };
    }
    return { ok: false, code: PAYMENT_METHOD_INVALID, received: input, allowed: INVOICE_PAYMENT_METHODS };
  }

  return { ok: false, code: PAYMENT_METHOD_INVALID, received: null, allowed: INVOICE_PAYMENT_METHODS };
}
