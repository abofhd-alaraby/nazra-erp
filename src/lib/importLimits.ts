/**
 * Limits for spreadsheet import, in one place.
 *
 * xlsx 0.20.3 has no fixed release: GHSA-4r6h-8v6p-xvw6 (prototype pollution)
 * and GHSA-5pgg-2g8v-p4x9 (ReDoS). The parser runs in the browser on whatever
 * the user uploads, so the input is bounded before it reaches the parser.
 *
 * These are client-side limits. They stop an honest user's mistake and the
 * cheap attack; they do not bind anyone who calls the API directly, so the same
 * numbers must also be enforced where the rows are written.
 */
export const MAX_IMPORT_BYTES = 5 * 1024 * 1024; // 5 MB
export const MAX_IMPORT_ROWS = 2000;

/** The import accepts .xlsx and legacy .xls, and nothing else. */
export const IMPORT_FILE_PATTERN = /\.xlsx?$/i;
