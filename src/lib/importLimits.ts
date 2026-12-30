/**
 * Limits for spreadsheet import, in one place.
 *
 * xlsx is installed from the SheetJS CDN at 0.20.3. Both published advisories
 * are behind it (prototype pollution fixed in 0.19.3, ReDoS in 0.20.2), and
 * npm's `xlsx` package stopped at 0.18.5, which is why OSV reports it as
 * unfixed. The parser still runs in the browser on whatever the user uploads,
 * so the input is bounded before it reaches the parser: a huge workbook hangs
 * the tab, and a truncated import loses rows without telling anyone.
 *
 * These are client-side limits. They stop an honest user's mistake and the
 * cheap attack; they do not bind anyone who calls the API directly, so the same
 * numbers must also be enforced where the rows are written.
 */
import type { WorkSheet } from "xlsx";

export const MAX_IMPORT_BYTES = 5 * 1024 * 1024; // 5 MB
export const MAX_IMPORT_ROWS = 2000;

/** The import accepts .xlsx and legacy .xls, and nothing else. */
export const IMPORT_FILE_PATTERN = /\.xlsx?$/i;

/**
 * Rows to ask the parser for: the header, the cap, and one extra row.
 *
 * `sheetRows` counts the header row, and `sheet_to_json` returns `sheetRows - 1`
 * objects. With `MAX_IMPORT_ROWS + 1` a sheet of 2001 data rows parses as 2000,
 * so the row check never fires and the file is imported short. The extra row is
 * what makes an oversized sheet visible.
 */
export const IMPORT_SHEET_ROWS = MAX_IMPORT_ROWS + 2;

/**
 * True when the file declares a range wider than the parser read.
 *
 * `read` shrinks `!ref` to what it parsed and keeps the file's own range in
 * `!fullref`; that property is absent when nothing was cut.
 *
 * This rejects on its own, and the doubt runs one way on purpose. What sits
 * below the cut cannot be known without reading it: 2000 rows of data followed
 * by 3000 blank rows and one more row of data returns 2000 objects, because
 * `sheet_to_json` skips blank rows. A file whose cells were only formatted down
 * to row 5000 costs the user one retry; a file with data below the cut loses
 * rows and never says so.
 */
export function isSheetTruncated(sheet: WorkSheet | undefined): boolean {
  if (!sheet) return false;
  // xlsx's own types omit `!fullref`, so read it through a narrowed shape.
  const withFullRange = sheet as WorkSheet & { "!fullref"?: string };
  const parsed = withFullRange["!ref"];
  const full = withFullRange["!fullref"];
  return typeof parsed === "string" && typeof full === "string" && full !== parsed;
}

/**
 * The last row the file itself declares, or null when it declares none.
 *
 * Used to word the rejection message: the number tells the user whether the
 * range is wider because of real rows or because of formatting.
 */
export function declaredRowCount(sheet: WorkSheet | undefined): number | null {
  if (!sheet) return null;
  const full = (sheet as WorkSheet & { "!fullref"?: string })["!fullref"];
  if (typeof full !== "string") return null;
  const match = /(\d+)\s*$/.exec(full);
  return match ? Number(match[1]) : null;
}
