/**
 * Import caps — the two edge cases the row cap does not cover on its own.
 *
 * A file whose first row is data, not headers, maps to nothing: the mapping is
 * by header name, so every row would be dropped and the preview would be empty
 * with no message. A file with headers and no data rows would look the same.
 * Both are rejected with their own message instead of importing silently.
 *
 * The workbooks are written by xlsx itself, so nothing about the library is
 * assumed.
 */
import { describe, it, expect, vi, beforeEach } from "vitest";
import { render, fireEvent, waitFor, cleanup } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import * as XLSX from "xlsx";

const h = vi.hoisted(() => ({ toastError: vi.fn() }));

vi.mock("sonner", () => ({
  toast: { error: h.toastError, success: vi.fn(), message: vi.fn() },
}));

import CustomerImportDialog from "@/components/customers/dialogs/CustomerImportDialog";
import ProductImportDialog from "@/components/products/ProductImportDialog";

function fileFromRows(rows: (string | number)[][], filename = "import.xlsx"): File {
  const ws = XLSX.utils.aoa_to_sheet(rows);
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

function pickFile(file: File) {
  const input = document.querySelector('input[type="file"]') as HTMLInputElement | null;
  if (!input) throw new Error("the dialog has no file input — the test is not measuring anything");
  fireEvent.change(input, { target: { files: [file] } });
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
  describe(`import caps — ${dialog.name}, header edge cases`, () => {
    it("rejects a sheet whose first row is data, not headers", async () => {
      dialog.render();
      pickFile(
        fileFromRows([
          ["صف 1", "01000000001"],
          ["صف 2", "01000000002"],
        ]),
      );

      await waitFor(() => expect(h.toastError).toHaveBeenCalled(), { timeout: 20000 });
      expect(String(h.toastError.mock.calls[0][0])).toContain("صف عناوين");
      expect(document.body.textContent ?? "").not.toContain("تم قراءة");
    });

    it("rejects a sheet with headers and no data rows", async () => {
      dialog.render();
      pickFile(fileFromRows([["name", "phone"]]));

      await waitFor(() => expect(h.toastError).toHaveBeenCalled(), { timeout: 20000 });
      expect(String(h.toastError.mock.calls[0][0])).toContain("صفوف بيانات");
      expect(document.body.textContent ?? "").not.toContain("تم قراءة");
    });
  });
}
