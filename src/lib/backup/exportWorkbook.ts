/**
 * The shape of the backup export file.
 *
 * Two rules drive it:
 *   - a table is only written as "كامل" when the reader proved it, and every
 *     other state has its own name ("ناقص" / "فارغ أو غير مصرّح"), and
 *   - the state travels inside every table's own sheet, not only in the
 *     manifest: a sheet that is copied out of the workbook on its own still
 *     says whether its table was complete, how many rows it holds, the total
 *     the server reported, why it stopped, and which export it came from.
 *
 * The import side reads the same marker block and skips it, so a marked file
 * imports exactly like the old unmarked one.
 */

import type { TableReadReason, TableReadStatus } from "./readWholeTable";

/** First cell of every sheet the export writes. Its presence marks the block below. */
export const EXPORT_MARKER_LABEL = "علامة النسخة الاحتياطية";

/** Rows the marker block occupies at the top of each sheet (the 4th is blank). */
export const EXPORT_MARKER_ROWS = 4;

/** Sheet name for the export manifest. It is not one of the table labels, so import skips it. */
export const EXPORT_MANIFEST_SHEET = "بيانات التصدير";

export type ExportOverallStatus = "complete" | "unverified" | "incomplete";

/** What the export actually read, per table. Shown to the user and written into the file. */
export interface ExportTableReport {
  table: string;
  label: string;
  rows: number;
  total: number | null;
  status: TableReadStatus;
  reason: TableReadReason;
  error: string | null;
}

/** The parts of the SheetJS module the export uses, so tests can pass the real one or a stub. */
export interface XlsxLike {
  utils: {
    aoa_to_sheet: (rows: unknown[][]) => unknown;
    sheet_add_json: (
      sheet: unknown,
      data: unknown[],
      options: { origin: number },
    ) => unknown;
    book_new: () => unknown;
    book_append_sheet: (
      workbook: unknown,
      sheet: unknown,
      name: string,
    ) => void;
    sheet_to_json: <T>(
      sheet: unknown,
      options?: { range?: number; defval?: unknown },
    ) => T[];
  };
}

export function statusLabel(status: TableReadStatus): string {
  switch (status) {
    case "complete":
      return "كامل";
    case "incomplete":
      return "ناقص";
    case "empty-or-denied":
      return "فارغ أو غير مصرّح";
  }
}

/** Why a table is not complete, in words a user can act on. */
export function reasonText(reason: TableReadReason): string {
  switch (reason) {
    case "ok":
      return "";
    case "zero-rows":
      return "مفيش صفوف راجعة من الخادم";
    case "count-missing":
      return "الخادم مابلّغش بعدد الصفوف، فمفيش دليل إن الجدول كامل";
    case "count-changed":
      return "عدد الصفوف اتغيّر أثناء القراءة، فالصفحات مش من نفس اللقطة";
    case "count-changed-after-read":
      return "عدد الصفوف اتغيّر بعد آخر صفحة، فالصفحات مش من نفس اللقطة";
    case "page-order":
      return "ترتيب الصفوف اتقطع بين الصفحات";
    case "duplicate-row":
      return "فيه صفوف اتقرأت أكتر من مرة";
    case "short-of-count":
      return "القراءة وقفت قبل العدد اللي الخادم بلّغ بيه";
    case "page-error":
      return "فشلت قراءة الجدول";
    case "seal-failed":
      return "تعذّر تثبيت عدد الصفوف بعد القراءة";
    case "max-pages":
      return "وصلنا حد الصفحات قبل نهاية الجدول";
  }
}

/**
 * The export as a whole. A single incomplete table makes it incomplete; a table
 * that came back empty (or hidden by a policy) leaves it unverified, never done.
 */
export function overallStatus(
  report: ExportTableReport[],
): ExportOverallStatus {
  if (report.some((entry) => entry.status === "incomplete")) {
    return "incomplete";
  }
  if (report.some((entry) => entry.status === "empty-or-denied")) {
    return "unverified";
  }
  return "complete";
}

