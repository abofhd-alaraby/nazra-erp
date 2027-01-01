/**
 * Reads a whole table for the backup export, one page at a time.
 *
 * The Supabase API caps how many rows one request returns (the project's
 * "Max Rows" setting, 1000 by default). Three failure modes hide behind a
 * plain `select("*")`:
 *   - a request that errors comes back as `data: null`, which the export used
 *     to write as an empty table,
 *   - a request past the cap comes back truncated, with no hint that rows
 *     were left behind, and
 *   - a row-level-security policy filters rows out silently, so a refused read
 *     and a genuinely empty table both look like zero rows.
 *
 * This reader never guesses:
 *   - it pages until the table is exhausted and only calls the table complete
 *     when the server's own row count was reached,
 *   - without a server count it keeps probing past a short page and finishes
 *     as incomplete, never as done (a short page alone proves nothing),
 *   - every page must report the same count, its row ids must continue the
 *     previous page's and must not repeat, and the count is re-read once after
 *     the last page: equal totals alone do not prove one snapshot, so the
 *     pages have to agree on identity, and
 *   - a read that returns no rows is reported as "empty or not permitted",
 *     never as an empty table.
 */

/** Rows asked for per request. The default API cap; the reader adapts if the project's is lower. */
export const EXPORT_PAGE_SIZE = 1000;

/** Hard stop so a misbehaving table can't loop forever (200 pages). */
export const EXPORT_MAX_PAGES = 200;

/**
 * complete          every row was read and the server's count was reached.
 * incomplete        the read stopped short, or could not be proven whole.
 * empty-or-denied   zero rows came back with no error: empty, or hidden by a
 *                   row-level-security policy. The two cannot be told apart
 *                   from the client, so the export names both.
 */
export type TableReadStatus = "complete" | "incomplete" | "empty-or-denied";

/** Why the read stopped where it did. Machine-readable; the screen maps it to Arabic. */
export type TableReadReason =
  | "ok"
  | "zero-rows"
  | "count-missing"
  | "count-changed"
  | "count-changed-after-read"
  | "page-order"
  | "duplicate-row"
  | "short-of-count"
  | "page-error"
  | "seal-failed"
  | "max-pages";

/** What one page contributed, kept so the export can show the snapshot it read. */
export interface PageIdentity {
  page: number;
  from: number;
  to: number;
  returned: number;
  count: number | null;
  firstId: string | null;
  lastId: string | null;
}

export interface WholeTableRead {
  /** Rows actually read. Partial when `status` is not "complete". */
  rows: unknown[];
  /** True only when `status` is "complete". Kept for callers that only need the flag. */
  complete: boolean;
  status: TableReadStatus;
  /** Total rows the server reported, when it reported one. */
  total: number | null;
  /** Why the read is not complete, or null when it is. */
  error: string | null;
  reason: TableReadReason;
  /** One entry per page read, in order. */
  pages: PageIdentity[];
}

export type PageResult = {
  data: unknown[] | null;
  error: { message?: string } | null;
  count?: number | null;
};

export type CountResult = {
  count: number | null;
  error: { message?: string } | null;
};

export interface ReadWholeTableOptions {
  pageSize?: number;
  maxPages?: number;
  /** Injectable for tests; defaults to the app's Supabase client. */
  selectPage?: (from: number, to: number) => Promise<PageResult>;
  /**
   * Reads the table's row count on its own: the snapshot seal, read once after
   * the last page. Defaults to the app's Supabase client. Tests inject it so the
   * seal runs against their fake instead of the network.
   */
  selectCount?: () => Promise<CountResult>;
}

function defaultSelectPage(tableName: string) {
  return async (from: number, to: number): Promise<PageResult> => {
    // Imported lazily so tests can inject their own page reader without the
    // Supabase client's env wiring.
    const { supabase } = await import("@/integrations/supabase/client");
    const query = supabase.from(tableName as never).select("*", {
      count: "exact",
    }) as unknown as {
      order: (
        column: string,
        options: { ascending: boolean },
      ) => {
        range: (from: number, to: number) => PromiseLike<PageResult>;
      };
    };
    // Ordered by id so a page can neither repeat nor skip a row.
    return query.order("id", { ascending: true }).range(from, to);
  };
}

function defaultSelectCount(tableName: string) {
  return async (): Promise<CountResult> => {
    const { supabase } = await import("@/integrations/supabase/client");
    const result = (await supabase
      .from(tableName as never)
      .select("*", { count: "exact", head: true })) as unknown as CountResult;
    return { count: result.count ?? null, error: result.error ?? null };
  };
}

type RowId = string | number;

function idOf(row: unknown): RowId | null {
  if (!row || typeof row !== "object") return null;
  const value = (row as { id?: unknown }).id;
  if (typeof value === "string") return value;
  if (typeof value === "number") return value;
  return null;
}

/** Compares two row ids the way the server ordered them, or null when they are not comparable. */
function compareIds(a: RowId, b: RowId): number | null {
  if (typeof a === "string" && typeof b === "string") {
    if (a === b) return 0;
    return a < b ? -1 : 1;
  }
  if (typeof a === "number" && typeof b === "number") return a - b;
  return null;
}

function idKey(id: RowId): string {
  return `${typeof id}:${String(id)}`;
}

export const COUNT_MISSING_ERROR =
  "الخادم مابلّغش بعدد صفوف الجدول، فمفيش دليل إن الجدول كامل";

