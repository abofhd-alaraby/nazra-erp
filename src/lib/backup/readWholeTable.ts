/**
 * Reads a whole table for the backup export, one page at a time.
 *
 * The Supabase API caps how many rows one request returns (the project's
 * "Max Rows" setting, 1000 by default). Two failure modes hide behind a
 * plain `select("*")`:
 *   - a request that errors comes back as `data: null`, which the export used
 *     to write as an empty table, and
 *   - a request past the cap comes back truncated, with no hint that rows
 *     were left behind.
 * This reader never guesses: it pages until the table is exhausted, compares
 * against the server's own row count, adapts when the cap turns out to be
 * smaller than the page it asked for, and returns what it read together with
 * an explicit error and a completeness flag.
 */

/** Rows asked for per request. The default API cap; the reader adapts if the project's is lower. */
export const EXPORT_PAGE_SIZE = 1000;

/** Hard stop so a misbehaving table can't loop forever (200 pages). */
export const EXPORT_MAX_PAGES = 200;

export interface WholeTableRead {
  /** Rows actually read. Partial when `complete` is false. */
  rows: unknown[];
  /** True only when every row of the table was read. */
  complete: boolean;
  /** Total rows the server reported, when it reported one. */
  total: number | null;
  /** Why the read stopped short, or null when complete. */
  error: string | null;
}

export type PageResult = {
  data: unknown[] | null;
  error: { message?: string } | null;
  count?: number | null;
};

export interface ReadWholeTableOptions {
  pageSize?: number;
  maxPages?: number;
  /** Injectable for tests; defaults to the app's Supabase client. */
  selectPage?: (from: number, to: number) => Promise<PageResult>;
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

export async function readWholeTable(
  tableName: string,
  options: ReadWholeTableOptions = {},
): Promise<WholeTableRead> {
  const requestedPageSize = options.pageSize ?? EXPORT_PAGE_SIZE;
  const maxPages = options.maxPages ?? EXPORT_MAX_PAGES;
  const selectPage = options.selectPage ?? defaultSelectPage(tableName);

  const rows: unknown[] = [];
  let total: number | null = null;
  let step = requestedPageSize;
  let from = 0;

  for (let page = 0; page < maxPages; page += 1) {
    let result: PageResult;
    try {
      result = await selectPage(from, from + step - 1);
    } catch (error) {
      return {
        rows,
        total,
        complete: false,
        error: error instanceof Error ? error.message : String(error),
      };
    }

    if (result.error) {
      return {
        rows,
        total,
        complete: false,
        error: result.error.message || "فشلت قراءة الجدول من قاعدة البيانات",
      };
    }

    if (total === null && typeof result.count === "number") {
      total = result.count;
    }

    const batch = result.data ?? [];
    rows.push(...batch);

    if (total !== null && rows.length >= total) {
      return { rows, total, complete: true, error: null };
    }

    if (batch.length === 0) {
      // Nothing came back but the server said there is more: report it, never
      // pass it off as a finished table.
      if (total !== null && rows.length < total) {
        return {
          rows,
          total,
          complete: false,
          error: `توقف القراءة عند ${rows.length} من ${total} صف`,
        };
      }
      return { rows, total, complete: true, error: null };
    }

    if (batch.length < step) {
      // Either the table ended, or the server's cap is below the page we asked
      // for and truncated this page. The count tells which.
      if (total !== null && rows.length < total) {
        step = batch.length;
        from = rows.length;
        continue;
      }
      return { rows, total, complete: true, error: null };
    }

    from = rows.length;
  }

  return {
    rows,
    total,
    complete: false,
    error: `تم الوصول إلى الحد الأقصى للصفحات (${maxPages}) قبل نهاية الجدول`,
  };
}
