import { act, render, screen } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";

/**
 * Bulk printing produces the same priced sheet as the single invoice, so it
 * asks the same gate before it builds — not when the button was drawn.
 */
const { money, buildBulk } = vi.hoisted(() => ({
  money: { moneyAccess: "allowed" as "allowed" | "denied" },
  buildBulk: vi.fn(),
}));

vi.mock("@/hooks/useMoneyVisibility", () => ({
  useMoneyVisibility: () => ({
    canSeeCustomerMoney: money.moneyAccess === "allowed",
    canSeeInvoiceMoney: money.moneyAccess === "allowed",
    moneyAccess: money.moneyAccess,
  }),
}));
vi.mock("@/lib/bulkInvoicePdfGenerator", () => ({
  buildBulkInvoicesPDF: (...args: unknown[]) => buildBulk(...(args as [])),
}));
vi.mock("@/lib/errorHandler", () => ({ logErrorSafely: vi.fn() }));

import { BulkPrintConfirmDialog } from "@/components/invoices/BulkPrintConfirmDialog";
import { MONEY_PERMISSION_HINT } from "@/lib/invoices/moneyAccess";

describe("BulkPrintConfirmDialog money permission", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    money.moneyAccess = "allowed";
    buildBulk.mockResolvedValue({
      doc: { output: () => new Blob(["x"], { type: "application/pdf" }) },
      pageCount: 1,
      fileName: "invoices.pdf",
    });
  });

  it("refuses to build the bulk file for a role without the invoice money field", async () => {
    money.moneyAccess = "denied";

    render(
      <BulkPrintConfirmDialog
        open
        onOpenChange={() => {}}
        invoices={[]}
        selectedIds={["inv-1"]}
      />,
    );
    await act(async () => {});

    expect(buildBulk).not.toHaveBeenCalled();
    expect(screen.getAllByText(MONEY_PERMISSION_HINT).length).toBeGreaterThan(
      0,
    );
  });

  it("builds the bulk file for a role that may see invoice money", async () => {
    render(
      <BulkPrintConfirmDialog
        open
        onOpenChange={() => {}}
        invoices={[]}
        selectedIds={["inv-1"]}
      />,
    );
    await act(async () => {});

    expect(buildBulk).toHaveBeenCalledWith(["inv-1"], { access: "allowed" });
  });
});
