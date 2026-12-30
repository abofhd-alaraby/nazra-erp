import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({
  success: vi.fn(),
  error: vi.fn(),
  warning: vi.fn(),
  createObjectURL: vi.fn(() => "blob:backup"),
  revokeObjectURL: vi.fn(),
}));

/** Per-table fake: rows to return, or an error the read must not hide. */
const tablesUnderTest: Record<
  string,
  { rows: Array<Record<string, unknown>>; error?: string }
> = {
  customers: {
    rows: [
      { id: "c1", name: "عميل أ" },
      { id: "c2", name: "عميل ب" },
    ],
  },
  invoices: {
    rows: [],
    error: "permission denied for table invoices",
  },
};

vi.mock("@/integrations/supabase/client", () => ({
  supabase: {
    from: (table: string) => ({
      select: (_columns: string, options?: { head?: boolean }) => {
        const fixture = tablesUnderTest[table];
        if (options?.head) {
          return Promise.resolve({
            count: fixture?.error ? null : (fixture?.rows.length ?? 0),
            error: fixture?.error ? { message: fixture.error } : null,
          });
        }
        return {
          order: () => ({
            range: (from: number, to: number) => {
              if (fixture?.error) {
                return Promise.resolve({
                  data: null,
                  error: { message: fixture.error },
                  count: null,
                });
              }
              const rows = fixture?.rows ?? [];
              return Promise.resolve({
                data: rows.slice(from, to + 1),
                error: null,
                count: rows.length,
              });
            },
          }),
        };
      },
    }),
  },
}));

vi.mock("sonner", () => ({
  toast: {
    success: mocks.success,
    error: mocks.error,
    warning: mocks.warning,
  },
}));

vi.mock("@/components/settings/ImportOptionsDialog", () => ({
  ImportOptionsDialog: () => null,
}));

import { BackupTab } from "@/components/settings/BackupTab";

function mount() {
  render(
    <QueryClientProvider
      client={
        new QueryClient({ defaultOptions: { queries: { retry: false } } })
      }
    >
      <BackupTab />
    </QueryClientProvider>,
  );
}

beforeAll(() => {
  Object.defineProperty(URL, "createObjectURL", {
    value: mocks.createObjectURL,
    writable: true,
  });
  Object.defineProperty(URL, "revokeObjectURL", {
    value: mocks.revokeObjectURL,
    writable: true,
  });
  vi.spyOn(HTMLAnchorElement.prototype, "click").mockImplementation(() => {});
});

beforeEach(() => {
  vi.clearAllMocks();
});

describe("BackupTab export", () => {
  it("reports a table that failed to read instead of writing it as empty", async () => {
    mount();

    // Wait for the counts query to settle so the table list is interactive.
    const customersRow = await screen.findByText("العملاء");
    fireEvent.click(customersRow);
    fireEvent.click(screen.getByText("الفواتير"));

    fireEvent.click(screen.getByRole("button", { name: "JSON" }));
    fireEvent.click(
      screen.getByRole("button", { name: /تصدير النسخة الاحتياطية/ }),
    );

    await waitFor(() => expect(mocks.error).toHaveBeenCalled());

    // The screen says how many tables were complete and names the one that was not.
    expect(await screen.findByText(/تم تصدير 1 من 2 جدول/)).toBeInTheDocument();
    // The screen gives a user-facing reason, not the raw database message.
    expect(
      screen.getByText(/لا توجد صلاحية لقراءة الجدول/),
    ).toBeInTheDocument();
    expect(screen.queryByText(/permission denied/)).not.toBeInTheDocument();
    expect(mocks.success).not.toHaveBeenCalled();

    // The file itself carries the manifest, so a reader can tell it is partial.
    const blob = mocks.createObjectURL.mock.calls[0][0] as Blob;
    const payload = JSON.parse(await blob.text());
    expect(payload._meta.complete).toBe(false);
    expect(payload._meta.tables).toEqual([
      expect.objectContaining({
        table: "customers",
        rows: 2,
        status: "complete",
      }),
      expect.objectContaining({
        table: "invoices",
        rows: 0,
        status: "incomplete",
        error: "permission denied for table invoices",
      }),
    ]);
    // The failed table is absent from the data body rather than present as [].
    expect(payload).not.toHaveProperty("invoices");
    expect(payload.customers).toHaveLength(2);
  });
});
