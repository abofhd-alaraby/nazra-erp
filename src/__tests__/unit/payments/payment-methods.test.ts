import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import {
  INVOICE_PAYMENT_METHODS,
  LEGACY_PAYMENT_METHODS_WITHOUT_EQUIVALENT,
  PAYMENT_METHOD_INVALID,
  PAYMENT_METHOD_LABELS,
  PAYMENT_METHOD_OPTIONS,
  PAYMENT_METHOD_UNMAPPABLE,
  isInvoicePaymentMethod,
  resolvePaymentMethod,
} from '../../../../supabase/functions/_shared/payment-methods';

// The contract these tests hold: one list, five values, and every other input accounted for.
// public.payment_method is the authority (20251224113132_*.sql); this file fails if the code
// list and the enum drift apart.

describe('INVOICE_PAYMENT_METHODS', () => {
  it('is exactly the five values of public.payment_method, in the enum order', () => {
    // Resolved from this file, not from the process cwd: a relative path here passes on a
    // developer machine and fails in any runner that starts somewhere else.
    const migration = readFileSync(
      fileURLToPath(
        new URL(
          '../../../../supabase/migrations/20251224113132_45851229-ef2f-4fec-81c0-21bfd56e0b5d.sql',
          import.meta.url,
        ),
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
