import { beforeEach, describe, expect, it, vi } from "vitest";

/**
 * The customer list must not carry the money columns when the caller has no field
 * permission, and must carry them when it has. A row that was never asked for must
 * not print a zero: the column has to be absent from the object, not null and not 0.
 */

type Row = { id: string; name: string; current_balance?: number | null; credit_limit?: number | null };

const customersRows: Row[] = [
  { id: "c1", name: "أ" },
  { id: "c2", name: "ب" },
];

const moneyRows = [
  { id: "c1", current_balance: 385396.1, credit_limit: 50000 },
  { id: "c2", current_balance: 0, credit_limit: 0 },
];

const calls: Array<{ table: string; select?: string; filters: string[] }> = [];

function makeBuilder(table: string) {
  const record = { table, select: undefined as string | undefined, filters: [] as string[] };
  calls.push(record);
  const builder: Record<string, unknown> = {
    select(sel?: string) {
      record.select = sel;
      return builder;
    },
    order() {
      return builder;
    },
    range() {
      return builder;
    },
    eq() {
      record.filters.push("eq");
      return builder;
    },
    neq() {
      record.filters.push("neq");
      return builder;
    },
    gt() {
      record.filters.push("gt");
      return builder;
    },
    or() {
      record.filters.push("or");
      return builder;
    },
    in(column: string, ids: string[]) {
      record.filters.push(`in:${column}:${ids.join(",")}`);
      return builder;
    },
    then(resolve: (value: unknown) => unknown) {
      const payload =
        table === "customers_safe"
          ? { data: moneyRows.filter((m) => true), error: null }
          : { data: customersRows.map((r) => ({ ...r })), count: customersRows.length, error: null };
      return Promise.resolve(resolve(payload));
    },
  };
  return builder;
}

// The repository imports the write schema for its other methods; this test only
// exercises the read path, and the schema pulls a zod major that the shared test
// environment does not carry, so it is stubbed here.
vi.mock("@/lib/validations", () => ({
  customerWriteSchema: { parse: (value: unknown) => value },
}));

vi.mock("@/integrations/supabase/client", () => ({
  supabase: { from: (table: string) => makeBuilder(table) },
}));

const { customerRepository } = await import("@/lib/repositories/customerRepository");

describe("customerRepository.findAll money columns", () => {
  beforeEach(() => {
    calls.length = 0;
  });

  it("does not read the money view and returns rows without the columns when money is off", async () => {
    const result = await customerRepository.findAll({}, { key: "created_at", direction: "asc" }, { page: 1, pageSize: 25 }, { includeMoney: false });

    expect(calls.filter((c) => c.table === "customers_safe")).toHaveLength(0);
    expect(result.data).toHaveLength(2);
    for (const row of result.data as Row[]) {
      expect(Object.prototype.hasOwnProperty.call(row, "current_balance")).toBe(false);
      expect(Object.prototype.hasOwnProperty.call(row, "credit_limit")).toBe(false);
    }
  });

  it("reads the money view for the returned ids and merges the values when money is on", async () => {
    const result = await customerRepository.findAll({}, { key: "created_at", direction: "asc" }, { page: 1, pageSize: 25 }, { includeMoney: true });

    const moneyCalls = calls.filter((c) => c.table === "customers_safe");
    expect(moneyCalls).toHaveLength(1);
    expect(moneyCalls[0].select).toContain("current_balance");
    expect(moneyCalls[0].filters).toContain("in:id:c1,c2");

    const byId = new Map((result.data as Row[]).map((r) => [r.id, r]));
    expect(byId.get("c1")?.current_balance).toBe(385396.1);
    expect(byId.get("c1")?.credit_limit).toBe(50000);
    // A real zero stays a zero when it was actually read.
    expect(byId.get("c2")?.current_balance).toBe(0);
  });

  it("keeps the debtors filter on the server query", async () => {
    await customerRepository.findAll({ status: "debtors" }, { key: "created_at", direction: "asc" }, { page: 1, pageSize: 25 }, { includeMoney: true });
    const main = calls.find((c) => c.table === "customers");
    expect(main?.filters).toContain("gt");
  });
});