export function overallLabel(status: ExportOverallStatus): string {
  switch (status) {
    case "complete":
      return "كامل";
    case "unverified":
      return "غير متحقَّق — فيه جدول رجع فاضي أو غير مصرّح";
    case "incomplete":
      return "ناقص";
  }
}

/** File-name suffix: the state has to survive the download too. */
export function overallFileSuffix(status: ExportOverallStatus): string {
  if (status === "incomplete") return "_INCOMPLETE";
  if (status === "unverified") return "_UNVERIFIED";
  return "";
}

function markerBlock(
  entry: ExportTableReport,
  exportedAt: string,
  exportId: string,
): unknown[][] {
  return [
    [EXPORT_MARKER_LABEL, statusLabel(entry.status), "الجدول", entry.label],
    [
      "الاسم في قاعدة البيانات",
      entry.table,
      "الصفوف المقروءة",
      entry.rows,
      "الإجمالي المبلّغ",
      entry.total ?? "غير مبلّغ",
    ],
    [
      "السبب",
      reasonText(entry.reason),
      "رسالة قاعدة البيانات",
      entry.error ?? "",
    ],
    ["وقت التصدير", exportedAt, "معرّف التصدير", exportId],
  ];
}

export interface BuildBackupWorkbookInput {
  report: ExportTableReport[];
  /** Rows per table, as read. A table absent here gets its marker sheet only. */
  data: Record<string, unknown[]>;
  exportedAt: string;
  exportId: string;
}

export function buildBackupWorkbook(
  XLSX: XlsxLike,
  input: BuildBackupWorkbookInput,
): unknown {
  const { report, data, exportedAt, exportId } = input;
  const overall = overallStatus(report);
  const workbook = XLSX.utils.book_new();

  const manifest = XLSX.utils.aoa_to_sheet([
    [EXPORT_MARKER_LABEL, overallLabel(overall)],
    ["وقت التصدير", exportedAt, "معرّف التصدير", exportId],
    ["الحالة العامة", overall],
    [],
    [
      "الجدول",
      "الاسم في قاعدة البيانات",
      "الصفوف المقروءة",
      "الإجمالي المبلّغ",
      "الحالة",
      "السبب",
      "رسالة قاعدة البيانات",
    ],
    ...report.map((entry) => [
      entry.label,
      entry.table,
      entry.rows,
      entry.total ?? "غير مبلّغ",
      statusLabel(entry.status),
      reasonText(entry.reason),
      entry.error ?? "",
    ]),
  ]);
  XLSX.utils.book_append_sheet(workbook, manifest, EXPORT_MANIFEST_SHEET);

  for (const entry of report) {
    // Every selected table gets a sheet, even one that came back with no rows:
    // an empty sheet without its marker would read as "nothing here".
    const sheet = XLSX.utils.aoa_to_sheet(
      markerBlock(entry, exportedAt, exportId),
    );
    const rows = data[entry.table] ?? [];
    if (rows.length > 0) {
      XLSX.utils.sheet_add_json(sheet, rows, { origin: EXPORT_MARKER_ROWS });
    }
    XLSX.utils.book_append_sheet(workbook, sheet, entry.label);
  }

  return workbook;
}

/**
 * Reads one table sheet back, skipping the marker block when the sheet has one.
 * Files written before the marker existed have no block and read as they did.
 */
export function readTableSheetRows<T>(XLSX: XlsxLike, sheet: unknown): T[] {
  const firstCell = (sheet as Record<string, { v?: unknown }> | undefined)?.A1;
  const hasMarker = String(firstCell?.v ?? "") === EXPORT_MARKER_LABEL;
  return XLSX.utils.sheet_to_json<T>(
    sheet,
    hasMarker ? { range: EXPORT_MARKER_ROWS } : undefined,
  );
}
