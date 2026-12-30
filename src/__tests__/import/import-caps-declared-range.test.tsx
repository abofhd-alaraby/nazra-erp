/**
 * Import caps — the declared range must not decide on its own.
 *
 * A sheet whose cells were formatted down to row 5000 declares `A1:B5000` while
 * holding ten rows of data. Rejecting on `!fullref !== !ref` alone would refuse
 * that file with the same message as a genuinely oversized one. The rows read
 * after the limited parse are what decide; the declared range only words the
 * message.
 *
 * The .xls path gets its own case: both dialogs accept .xls, so its behaviour
 * has to be measured rather than assumed from the .xlsx one.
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

function rows(count: number): (string | number)[][] {
  const aoa: (string | number)[][] = [["name", "phone"]];
  for (let i = 0; i < count; i += 1) aoa.push([`صف ${i + 1}`, `01000000${i}`]);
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
    it("accepts ten data rows in a sheet that declares a range down to row 5000", async () => {
      dialog.render();
      pickFile(workbookFile(rows(10), { declaredRef: "A1:B5000" }));

      await waitFor(() => expect(previewCount()).toBe(10), { timeout: 20000 });
      expect(h.toastError).not.toHaveBeenCalled();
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
