/**
 * Import caps — measured with the real xlsx library, not a mock.
 *
 * The previous version of this file mocked `xlsx`. That proved the rejection
 * branch runs after a parse the test itself faked; it could not prove the parse
 * reads the right number of rows, and it missed a real defect:
 *
 *   sheetRows = MAX_ROWS + 1 counts the header row too. A sheet with 2001 data
 *   rows is parsed as header + 2000 data rows, `rawData.length > MAX_ROWS` is
 *   false, and the file is imported — silently truncated. A 5000-row sheet
 *   imports its first 2000 rows with no message at all.
 *
 * Every workbook below is built by xlsx itself, so the row count is exact and
 * nothing about the library's behaviour is assumed.
 */
import { describe, it, expect, vi, beforeEach } from "vitest";
import { render, fireEvent, waitFor, cleanup } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import * as XLSX from "xlsx";

const h = vi.hoisted(() => ({ toastError: vi.fn() }));

// sonner is not under test: it is the channel the message comes out on.
vi.mock("sonner", () => ({
  toast: { error: h.toastError, success: vi.fn(), message: vi.fn() },
}));

import CustomerImportDialog from "@/components/customers/dialogs/CustomerImportDialog";
import ProductImportDialog from "@/components/products/ProductImportDialog";

const MAX_BYTES = 5 * 1024 * 1024;
const MAX_ROWS = 2000;
const PREVIEW = "تم قراءة";

/** A real .xlsx written by the library: one header row + `dataRows` data rows. */
function workbookFile(dataRows: number, filename = "import.xlsx"): File {
  const aoa: (string | number)[][] = [["name", "phone"]];
  for (let i = 0; i < dataRows; i += 1) {
    aoa.push([`صف ${i + 1}`, `01000000${i}`]);
  }
  const ws = XLSX.utils.aoa_to_sheet(aoa);
  const wb = XLSX.utils.book_new();
  XLSX.utils.book_append_sheet(wb, ws, "Sheet1");
  const bytes = XLSX.write(wb, { type: "array", bookType: "xlsx" }) as ArrayBuffer;
  return new File([bytes], filename, {
    type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
  });
}

function client() {
  return new QueryClient({
    defaultOptions: { queries: { retry: false }, mutations: { retry: false } },
  });
}

function renderCustomer() {
  return render(
    <QueryClientProvider client={client()}>
      <CustomerImportDialog open onOpenChange={() => {}} />
    </QueryClientProvider>,
  );
}

function renderProduct() {
  return render(
    <QueryClientProvider client={client()}>
      <ProductImportDialog open onOpenChange={() => {}} />
    </QueryClientProvider>,
  );
}

/** Radix DialogContent portals into document.body, so the input is not in the container. */
function pickFile(file: File) {
  const input = document.querySelector('input[type="file"]') as HTMLInputElement | null;
  if (!input) throw new Error("the dialog has no file input — the test is not measuring anything");
  fireEvent.change(input, { target: { files: [file] } });
}

function previewCount(): number | null {
  const match = (document.body.textContent ?? "").match(
    new RegExp(`${PREVIEW}\\s+(\\d+)\\s+سجل`),
  );
  return match ? Number(match[1]) : null;
}

beforeEach(() => {
  cleanup();
  h.toastError.mockClear();
});

const dialogs = [
  { name: "customer dialog", render: renderCustomer },
  { name: "product dialog", render: renderProduct },
];

for (const dialog of dialogs) {
  describe(`import caps — ${dialog.name}, real xlsx`, () => {
    it("accepts 2000 data rows + header, and the preview holds exactly 2000", async () => {
      dialog.render();
      pickFile(workbookFile(MAX_ROWS));

      await waitFor(() => expect(previewCount()).toBe(MAX_ROWS), { timeout: 20000 });
      expect(h.toastError).not.toHaveBeenCalled();
    });

    it("rejects 2001 data rows + header", async () => {
      dialog.render();
      pickFile(workbookFile(MAX_ROWS + 1));

      await waitFor(() => expect(h.toastError).toHaveBeenCalled(), { timeout: 20000 });
      expect(String(h.toastError.mock.calls[0][0])).toContain(String(MAX_ROWS));
      expect(previewCount()).toBeNull();
    });

    it("rejects 5000 data rows instead of importing 2000 of them silently", async () => {
      dialog.render();
      pickFile(workbookFile(5000));

      await waitFor(() => expect(h.toastError).toHaveBeenCalled(), { timeout: 20000 });
      expect(String(h.toastError.mock.calls[0][0])).toContain(String(MAX_ROWS));
      // The defect: without a correct cap this reads "تم قراءة 2000 سجل".
      expect(previewCount()).toBeNull();
    });

    it("rejects a .csv file", () => {
      dialog.render();
      pickFile(new File(["a,b"], "import.csv", { type: "text/csv" }));

      expect(h.toastError).toHaveBeenCalled();
      expect(String(h.toastError.mock.calls[0][0])).toContain("xlsx");
      expect(previewCount()).toBeNull();
    });

    it("rejects a file larger than 5 MB", () => {
      dialog.render();
      pickFile(new File([new Uint8Array(MAX_BYTES + 1)], "import.xlsx"));

      expect(h.toastError).toHaveBeenCalled();
      expect(String(h.toastError.mock.calls[0][0])).toContain("ميجابايت");
      expect(previewCount()).toBeNull();
    });
  });
}
