/**
 * Pure pagination for the v23 sheet. All numbers are CSS px at 96dpi and
 * must match the fixed heights in styles.ts.
 */
export const LAYOUT = {
  pageW: (210 * 96) / 25.4,
  pageH: (297 * 96) / 25.4,
  padTop: 36,
  padBottom: 24,
  padX: 30,
  headerBlock: 212, // header + rule + info cards + gap before the table
  miniHeader: 56, // continuation mini-header + gap
  tableHead: 33,
  footer: 18,
  lastPageReserve: 220, // bottom block + signatures + gaps
  rowH: 34.5,
} as const;

const CONTENT = LAYOUT.pageH - LAYOUT.padTop - LAYOUT.padBottom;
export const FIRST_BUDGET =
  CONTENT - LAYOUT.headerBlock - LAYOUT.tableHead - LAYOUT.footer;
export const CONT_BUDGET =
  CONTENT - LAYOUT.miniHeader - LAYOUT.tableHead - LAYOUT.footer;

/** Partition measured rows without changing order or splitting a row. */
export function paginateRows(
  heights: number[],
  budgets: { first: number; cont: number; reserve: number } = {
    first: FIRST_BUDGET,
    cont: CONT_BUDGET,
    reserve: LAYOUT.lastPageReserve,
  },
): number[][] {
  if (heights.some((h) => !Number.isFinite(h) || h < 0))
    throw new Error("Invalid row height");
  const pages: number[][] = [];
  let cursor = 0;
  while (cursor < heights.length) {
    const capacity = pages.length === 0 ? budgets.first : budgets.cont;
    const remaining = heights.slice(cursor).reduce((a, b) => a + b, 0);
    if (remaining + budgets.reserve <= capacity) {
      pages.push(heights.slice(cursor).map((_, n) => cursor + n));
      return pages;
    }
    const rows: number[] = [];
    let used = 0;
    while (cursor < heights.length) {
      const h = heights[cursor];
      if (h === undefined || used + h > capacity) break;
      rows.push(cursor++);
      used += h;
    }
    if (!rows.length)
      throw new Error("An invoice row exceeds the printable page height");
    pages.push(rows);
  }
  // A totals-only final sheet is preferable to clipping or silently omitting data.
  pages.push([]);
  return pages;
}
