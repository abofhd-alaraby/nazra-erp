import { describe, expect, it, vi } from "vitest";
import {
  COUNT_MISSING_ERROR,
  EXPORT_PAGE_SIZE,
  readWholeTable,
  type CountResult,
  type PageResult,
} from "@/lib/backup/readWholeTable";

/**
 * A fake table: `total` rows, and the server never returns more than `cap` per
 * request. Every knob here stands for something the real API does: a missing
 * count, a count that moves, a page that fails, rows that repeat.
 */
function fakeTable(options: {
  total: number;
  cap?: number;
  failOnPage?: number;
  errorMessage?: string;
  reportCount?: boolean;
  countPerPage?: Array<number | null>;
  sealCount?: number;
  sealError?: string;
}) {
  const {
    total,
    cap = EXPORT_PAGE_SIZE,
    failOnPage,
    errorMessage,
    reportCount = true,
  } = options;
  const calls: Array<[number, number]> = [];
  const rows = Array.from({ length: total }, (_, i) => ({
    id: `row-${String(i).padStart(6, "0")}`,
  }));

  const selectPage = vi.fn(
    async (from: number, to: number): Promise<PageResult> => {
      calls.push([from, to]);
      const pageIndex = calls.length - 1;
      if (failOnPage !== undefined && calls.length === failOnPage) {
        return { data: null, error: { message: errorMessage ?? "boom" } };
      }
      const wanted = to - from + 1;
      const size = Math.min(wanted, cap);
      const count =
        options.countPerPage?.[pageIndex] ?? (reportCount ? total : null);
      return {
        data: rows.slice(from, from + size),
        error: null,
        count,
      };
    },
  );

  const selectCount = vi.fn(async (): Promise<CountResult> => {
    if (options.sealError) {
      return { count: null, error: { message: options.sealError } };
    }
    return { count: options.sealCount ?? total, error: null };
  });

  return { selectPage, selectCount, calls, rows };
}

