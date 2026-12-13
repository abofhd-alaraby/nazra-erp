import { describe, expect, it } from 'vitest';
import { MONEY_PENDING_HINT, MONEY_PERMISSION_HINT, moneyOutputDenial } from '@/lib/invoices/moneyOutput';

describe('moneyOutputDenial', () => {
  it('lets an allowed role produce the file', () => {
    expect(moneyOutputDenial({ canSeeInvoiceMoney: true, moneyKnown: true })).toBeNull();
  });

  it('refuses a role without the invoice money field', () => {
    expect(moneyOutputDenial({ canSeeInvoiceMoney: false, moneyKnown: true })).toBe(MONEY_PERMISSION_HINT);
  });

  it('refuses while the permissions are still loading', () => {
    expect(moneyOutputDenial({ canSeeInvoiceMoney: true, moneyKnown: false })).toBe(MONEY_PENDING_HINT);
  });
});
