/**
 * Import caps — the behaviours the patch adds to the two import dialogs.
 *
 * Each rejection test is written so it FAILS when the patch is removed: without
 * the guards the file reaches the parser and no error is shown. The fourth test
 * is the opposite side — it proves the import still works — and it passes with
 * or without the patch by design; it is a regression guard, not a
 * patch-detector. Saying otherwise would be false.
 */
import { describe, it, expect, vi, beforeEach } from "vitest";
import { render, fireEvent, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

const h = vi.hoisted(() => ({
  toastError: vi.fn(),
  read: vi.fn(),
  sheetToJson: vi.fn(),
  rows: [] as Record<string, unknown>[],
}));

vi.mock("sonner", () => ({
  toast: { error: h.toastError, success: vi.fn(), message: vi.fn() },
}));

vi.mock("xlsx", () => ({
  read: h.read,
  utils: { sheet_to_json: h.sheetToJson },
}));

import CustomerImportDialog from "@/components/customers/dialogs/CustomerImportDialog";
import ProductImportDialog from "@/components/products/ProductImportDialog";

const MAX_BYTES = 5 * 1024 * 1024;
const MAX_ROWS = 2000;

/** Deterministic FileReader: the tests never depend on jsdom's async reader. */
class SyncFileReader {
  onload: ((event: { target: { result: string } }) => void) | null = null;
  readAsBinaryString() {
    this.onload?.({ target: { result: "binary" } });
  }
}

function renderDialog() {
  const client = new QueryClient({
    defaultOptions: { queries: { retry: false }, mutations: { retry: false } },
  });
  return render(
    <QueryClientProvider client={client}>
      <CustomerImportDialog open onOpenChange={() => {}} />
    </QueryClientProvider>,
  );
}

function pickFile(_container: HTMLElement, file: File) {
  // Radix DialogContent portals into document.body, so the input is not inside
  // the render container. Querying the container here found nothing and every
  // test failed with "no file input" — a test that measures nothing.
  const input = document.querySelector(
    'input[type="file"]',
  ) as HTMLInputElement | null;
  if (!input) throw new Error("the dialog has no file input — the test is not measuring anything");
  fireEvent.change(input, { target: { files: [file] } });
}

beforeEach(() => {
  h.toastError.mockClear();
  h.read.mockClear();
  h.sheetToJson.mockClear();
  h.rows = [];
  h.read.mockReturnValue({ Sheets: { Sheet1: {} }, SheetNames: ["Sheet1"] });
  h.sheetToJson.mockImplementation(() => h.rows);
  vi.stubGlobal("FileReader", SyncFileReader);
});

describe("import caps — rejections happen before the workbook is parsed", () => {
  it("rejects a .csv file without reading it", () => {
    const { container } = renderDialog();
    pickFile(container, new File(["a,b"], "customers.csv", { type: "text/csv" }));

    expect(h.toastError).toHaveBeenCalled();
    expect(String(h.toastError.mock.calls[0][0])).toContain("xlsx");
    // The point of the guard: the parser never sees the file.
    expect(h.read).not.toHaveBeenCalled();
  });

  it("rejects a file larger than 5 MB before FileReader runs", () => {
    const { container } = renderDialog();
    const big = new File([new Uint8Array(MAX_BYTES + 1)], "customers.xlsx");
    pickFile(container, big);

    expect(h.toastError).toHaveBeenCalled();
    expect(String(h.toastError.mock.calls[0][0])).toContain("ميجابايت");
    expect(h.read).not.toHaveBeenCalled();
  });

  it("rejects a valid workbook with 2001 rows, after parsing, with a message", async () => {
    const { container } = renderDialog();
    h.rows = Array.from({ length: MAX_ROWS + 1 }, (_, i) => ({
      name: `عميل ${i}`,
    }));
    pickFile(container, new File(["x"], "customers.xlsx"));

    await waitFor(() => expect(h.toastError).toHaveBeenCalled());
    expect(String(h.toastError.mock.calls[0][0])).toContain(String(MAX_ROWS));
    expect(h.read).toHaveBeenCalled();
  });

  it("accepts a valid workbook with 1000 rows — the import still works", async () => {
    const { container } = renderDialog();
    h.rows = Array.from({ length: 1000 }, (_, i) => ({ name: `عميل ${i}` }));
    pickFile(container, new File(["x"], "customers.xlsx"));

    await waitFor(() => expect(h.read).toHaveBeenCalled());
    expect(h.toastError).not.toHaveBeenCalled();
  });
});

describe("import caps — product dialog", () => {
  function renderProductDialog() {
    const client = new QueryClient({
      defaultOptions: { queries: { retry: false }, mutations: { retry: false } },
    });
    return render(
      <QueryClientProvider client={client}>
        <ProductImportDialog open onOpenChange={() => {}} />
      </QueryClientProvider>,
    );
  }

  it("rejects a .csv file without reading it", () => {
    const { container } = renderProductDialog();
    pickFile(container, new File(["a,b"], "products.csv", { type: "text/csv" }));

    expect(h.toastError).toHaveBeenCalled();
    expect(String(h.toastError.mock.calls[0][0])).toContain("xlsx");
    expect(h.read).not.toHaveBeenCalled();
  });

  it("rejects a file larger than 5 MB before FileReader runs", () => {
    const { container } = renderProductDialog();
    pickFile(container, new File([new Uint8Array(MAX_BYTES + 1)], "products.xlsx"));

    expect(h.toastError).toHaveBeenCalled();
    expect(String(h.toastError.mock.calls[0][0])).toContain("ميجابايت");
    expect(h.read).not.toHaveBeenCalled();
  });

  it("rejects a valid workbook with 2001 rows, after parsing, with a message", async () => {
    const { container } = renderProductDialog();
    h.rows = Array.from({ length: MAX_ROWS + 1 }, (_, i) => ({
      name: `منتج ${i}`,
    }));
    pickFile(container, new File(["x"], "products.xlsx"));

    await waitFor(() => expect(h.toastError).toHaveBeenCalled());
    expect(String(h.toastError.mock.calls[0][0])).toContain(String(MAX_ROWS));
    expect(h.read).toHaveBeenCalled();
  });

  it("accepts a valid workbook with 1000 rows — the import still works", async () => {
    const { container } = renderProductDialog();
    h.rows = Array.from({ length: 1000 }, (_, i) => ({ name: `منتج ${i}` }));
    pickFile(container, new File(["x"], "products.xlsx"));

    await waitFor(() => expect(h.read).toHaveBeenCalled());
    expect(h.toastError).not.toHaveBeenCalled();
  });
});