describe("readWholeTable", () => {
  it("pages through a table larger than the API cap and reads every row", async () => {
    const { selectPage, selectCount, calls } = fakeTable({ total: 2500 });

    const result = await readWholeTable("invoices", {
      selectPage,
      selectCount,
    });

    expect(result.status).toBe("complete");
    expect(result.complete).toBe(true);
    expect(result.error).toBeNull();
    expect(result.rows).toHaveLength(2500);
    expect(result.total).toBe(2500);
    expect(calls).toEqual([
      [0, 999],
      [1000, 1999],
      [2000, 2999],
    ]);
    // The count is re-read once after the last page: the seal.
    expect(selectCount).toHaveBeenCalledTimes(1);
  });

  it("stops as soon as the row count is met, without a wasted extra page", async () => {
    const { selectPage, selectCount, calls } = fakeTable({ total: 1000 });

    const result = await readWholeTable("customers", {
      selectPage,
      selectCount,
    });

    expect(result.status).toBe("complete");
    expect(result.rows).toHaveLength(1000);
    expect(calls).toEqual([[0, 999]]);
  });

  it("does not treat a short page as the end when the server reports no count", async () => {
    const { selectPage, selectCount, calls } = fakeTable({
      total: 1000,
      reportCount: false,
    });

    const result = await readWholeTable("customers", {
      selectPage,
      selectCount,
    });

    // The rows came back, but nothing proves the table is whole.
    expect(result.rows).toHaveLength(1000);
    expect(result.status).toBe("incomplete");
    expect(result.complete).toBe(false);
    expect(result.reason).toBe("count-missing");
    expect(result.error).toBe(COUNT_MISSING_ERROR);
    // The short page is probed instead of being taken as the end.
    expect(calls).toEqual([
      [0, 999],
      [1000, 1999],
    ]);
    // No count, so the seal has nothing to compare against and is not run.
    expect(selectCount).not.toHaveBeenCalled();
  });

  it("keeps paging when the project's cap is below the page size", async () => {
    const { selectPage, selectCount, calls } = fakeTable({
      total: 1200,
      cap: 500,
    });

    const result = await readWholeTable("journal_entries", {
      selectPage,
      selectCount,
    });

    expect(result.status).toBe("complete");
    expect(result.rows).toHaveLength(1200);
    expect(calls).toEqual([
      [0, 999],
      [500, 999],
      [1000, 1499],
    ]);
  });

  it("reports a failed read instead of an empty table", async () => {
    const { selectPage, selectCount } = fakeTable({
      total: 2500,
      failOnPage: 1,
      errorMessage: "permission denied for table invoices",
    });

    const result = await readWholeTable("invoices", {
      selectPage,
      selectCount,
    });

    expect(result.status).toBe("incomplete");
    expect(result.complete).toBe(false);
    expect(result.rows).toHaveLength(0);
    expect(result.error).toBe("permission denied for table invoices");
    expect(result.reason).toBe("page-error");
  });

  it("keeps the rows it read and marks the table incomplete when a later page fails", async () => {
    const { selectPage, selectCount } = fakeTable({
      total: 2500,
      failOnPage: 2,
      errorMessage: "statement timeout",
    });

    const result = await readWholeTable("invoices", {
      selectPage,
      selectCount,
    });

    expect(result.status).toBe("incomplete");
    expect(result.rows).toHaveLength(1000);
    expect(result.total).toBe(2500);
    expect(result.error).toBe("statement timeout");
  });

  it("does not loop forever on a server that keeps returning rows", async () => {
    const selectPage = vi.fn(
      async (from: number, to: number): Promise<PageResult> => ({
        data: Array.from({ length: to - from + 1 }, (_, i) => ({
          id: `x-${String(from + i).padStart(6, "0")}`,
        })),
        error: null,
        count: null,
      }),
    );
    const selectCount = vi.fn(async (): Promise<CountResult> => ({
      count: null,
      error: null,
    }));

    const result = await readWholeTable("tasks", {
      selectPage,
      selectCount,
      maxPages: 3,
    });

    expect(result.status).toBe("incomplete");
    expect(result.error).toContain("الحد الأقصى للصفحات");
    expect(selectPage).toHaveBeenCalledTimes(3);
  });

  it("names a table that returned no rows instead of calling it empty", async () => {
    const { selectPage, selectCount } = fakeTable({ total: 0 });

    const result = await readWholeTable("suppliers", {
      selectPage,
      selectCount,
    });

    expect(result.rows).toHaveLength(0);
    expect(result.status).toBe("empty-or-denied");
    expect(result.complete).toBe(false);
    expect(result.reason).toBe("zero-rows");
    expect(result.error).toBeNull();
  });

  it("names a table that returned no rows and no count the same way", async () => {
    const { selectPage, selectCount } = fakeTable({
      total: 0,
      reportCount: false,
    });

    const result = await readWholeTable("suppliers", {
      selectPage,
      selectCount,
    });

    expect(result.status).toBe("empty-or-denied");
    expect(result.reason).toBe("zero-rows");
  });

  it("stops when a later page reports a different count, because the pages are not one snapshot", async () => {
    const { selectPage, selectCount, calls } = fakeTable({
      total: 2500,
      countPerPage: [2500, 2600],
    });

    const result = await readWholeTable("invoices", {
      selectPage,
      selectCount,
    });

    expect(result.status).toBe("incomplete");
    expect(result.reason).toBe("count-changed");
    expect(result.error).toContain("2600");
    // The suspect page is not added to the rows.
    expect(result.rows).toHaveLength(1000);
    expect(calls).toHaveLength(2);
  });

  it("stops when a row repeats across pages, because the pages are not one snapshot", async () => {
    const rows = Array.from({ length: 1500 }, (_, i) => ({
      id: `row-${String(i).padStart(6, "0")}`,
    }));
    const selectPage = vi.fn(
      async (from: number, _to: number): Promise<PageResult> => {
        // Page two continues at 1000 as it should, but carries row 500 again:
        // the boundary looks right, the identity does not.
        const data =
          from === 0 ? rows.slice(0, 1000) : [...rows.slice(1000), rows[500]];
        return { data, error: null, count: 1500 };
      },
    );
    const selectCount = vi.fn(async (): Promise<CountResult> => ({
      count: 1500,
      error: null,
    }));

    const result = await readWholeTable("invoices", {
      selectPage,
      selectCount,
    });

    expect(result.status).toBe("incomplete");
    expect(result.reason).toBe("duplicate-row");
  });

  it("stops when a page does not continue the previous page's ids", async () => {
    const selectPage = vi.fn(async (from: number): Promise<PageResult> => {
      const ids =
        from === 0
          ? ["row-000000", "row-000001"]
          : ["row-000000", "row-000002"];
      return {
        data: ids.map((id) => ({ id })),
        error: null,
        count: 4,
      };
    });
    const selectCount = vi.fn(async (): Promise<CountResult> => ({
      count: 4,
      error: null,
    }));

    const result = await readWholeTable("invoices", {
      selectPage,
      selectCount,
      pageSize: 2,
    });

    expect(result.status).toBe("incomplete");
    expect(result.reason).toBe("page-order");
  });

  it("stops when the count moved after the last page, even though every page agreed", async () => {
    const { selectPage, selectCount } = fakeTable({
      total: 1500,
      sealCount: 1600,
    });

    const result = await readWholeTable("invoices", {
      selectPage,
      selectCount,
    });

    expect(result.rows).toHaveLength(1500);
    expect(result.status).toBe("incomplete");
    expect(result.reason).toBe("count-changed-after-read");
  });

  it("does not call the read complete when the closing count cannot be read", async () => {
    const { selectPage, selectCount } = fakeTable({
      total: 1500,
      sealError: "statement timeout",
    });

    const result = await readWholeTable("invoices", {
      selectPage,
      selectCount,
    });

    expect(result.status).toBe("incomplete");
    expect(result.reason).toBe("seal-failed");
  });

  it("records the identity of every page it read", async () => {
    const { selectPage, selectCount } = fakeTable({ total: 1500 });

    const result = await readWholeTable("invoices", {
      selectPage,
      selectCount,
    });

    expect(result.pages).toHaveLength(2);
    expect(result.pages[0]).toMatchObject({
      page: 0,
      from: 0,
      to: 999,
      returned: 1000,
      count: 1500,
      firstId: "row-000000",
      lastId: "row-000999",
    });
    expect(result.pages[1]).toMatchObject({
      page: 1,
      from: 1000,
      returned: 500,
      firstId: "row-001000",
      lastId: "row-001499",
    });
  });
});
