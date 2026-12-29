import { act, render, screen } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";

/**
 * The print path is the same document as the download: preview, browser print
 * and PDF all come from `buildInvoiceV23Document`. A role without the invoice
 * money field must not get any of them, so the dialog refuses to build at all.
 */
const { money, buildDocument } = vi.hoisted(() => ({
  money: { moneyAccess: "allowed" as "allowed" | "denied" },
  buildDocument: vi.fn(async () => ({
    html: '<div class="sheet"></div>',
    css: "",
    pageCount: 1,
    title: "فاتورة INV-000123",
  })),
}));

vi.mock("@/hooks/useMoneyVisibility", () => ({
  useMoneyVisibility: () => ({
    canSeeCustomerMoney: money.moneyAccess === "allowed",
    canSeeInvoiceMoney: money.moneyAccess === "allowed",
    moneyAccess: money.moneyAccess,
  }),
}));
vi.mock("@/lib/pdf/invoiceV23/buildDocument", () => ({
  buildInvoiceV23Document: (...args: unknown[]) =>
    buildDocument(...(args as [])),
}));
vi.mock("@/hooks/useBrandingLogo", () => ({
  useBrandingLogo: () => ({ logoUrl: null, isPending: false }),
}));
vi.mock("@/integrations/supabase/client", () => ({
  supabase: {
    from: () => ({
      select: () => ({
        maybeSingle: async () => ({ data: null, error: null }),
        eq: () => ({ single: async () => ({ data: null, error: null }) }),
      }),
    }),
  },
}));
vi.mock("@tanstack/react-query", () => ({
  useQuery: (options: { queryKey: unknown[] }) => {
    const key = String(options.queryKey[0]);
    if (key === "company-settings")
      return {
        data: { company_name: "شركة أولاد الشيخ" },
        isPending: false,
        error: null,
      };
    if (key === "invoice-print")
      return {
        data: {
          id: "inv-1",
          invoice_number: "INV-000123",
          customers: { name: "عميل" },
        },
        isPending: false,
        error: null,
      };
    return { data: [], isPending: false, error: null };
  },
}));

vi.mock("@/components/print/invoiceV23/InvoiceV23Preview", () => ({
  InvoiceV23Preview: () => null,
}));

import { MONEY_PERMISSION_HINT } from "@/lib/invoices/moneyAccess";
import { InvoicePrintView } from "@/components/print/InvoicePrintView";

describe("InvoicePrintView money permission", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    money.moneyAccess = "allowed";
  });

  it("refuses to build the print document without the invoice money field", async () => {
    money.moneyAccess = "denied";

    render(<InvoicePrintView invoiceId="inv-1" open onOpenChange={() => {}} />);
    await act(async () => {});

    expect(screen.getByRole("alert")).toHaveTextContent(MONEY_PERMISSION_HINT);
    expect(buildDocument).not.toHaveBeenCalled();
    expect(screen.getByRole("button", { name: /تحميل PDF/ })).toBeDisabled();
  });
});
