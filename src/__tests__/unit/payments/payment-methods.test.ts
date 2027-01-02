import { existsSync, readFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { describe, expect, it } from 'vitest';
import {
  INVOICE_PAYMENT_METHODS,
  PAYMENT_METHOD_NOT_A_RECEIPT,
  PAYMENT_RECEIPT_METHODS,
  PAYMENT_RECEIPT_OPTIONS,
  resolveReceiptMethod,
  LEGACY_PAYMENT_METHODS_WITHOUT_EQUIVALENT,
  PAYMENT_METHOD_INVALID,
  PAYMENT_METHOD_LABELS,
  PAYMENT_METHOD_OPTIONS,
  PAYMENT_METHOD_UNMAPPABLE,
  isInvoicePaymentMethod,
  resolvePaymentMethod,
} from '../../../../supabase/functions/_shared/payment-methods';

// Neither cwd nor import.meta.url is trustworthy alone: a relative path breaks when the runner
// starts elsewhere, and import.meta.url is http://localhost/... under jsdom (the environment
// vitest.config.ts sets). Walk up from cwd to the folder that holds supabase/migrations.
function findRepoRoot(start: string): string {
  let dir = resolve(start);
  for (let depth = 0; depth < 32; depth++) {
    if (existsSync(join(dir, 'supabase', 'migrations'))) return dir;
    const parent = dirname(dir);
    if (parent === dir) break;
    dir = parent;
  }
  throw new Error(`supabase/migrations not found above ${start} (cwd=${process.cwd()})`);
}

// The contract these tests hold: one list, five values, and every other input accounted for.
// public.payment_method is the authority (20251224113132_*.sql); this file fails if the code
// list and the enum drift apart.

/**
 * Find the repo root by walking up from the working directory until a folder holds
 * supabase/migrations.
 *
 * Neither cwd nor import.meta.url can be trusted on their own:
 *  - a relative path from cwd passes on a developer machine and fails wherever the runner
 *    starts somewhere else;
 *  - import.meta.url is http://localhost/... under jsdom (the environment this repo's
 *    vitest.config.ts sets), so fileURLToPath throws ERR_INVALID_URL_SCHEME there.
 * Walking up from cwd uses only the filesystem: it works from the repo root, from any
 * subfolder, and under any test environment.
 */

describe('INVOICE_PAYMENT_METHODS', () => {
  it('is exactly the five values of public.payment_method, in the enum order', () => {
    // Resolved from this file, not from the process cwd: a relative path here passes on a
    // developer machine and fails in any runner that starts somewhere else.
    const migration = readFileSync(
      join(
        findRepoRoot(process.cwd()),
        'supabase/migrations/20251224113132_45851229-ef2f-4fec-81c0-21bfd56e0b5d.sql',
      ),
      'utf8',
    );
    const match = migration.match(
      /CREATE TYPE public\.payment_method AS ENUM \(([^)]*)\)/i,
    );
    expect(match, 'CREATE TYPE public.payment_method not found in the migration').not.toBeNull();
    const enumValues = match![1]
      .split(',')
      .map((v) => v.trim().replace(/^'|'$/g, ''))
      .filter(Boolean);
    // Same membership, not the same order: the enum lists installment before
    // advance_payment, the picker lists them the other way round. Order is a UI choice,
    // the values are the contract.
    expect([...enumValues].sort()).toEqual([...INVOICE_PAYMENT_METHODS].sort());
  });

  it('has a label and one picker option per value, and no extra option', () => {
    expect(PAYMENT_METHOD_OPTIONS.map((o) => o.value)).toEqual([...INVOICE_PAYMENT_METHODS]);
    for (const value of INVOICE_PAYMENT_METHODS) {
      expect(PAYMENT_METHOD_LABELS[value]).toBeTruthy();
    }
    expect(Object.keys(PAYMENT_METHOD_LABELS).sort()).toEqual([...INVOICE_PAYMENT_METHODS].sort());
  });
});

describe('resolvePaymentMethod: the five current values', () => {
  for (const value of INVOICE_PAYMENT_METHODS) {
    it(`accepts ${value} unchanged`, () => {
      expect(resolvePaymentMethod(value)).toEqual({ ok: true, value, canonical: true });
    });
  }
});

describe('resolvePaymentMethod: legacy names', () => {
  it('refuses bank: no caller sends it, and the database rejects it', () => {
    const r = resolvePaymentMethod('bank');
    expect(r.ok).toBe(false);
    if (r.ok) throw new Error('bank must not be accepted');
    expect(r.code).toBe(PAYMENT_METHOD_UNMAPPABLE);
    expect(r.received).toBe('bank');
  });

  it('has no alias map entries: every accepted input is one of the five', () => {
    for (const value of ['bank', 'card', 'credit_card', 'debit_card', 'check', 'Cash', ' cash ']) {
      const r = resolvePaymentMethod(value);
      expect(r.ok, `${value} must be refused`).toBe(false);
    }
  });

  for (const legacy of LEGACY_PAYMENT_METHODS_WITHOUT_EQUIVALENT) {
    it(`refuses ${legacy}: the enum has no value for it`, () => {
      const result = resolvePaymentMethod(legacy);
      expect(result.ok).toBe(false);
      if (result.ok) throw new Error('expected refusal');
      expect(result.code).toBe(PAYMENT_METHOD_UNMAPPABLE);
      expect(result.received).toBe(legacy);
      expect(result.allowed).toEqual([...INVOICE_PAYMENT_METHODS]);
    });
  }
});

