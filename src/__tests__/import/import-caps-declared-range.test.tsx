/**
 * Import caps — a declared range wider than the parse is a rejection.
 *
 * The row count alone cannot decide. `sheet_to_json` skips blank rows, so a
 * sheet of 2000 data rows, 3000 blank rows and one more data row below them
 * returns 2000 objects: the count says "exactly at the cap" while a row of real
 * data sits past the cut. What is below the cut cannot be known without reading
 * it, so the declared range rejects, and the message says what to do about it.
 *
 * A file whose cells were merely formatted down to row 5000 is refused too. That
 * is deliberate: one retry for the user, against rows lost with no message.
 *
 * Every workbook is written by xlsx itself.
 */
import { describe, it, expect, vi, beforeEach } from "vitest";
import { render, fireEvent, waitFor, cleanup } from "@testing-library/react";
import { QueryClientProvider, QueryClient } from "@tanstack/react-query";
import * as XLSX from "xlsx";

const h = vi.hoisted(() => ({ toastError: vi.fn() }));

vi.mock("sonner", () => ({
  toast: { error: h.toastError, success: vi.fn(), message: vi.fn() },
}));

import CustomerImportDialog from "@/components/customers/dialogs/CustomerImportDialog";
import ProductImportDialog from "@/components/products/ProductImportDialog";

const MAX_ROWS = 2000;

function dataRow(i: number): (string | number)[] {
  return [`صف ${i}`, `01000000${i}`];
}

function rows(count: number): (string | number)[][] {
  const aoa: (string | number)[][] = [["name", "phone"]];
  for (let i = 0; i < count; i += 1) aoa.push(dataRow(i));
  return aoa;
}

function workbookFile(
  aoa: (string | number)[][],
  options: { bookType?: "xlsx" | "biff8"; declaredRef?: string } = {},
): File {
  const ws = XLSX.utils.aoa_to_sheet(aoa);
  if (options.declaredRef) ws["!ref"] = options.declaredRef;
  const wb = XLSX.utils.book_new();
  XLSX.utils.book_append_sheet(wb, ws, "Sheet1");
  const bookType = options.bookType ?? "xlsx";
  const bytes = XLSX.write(wb, { type: "array", bookType }) as ArrayBuffer;
  return bookType === "biff8"
    ? new File([bytes], "import.xls", { type: "application/vnd.ms-excel" })
    : new File([bytes], "import.xlsx", {
        type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
      });
}

function client() {
  return new QueryClient({
    defaultOptions: { queries: { retry: false }, mutations: { retry: false } },
  });
}

function pickFile(file: File) {
  const input = document.querySelector('input[type="file"]') as HTMLInputElement | null;
  if (!input) throw new Error("the dialog has no file input — the test is not measuring anything");
  fireEvent.change(input, { target: { files: [file] } });
}

function previewCount(): number | null {
  const match = (document.body.textContent ?? "").match(/تم قراءة\s+(\d+)\s+سجل/);
  return match ? Number(match[1]) : null;
}

beforeEach(() => {
  cleanup();
  h.toastError.mockClear();
});

const dialogs = [
  {
    name: "customer dialog",
    render: () =>
      render(
        <QueryClientProvider client={client()}>
          <CustomerImportDialog open onOpenChange={() => {}} />
        </QueryClientProvider>,
      ),
  },
  {
    name: "product dialog",
    render: () =>
      render(
        <QueryClientProvider client={client()}>
          <ProductImportDialog open onOpenChange={() => {}} />
        </QueryClientProvider>,
      ),
  },
];

for (const dialog of dialogs) {
  describe(`import caps — ${dialog.name}, declared range`, () => {
    it("rejects 2000 data rows when a row of data sits below 3000 blank rows", async () => {
      dialog.render();
      const aoa = rows(MAX_ROWS);
      for (let i = 0; i < 3000; i += 1) aoa.push([]);
      aoa.push(dataRow(9999));
      pickFile(workbookFile(aoa));

      await waitFor(() => expect(h.toastError).toHaveBeenCalled(), { timeout: 20000 });
      const message = String(h.toastError.mock.calls[0][0]);
      expect(message).toContain(String(MAX_ROWS));
      expect(previewCount()).toBeNull();
    });

    it("rejects ten data rows in a sheet formatted down to row 5000, and says what to do", async () => {
      dialog.render();
      pickFile(workbookFile(rows(10), { declaredRef: "A1:B5000" }));

      await waitFor(() => expect(h.toastError).toHaveBeenCalled(), { timeout: 20000 });
      const message = String(h.toastError.mock.calls[0][0]);
      expect(message).toContain("5000");
      expect(message).toContain(String(MAX_ROWS));
      expect(message).toContain("قسّم");
      expect(message).toContain("التنسيق");
      expect(previewCount()).toBeNull();
    });

    it("rejects a .xls workbook with 2001 data rows", async () => {
      dialog.render();
      pickFile(workbookFile(rows(MAX_ROWS + 1), { bookType: "biff8" }));

      await waitFor(() => expect(h.toastError).toHaveBeenCalled(), { timeout: 20000 });
      expect(String(h.toastError.mock.calls[0][0])).toContain(String(MAX_ROWS));
      expect(previewCount()).toBeNull();
    });
  });
}
