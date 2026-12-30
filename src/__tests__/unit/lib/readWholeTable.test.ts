import { describe, expect, it, vi } from "vitest";
import {
  EXPORT_PAGE_SIZE,
  readWholeTable,
  type PageResult,
} from "@/lib/backup/readWholeTable";

/** A fake table: `total` rows, and the server never returns more than `cap` per request. */
function fakeTable(options: {
  total: number;
  cap?: number;
  failOnPage?: number;
  errorMessage?: string;
}) {
  const { total, cap = EXPORT_PAGE_SIZE, failOnPage, errorMessage } = options;
  const calls: Array<[number, number]> = [];
  const rows = Array.from({ length: total }, (_, i) => ({ id: `row-${i}` }));

  const selectPage = vi.fn(
    async (from: number, to: number): Promise<PageResult> => {
      calls.push([from, to]);
      if (failOnPage !== undefined && calls.length === failOnPage) {
        return { data: null, error: { message: errorMessage ?? "boom" } };
      }
      const wanted = to - from + 1;
      const size = Math.min(wanted, cap);
      return { data: rows.slice(from, from + size), error: null, count: total };
    },
  );

  return { selectPage, calls };
}

describe("readWholeTable", () => {
  it("pages through a table larger than the API cap and reads every row", async () => {
    const { selectPage, calls } = fakeTable({ total: 2500 });

    const result = await readWholeTable("invoices", { selectPage });

    expect(result.complete).toBe(true);
    expect(result.error).toBeNull();
    expect(result.rows).toHaveLength(2500);
    expect(result.total).toBe(2500);
    expect(calls).toEqual([
      [0, 999],
      [1000, 1999],
      [2000, 2999],
    ]);
  });

  it("stops as soon as the row count is met, without a wasted extra request", async () => {
    const { selectPage, calls } = fakeTable({ total: 1000 });

    const result = await readWholeTable("customers", { selectPage });

    expect(result.complete).toBe(true);
    expect(result.rows).toHaveLength(1000);
    expect(calls).toEqual([[0, 999]]);
  });

  it("uses a short page as the end signal when the server reports no count", async () => {
    const rows = Array.from({ length: 1000 }, (_, i) => ({ id: `row-${i}` }));
    const calls: Array<[number, number]> = [];
    const selectPage = vi.fn(
      async (from: number, to: number): Promise<PageResult> => {
        calls.push([from, to]);
        return { data: rows.slice(from, to + 1), error: null, count: null };
      },
    );

    const result = await readWholeTable("customers", { selectPage });

    expect(result.complete).toBe(true);
    expect(result.rows).toHaveLength(1000);
    expect(calls).toEqual([
      [0, 999],
      [1000, 1999],
    ]);
  });

  it("keeps paging when the project's cap is below the page size", async () => {
    const { selectPage, calls } = fakeTable({ total: 1200, cap: 500 });

    const result = await readWholeTable("journal_entries", { selectPage });

    expect(result.complete).toBe(true);
    expect(result.rows).toHaveLength(1200);
    expect(calls).toEqual([
      [0, 999],
      [500, 999],
      [1000, 1499],
    ]);
  });

  it("reports a failed read instead of an empty table", async () => {
    const { selectPage } = fakeTable({
      total: 2500,
      failOnPage: 1,
      errorMessage: "permission denied for table invoices",
    });

    const result = await readWholeTable("invoices", { selectPage });

    expect(result.complete).toBe(false);
    expect(result.rows).toHaveLength(0);
    expect(result.error).toBe("permission denied for table invoices");
  });

  it("keeps the rows it read and marks the table incomplete when a later page fails", async () => {
    const { selectPage } = fakeTable({
      total: 2500,
      failOnPage: 2,
      errorMessage: "statement timeout",
    });

    const result = await readWholeTable("invoices", { selectPage });

    expect(result.complete).toBe(false);
    expect(result.rows).toHaveLength(1000);
    expect(result.total).toBe(2500);
    expect(result.error).toBe("statement timeout");
  });

  it("does not loop forever on a server that keeps returning rows", async () => {
    const selectPage = vi.fn(
      async (from: number, to: number): Promise<PageResult> => ({
        data: Array.from({ length: to - from + 1 }, () => ({ id: "x" })),
        error: null,
        count: null,
      }),
    );

    const result = await readWholeTable("tasks", { selectPage, maxPages: 3 });

    expect(result.complete).toBe(false);
    expect(result.error).toContain("الحد الأقصى للصفحات");
    expect(selectPage).toHaveBeenCalledTimes(3);
  });
});
