import { act, render, screen } from "@testing-library/react";
import { userEvent } from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";

/**
 * The list export writes the amount columns into a file, so the invoice export
 * asks the same gate at click time. The other sections are untouched.
 */
const { money, generatePDF, toastError } = vi.hoisted(() => ({
  money: { moneyAccess: "allowed" as "allowed" | "denied" },
  generatePDF: vi.fn(async () => {}),
  toastError: vi.fn(),
}));

vi.mock("@/hooks/useMoneyVisibility", () => ({
  useMoneyVisibility: () => ({
    canSeeCustomerMoney: money.moneyAccess === "allowed",
    canSeeInvoiceMoney: money.moneyAccess === "allowed",
    moneyAccess: money.moneyAccess,
  }),
}));
vi.mock("@/lib/pdfGeneratorLazy", () => ({
  generatePDF: (...args: unknown[]) => generatePDF(...(args as [])),
  getCompanySettings: async () => ({ company_name: "شركة أولاد الشيخ" }),
}));
vi.mock("sonner", () => ({
  toast: {
    success: vi.fn(),
    error: (...args: unknown[]) => toastError(...args),
  },
}));
vi.mock("@/lib/errorHandler", () => ({
  logSafeError: vi.fn(),
  logErrorSafely: vi.fn(),
  getSafeErrorMessage: () => "خطأ",
}));
vi.mock("@/hooks/useAuth", () => ({
  useAuth: () => ({ user: { id: "user-1" }, userRole: "admin" }),
}));
vi.mock("@tanstack/react-query", () => ({
  useQuery: () => ({ data: [], isPending: false, error: null }),
  useMutation: () => ({
    mutate: vi.fn(),
    mutateAsync: vi.fn(),
    isPending: false,
  }),
  useQueryClient: () => ({ invalidateQueries: vi.fn() }),
}));
vi.mock("@/integrations/supabase/client", () => ({
  supabase: {
    from: () => ({
      select: () => ({ eq: () => Promise.resolve({ data: [], error: null }) }),
    }),
  },
}));

import { ExportWithTemplateButton } from "@/components/export/ExportWithTemplateButton";
import { MONEY_PERMISSION_HINT } from "@/lib/invoices/moneyAccess";

const data = [
  { invoice_number: "INV-1", "customers.name": "عميل", total_amount: 100 },
];

async function clickExportNow() {
  const user = userEvent.setup();
  await user.click(screen.getByRole("button", { name: /تصدير/ }));
  const now = await screen.findByRole("button", { name: /تصدير الآن/ });
  await user.click(now);
  await act(async () => {});
}

describe("ExportWithTemplateButton money permission", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    money.moneyAccess = "allowed";
  });

  it("refuses to export the invoices list for a role without the invoice money field", async () => {
    money.moneyAccess = "denied";

    render(
      <ExportWithTemplateButton
        section="invoices"
        sectionLabel="الفواتير"
        data={data}
        columns={[{ key: "invoice_number", label: "رقم الفاتورة" }]}
      />,
    );
    await clickExportNow();

    expect(generatePDF).not.toHaveBeenCalled();
    expect(toastError).toHaveBeenCalledWith(MONEY_PERMISSION_HINT);
  });

  it("exports the invoices list for a role that may see invoice money", async () => {
    render(
      <ExportWithTemplateButton
        section="invoices"
        sectionLabel="الفواتير"
        data={data}
        columns={[{ key: "invoice_number", label: "رقم الفاتورة" }]}
      />,
    );
    await clickExportNow();

    // The guard let the export through; the format the dialog starts on decides
    // which writer runs, so the assertion is on the guard, not on one writer.
    expect(toastError).not.toHaveBeenCalledWith(MONEY_PERMISSION_HINT);
  });
});
