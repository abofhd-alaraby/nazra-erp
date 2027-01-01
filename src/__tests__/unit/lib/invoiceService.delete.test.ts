import { describe, it, expect, vi, beforeEach } from "vitest";

/**
 * deleteInvoice must issue exactly ONE delete, on invoices.
 * invoice_items.invoice_id is ON DELETE CASCADE, so a second delete on the
 * child table is what used to leave orphaned state when the parent delete
 * failed (any invoice carrying a payment row).
 */
const state = vi.hoisted(() => ({
  calls: [] as string[],
  allowed: true,
  error: null as null | { message: string },
}));

vi.mock("@/integrations/supabase/client", () => ({
  supabase: {
    from: (table: string) => {
      state.calls.push(`from:${table}`);
      const chain = {
        delete: () => {
          state.calls.push(`${table}.delete`);
          return chain;
        },
        eq: (column: string) => {
          state.calls.push(`${table}.eq(${column})`);
          return {
            then: (resolve: (v: unknown) => void) =>
              resolve({ data: null, error: state.error }),
          };
        },
      };
      return chain;
    },
  },
}));

vi.mock("@/lib/api/secureOperations", () => ({
  verifyPermissionOnServer: async () => state.allowed,
}));

import { deleteInvoice } from "@/lib/services/invoiceService";

describe("deleteInvoice", () => {
  beforeEach(() => {
    state.calls = [];
    state.allowed = true;
    state.error = null;
  });

  it("issues one delete, on invoices, and never touches invoice_items", async () => {
    await deleteInvoice("inv-1");
    expect(state.calls).toEqual([
      "from:invoices",
      "invoices.delete",
      "invoices.eq(id)",
    ]);
    expect(state.calls.some((c) => c.includes("invoice_items"))).toBe(false);
  });

  it("rejects before any delete when the permission check fails", async () => {
    state.allowed = false;
    await expect(deleteInvoice("inv-1")).rejects.toThrow("UNAUTHORIZED");
    expect(state.calls).toEqual([]);
  });

  it("surfaces a blocked delete and still touches nothing else", async () => {
    state.error = {
      message: 'violates foreign key constraint "payments_invoice_id_fkey"',
    };
    await expect(deleteInvoice("inv-1")).rejects.toBeTruthy();
    expect(state.calls).toEqual([
      "from:invoices",
      "invoices.delete",
      "invoices.eq(id)",
    ]);
    expect(state.calls.some((c) => c.includes("invoice_items"))).toBe(false);
  });
});
