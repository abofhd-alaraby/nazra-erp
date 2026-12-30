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
 * This is a diagnosis, not a gate. A sheet whose cells were merely formatted
 * down to row 5000 declares `A1:B5000` while holding ten rows of data, so
 * rejecting on this alone refuses a file the user can see is small. The row
 * count after the limited read is what decides; this only explains it.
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
 * Used only to word the rejection message, so a file whose declared range is
 * wider than its data can say so without being refused for it.
 */
export function declaredRowCount(sheet: WorkSheet | undefined): number | null {
  if (!sheet) return null;
  const full = (sheet as WorkSheet & { "!fullref"?: string })["!fullref"];
  if (typeof full !== "string") return null;
  const match = /(\d+)\s*$/.exec(full);
  return match ? Number(match[1]) : null;
}