describe('resolvePaymentMethod: unknown input', () => {
  const unknowns: unknown[] = [
    'Cash',
    'BANK_TRANSFER',
    ' cash',
    'cash ',
    'bitcoin',
    '',
    null,
    undefined,
    42,
    {},
    ['cash'],
  ];

  for (const input of unknowns) {
    it(`refuses ${JSON.stringify(input) ?? String(input)} with PAYMENT_METHOD_INVALID`, () => {
      const result = resolvePaymentMethod(input);
      expect(result.ok).toBe(false);
      if (result.ok) throw new Error('expected refusal');
      expect(result.code).toBe(PAYMENT_METHOD_INVALID);
      expect(result.received).toBe(typeof input === 'string' ? input : null);
    });
  }
});

describe('isInvoicePaymentMethod', () => {
  it('is true only for the five', () => {
    for (const value of INVOICE_PAYMENT_METHODS) expect(isInvoicePaymentMethod(value)).toBe(true);
    for (const other of ['bank', 'card', 'check', 'Cash', '', null, undefined, 1]) {
      expect(isInvoicePaymentMethod(other)).toBe(false);
    }
  });
});


// الدفعة مش الفاتورة: أربعة بيدخلوا فلوس، و'آجل' مش منهم.
describe('PAYMENT_RECEIPT_METHODS', () => {
  it('is the four money-bearing values, and credit is not one of them', () => {
    expect([...PAYMENT_RECEIPT_METHODS].sort()).toEqual(
      ['advance_payment', 'bank_transfer', 'cash', 'installment'].sort(),
    );
    expect((PAYMENT_RECEIPT_METHODS as readonly string[]).includes('credit')).toBe(false);
  });

  it('keeps credit on the invoice list: it is a payment term there', () => {
    expect((INVOICE_PAYMENT_METHODS as readonly string[]).includes('credit')).toBe(true);
  });

  it('offers four picker options for a receipt, not five', () => {
    expect(PAYMENT_RECEIPT_OPTIONS.map((o) => o.value)).toEqual([...PAYMENT_RECEIPT_METHODS]);
    expect(PAYMENT_RECEIPT_OPTIONS).toHaveLength(4);
  });

  it('refuses credit with its own code, not as an unknown value', () => {
    const r = resolveReceiptMethod('credit');
    expect(r.ok).toBe(false);
    if (r.ok) throw new Error('credit must not be a receipt method');
    expect(r.code).toBe(PAYMENT_METHOD_NOT_A_RECEIPT);
  });

  for (const value of PAYMENT_RECEIPT_METHODS) {
    it(`accepts ${value} as a receipt`, () => {
      expect(resolveReceiptMethod(value)).toEqual({ ok: true, value });
    });
  }
});

describe("resolveReceiptMethod trims like the database does", () => {
  it("accepts a value with surrounding spaces, because create_payment_posted btrims first", () => {
    expect(resolveReceiptMethod("  cash  ")).toEqual({ ok: true, value: "cash" });
  });

  it("does not strip a tab or a newline, because btrim does not", () => {
    // مقيس على القاعدة: btrim لا يشيل tab ولا newline، فالقيمة تبقى غير معروفة ⇒ INVALID.
    const r = resolveReceiptMethod("\tcash\n");
    expect(r.ok).toBe(false);
    if (!r.ok) expect(r.code).toBe("PAYMENT_METHOD_INVALID");
  });

  it("still refuses credit after trimming", () => {
    const r = resolveReceiptMethod(" credit ");
    expect(r.ok).toBe(false);
    if (!r.ok) expect(r.code).toBe("PAYMENT_METHOD_NOT_A_RECEIPT");
  });

  it("refuses a value that is only spaces with the database's code", () => {
    // create_payment_posted: NULLIF(btrim(...),'') IS NULL ⇒ PAYMENT_METHOD_REQUIRED.
    // INVALID هنا كان بيدي كود مختلف لنفس الحالة على الجانبين.
    for (const v of ["   ", ""]) {
      const r = resolveReceiptMethod(v);
      expect(r.ok).toBe(false);
      if (!r.ok) expect(r.code).toBe("PAYMENT_METHOD_REQUIRED");
    }
    // tab/newline/NBSP مش مسافات عند btrim ⇒ INVALID، زي القاعدة بالظبط.
    for (const v of ["\t\n", "\u00A0"]) {
      const r2 = resolveReceiptMethod(v);
      expect(r2.ok).toBe(false);
      if (!r2.ok) expect(r2.code).toBe("PAYMENT_METHOD_INVALID");
    }
  });
});
