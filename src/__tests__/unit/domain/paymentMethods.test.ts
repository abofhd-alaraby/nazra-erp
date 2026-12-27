import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';
import {
  EXPENSE_PAYMENT_METHODS,
  INVOICE_PAYMENT_METHODS,
  INVOICE_PAYMENT_METHOD_LABELS,
  isInvoicePaymentMethod,
} from '@/domain/payments/paymentMethods';
import { paymentSchema } from '@/lib/validations';

const basePayment = {
  customer_id: '00000000-0000-4000-8000-000000000001',
  amount: 100,
  payment_date: '2026-12-27',
};

describe('invoice payment methods', () => {
  it('accepts each of the five values the database enum carries', () => {
    for (const m of INVOICE_PAYMENT_METHODS) {
      expect(isInvoicePaymentMethod(m)).toBe(true);
      expect(paymentSchema.safeParse({ ...basePayment, payment_method: m }).success).toBe(true);
    }
  });

  it('rejects a value outside the enum, at run time and in the form schema', () => {
    for (const bad of ['credit_card', 'check', 'CASH', 'cash ', '', null, undefined, 1, {}]) {
      expect(isInvoicePaymentMethod(bad)).toBe(false);
      expect(paymentSchema.safeParse({ ...basePayment, payment_method: bad }).success).toBe(false);
    }
  });

  it('has a label for every value and no label for anything else', () => {
    expect(Object.keys(INVOICE_PAYMENT_METHOD_LABELS).sort()).toEqual([...INVOICE_PAYMENT_METHODS].sort());
  });

  it('keeps the expense domain separate: cash/bank/card is not the invoice list', () => {
    expect([...EXPENSE_PAYMENT_METHODS]).toEqual(['cash', 'bank', 'card']);
    // 'credit' is an invoice method and must not be offered as an expense method
    expect(EXPENSE_PAYMENT_METHODS as readonly string[]).not.toContain('credit');
    expect(INVOICE_PAYMENT_METHODS as readonly string[]).not.toContain('card');
  });
});

describe('the Edge copy of the list', () => {
  it('carries exactly the same values as src/domain/payments/paymentMethods.ts', () => {
    const src = readFileSync(resolve(__dirname, '../../../../domain/payments/paymentMethods.ts'), 'utf8');
    const edge = readFileSync(resolve(__dirname, '../../../../../../supabase/functions/_shared/payment-methods.ts'), 'utf8');
    const grab = (text: string) => {
      const m = text.match(/INVOICE_PAYMENT_METHODS\s*=\s*\[([^\]]*)\]/);
      if (!m) throw new Error('INVOICE_PAYMENT_METHODS not found');
      return m[1]
        .split(',')
        .map((s) => s.trim().replace(/^['"]|['"]$/g, ''))
        .filter(Boolean);
    };
    expect(grab(edge)).toEqual(grab(src));
    expect(grab(src)).toEqual([...INVOICE_PAYMENT_METHODS]);
  });
});
