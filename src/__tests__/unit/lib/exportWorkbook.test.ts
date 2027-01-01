import * as XLSX from "xlsx";
import { describe, expect, it } from "vitest";
import {
  EXPORT_MANIFEST_SHEET,
  EXPORT_MARKER_LABEL,
  buildBackupWorkbook,
  overallStatus,
  readTableSheetRows,
  type ExportTableReport,
  type XlsxLike,
} from "@/lib/backup/exportWorkbook";

const lib = XLSX as unknown as XlsxLike;

const report: ExportTableReport[] = [
  {
    table: "customers",
    label: "العملاء",
    rows: 2,
    total: 2,
    status: "complete",
    reason: "ok",
    error: null,
  },
  {
    table: "invoices",
    label: "الفواتير",
    rows: 0,
    total: 2500,
    status: "incomplete",
    reason: "page-error",
    error: "statement timeout",
  },
  {
    table: "suppliers",
    label: "الموردين",
    rows: 0,
    total: 0,
    status: "empty-or-denied",
    reason: "zero-rows",
    error: null,
  },
];

const data: Record<string, unknown[]> = {
  customers: [
    { id: "c1", name: "عميل أ" },
    { id: "c2", name: "عميل ب" },
  ],
};

const exportedAt = "2027-01-01T11:00:00.000Z";
const exportId = "export-abc-123";

function build() {
  return buildBackupWorkbook(lib, {
    report,
    data,
    exportedAt,
    exportId,
  }) as XLSX.WorkBook;
}

/** Writes the workbook out and reads it back, so the test sees the real file. */
function roundTrip(workbook: XLSX.WorkBook): XLSX.WorkBook {
  const buffer = XLSX.write(workbook, { type: "array", bookType: "xlsx" });
  return XLSX.read(buffer, { type: "array" });
}

function cell(workbook: XLSX.WorkBook, sheet: string, address: string) {
  return workbook.Sheets[sheet]?.[address]?.v;
}

describe("buildBackupWorkbook", () => {
  it("writes a marker block at the top of every table sheet", () => {
    const file = roundTrip(build());

    expect(file.SheetNames).toEqual([
      EXPORT_MANIFEST_SHEET,
      "العملاء",
      "الفواتير",
      "الموردين",
    ]);

    const expectations: Array<[string, string, string, number, unknown]> = [
      ["العملاء", "كامل", "customers", 2, 2],
      ["الفواتير", "ناقص", "invoices", 0, 2500],
      ["الموردين", "فارغ أو غير مصرّح", "suppliers", 0, 0],
    ];

    for (const [sheet, status, table, rows, total] of expectations) {
      expect(cell(file, sheet, "A1")).toBe(EXPORT_MARKER_LABEL);
      expect(cell(file, sheet, "B1")).toBe(status);
      expect(cell(file, sheet, "B2")).toBe(table);
      expect(cell(file, sheet, "D2")).toBe(rows);
      expect(cell(file, sheet, "F2")).toBe(total);
      expect(cell(file, sheet, "B4")).toBe(exportedAt);
      expect(cell(file, sheet, "D4")).toBe(exportId);
    }
  });

  it("keeps the marker and the reason when one sheet is taken out of the file", () => {
    const workbook = build();
    const detached = XLSX.utils.book_new();
    XLSX.utils.book_append_sheet(
      detached,
      workbook.Sheets["الفواتير"],
      "الفواتير",
    );

    const alone = roundTrip(detached);

    expect(alone.SheetNames).toEqual(["الفواتير"]);
    expect(cell(alone, "الفواتير", "A1")).toBe(EXPORT_MARKER_LABEL);
    expect(cell(alone, "الفواتير", "B1")).toBe("ناقص");
    expect(cell(alone, "الفواتير", "D2")).toBe(0);
    expect(cell(alone, "الفواتير", "F2")).toBe(2500);
    // The reason travels with the sheet, including the database's own message.
    expect(String(cell(alone, "الفواتير", "B3"))).toContain(
      "فشلت قراءة الجدول",
    );
    expect(cell(alone, "الفواتير", "D3")).toBe("statement timeout");
  });

  it("gives a sheet to a table that came back with no rows", () => {
    const file = roundTrip(build());

    expect(file.SheetNames).toContain("الموردين");
    expect(readTableSheetRows(lib, file.Sheets["الموردين"])).toEqual([]);
  });

  it("writes the table rows below the marker and reads them back without it", () => {
    const file = roundTrip(build());

    const rows = readTableSheetRows<{ id: string; name: string }>(
      lib,
      file.Sheets["العملاء"],
    );

    expect(rows).toEqual([
      { id: "c1", name: "عميل أ" },
      { id: "c2", name: "عميل ب" },
    ]);
  });

  it("reads a sheet written before the marker existed", () => {
    const legacy = XLSX.utils.book_new();
    const sheet = XLSX.utils.json_to_sheet([
      { id: "c1", name: "عميل أ" },
      { id: "c2", name: "عميل ب" },
    ]);
    XLSX.utils.book_append_sheet(legacy, sheet, "العملاء");

    const file = roundTrip(legacy);
    const rows = readTableSheetRows<{ id: string }>(
      lib,
      file.Sheets["العملاء"],
    );

    expect(rows).toEqual([
      { id: "c1", name: "عميل أ" },
      { id: "c2", name: "عميل ب" },
    ]);
  });

  it("carries the overall state in the manifest sheet", () => {
    const file = roundTrip(build());

    expect(cell(file, EXPORT_MANIFEST_SHEET, "A1")).toBe(EXPORT_MARKER_LABEL);
    expect(cell(file, EXPORT_MANIFEST_SHEET, "B1")).toBe("ناقص");
    expect(cell(file, EXPORT_MANIFEST_SHEET, "B2")).toBe(exportedAt);
    expect(cell(file, EXPORT_MANIFEST_SHEET, "D2")).toBe(exportId);
    expect(cell(file, EXPORT_MANIFEST_SHEET, "B3")).toBe("incomplete");
    // Header row, then one row per table in the order it was read.
    expect(cell(file, EXPORT_MANIFEST_SHEET, "A5")).toBe("الجدول");
    expect(cell(file, EXPORT_MANIFEST_SHEET, "E6")).toBe("كامل");
    expect(cell(file, EXPORT_MANIFEST_SHEET, "E7")).toBe("ناقص");
    expect(cell(file, EXPORT_MANIFEST_SHEET, "E8")).toBe("فارغ أو غير مصرّح");
  });
});

describe("overallStatus", () => {
  it("is incomplete as soon as one table is incomplete", () => {
    expect(overallStatus(report)).toBe("incomplete");
  });

  it("is unverified when the only doubt is an empty or refused table", () => {
    expect(overallStatus([report[0], report[2]])).toBe("unverified");
  });

  it("is complete only when every table proved itself", () => {
    expect(overallStatus([report[0]])).toBe("complete");
  });
});