export async function readWholeTable(
  tableName: string,
  options: ReadWholeTableOptions = {},
): Promise<WholeTableRead> {
  const requestedPageSize = options.pageSize ?? EXPORT_PAGE_SIZE;
  const maxPages = options.maxPages ?? EXPORT_MAX_PAGES;
  const selectPage = options.selectPage ?? defaultSelectPage(tableName);
  const selectCount = options.selectCount ?? defaultSelectCount(tableName);

  const rows: unknown[] = [];
  const pages: PageIdentity[] = [];
  const seenIds = new Set<string>();
  let total: number | null = null;
  let step = requestedPageSize;
  let from = 0;
  let lastId: RowId | null = null;
  /** Set when a page came back shorter than asked for while the server reported no count. */
  let shortPageWithoutCount = false;

  const incomplete = (
    reason: TableReadReason,
    error: string,
  ): WholeTableRead => ({
    rows,
    total,
    pages,
    complete: false,
    status: "incomplete",
    reason,
    error,
  });

  const emptyOrDenied = (): WholeTableRead => ({
    rows,
    total,
    pages,
    complete: false,
    status: "empty-or-denied",
    reason: "zero-rows",
    error: null,
  });

  const sealedComplete = async (): Promise<WholeTableRead> => {
    let seal: CountResult;
    try {
      seal = await selectCount();
    } catch (error) {
      return incomplete(
        "seal-failed",
        `تعذّر تثبيت العدد بعد آخر صفحة: ${
          error instanceof Error ? error.message : String(error)
        }`,
      );
    }
    if (seal.error) {
      return incomplete(
        "seal-failed",
        `تعذّر تثبيت العدد بعد آخر صفحة: ${
          seal.error.message || "فشلت قراءة العدد"
        }`,
      );
    }
    if (
      typeof seal.count === "number" &&
      total !== null &&
      seal.count !== total
    ) {
      return incomplete(
        "count-changed-after-read",
        `تغيّر عدد الصفوف بعد آخر صفحة (${total} ثم ${seal.count}) — الصفحات مش من نفس اللقطة`,
      );
    }
    return {
      rows,
      total,
      pages,
      complete: true,
      status: "complete",
      reason: "ok",
      error: null,
    };
  };

  for (let page = 0; page < maxPages; page += 1) {
    let result: PageResult;
    try {
      result = await selectPage(from, from + step - 1);
    } catch (error) {
      return incomplete(
        "page-error",
        error instanceof Error ? error.message : String(error),
      );
    }

    if (result.error) {
      return incomplete(
        "page-error",
        result.error.message || "فشلت قراءة الجدول من قاعدة البيانات",
      );
    }

    const batch = result.data ?? [];
    const pageCount = typeof result.count === "number" ? result.count : null;

    // Snapshot identity, check 1: the count must not move between pages.
    if (pageCount !== null) {
      if (total === null) {
        total = pageCount;
      } else if (pageCount !== total) {
        return incomplete(
          "count-changed",
          `تغيّر عدد صفوف الجدول أثناء القراءة (${total} ثم ${pageCount}) — الصفحات مش من نفس اللقطة`,
        );
      }
    }

    if (batch.length === 0) {
      pages.push({
        page,
        from,
        to: from + step - 1,
        returned: 0,
        count: pageCount,
        firstId: null,
        lastId: null,
      });
      if (rows.length === 0) return emptyOrDenied();
      if (total !== null && rows.length < total) {
        return incomplete(
          "short-of-count",
          `توقف القراءة عند ${rows.length} من ${total} صف`,
        );
      }
      if (total === null) {
        return incomplete("count-missing", COUNT_MISSING_ERROR);
      }
      return sealedComplete();
    }

    const firstId = idOf(batch[0]);
    const batchLastId = idOf(batch[batch.length - 1]);

    // Snapshot identity, check 2: the page must continue where the last one ended.
    if (lastId !== null && firstId !== null) {
      const order = compareIds(lastId, firstId);
      if (order === null || order >= 0) {
        return incomplete(
          "page-order",
          `الصفحة ${page + 1} مش مكمّلة للي قبلها (آخر صف ${String(
            lastId,
          )} ثم أول صف ${String(firstId)}) — الصفحات مش من نفس اللقطة`,
        );
      }
    }

    // Snapshot identity, check 3: no row may appear twice.
    for (const row of batch) {
      const id = idOf(row);
      if (id === null) continue;
      const key = idKey(id);
      if (seenIds.has(key)) {
        return incomplete(
          "duplicate-row",
          `الصف ${String(id)} اتقرأ أكتر من مرة — الصفحات مش من نفس اللقطة`,
        );
      }
      seenIds.add(key);
    }

    rows.push(...batch);
    lastId = batchLastId ?? lastId;
    pages.push({
      page,
      from,
      to: from + step - 1,
      returned: batch.length,
      count: pageCount,
      firstId: firstId === null ? null : String(firstId),
      lastId: batchLastId === null ? null : String(batchLastId),
    });

    if (total !== null) {
      if (rows.length > total) {
        return incomplete(
          "count-changed",
          `اتقرأ ${rows.length} صف والخادم كان بيقول ${total} — الصفحات مش من نفس اللقطة`,
        );
      }
      if (rows.length >= total) return sealedComplete();
    }

    if (batch.length < step) {
      if (total !== null) {
        // The server's cap is below the page we asked for: adopt it.
        step = Math.max(batch.length, 1);
      } else {
        // No count to check against. A short page may be the table's end or a
        // cap we cannot see, so it is not treated as the end: keep probing
        // from where we stopped, and the read finishes incomplete either way.
        shortPageWithoutCount = true;
      }
    }

    from = rows.length;
  }

  return incomplete(
    "max-pages",
    shortPageWithoutCount
      ? `تم الوصول إلى الحد الأقصى للصفحات (${maxPages}) قبل نهاية الجدول، والخادم مابلّغش بعدد صفوفه`
      : `تم الوصول إلى الحد الأقصى للصفحات (${maxPages}) قبل نهاية الجدول`,
  );
}
