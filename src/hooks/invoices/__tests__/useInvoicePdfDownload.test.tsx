import { act, renderHook } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";

/**
 * The money field permission has to reach the file, not only the button.
 *
 * `useMoneyVisibility` is the same gate the invoice screens use for amounts;
 * these two cases pin the contract: with the permission the file is built, and
 * without it nothing is built at all — the PDF engine is never even imported.
 */
const { money, downloadById, toast } = vi.hoisted(() => ({
  money: {
    moneyAccess: "allowed" as "allowed" | "denied" | "pending" | "error",
  },
  downloadById: vi.fn(),
  toast: { loading: vi.fn(() => "toast-1"), success: vi.fn(), error: vi.fn() },
}));

vi.mock("@/hooks/useMoneyVisibility", () => ({
  useMoneyVisibility: () => ({
    canSeeCustomerMoney: money.moneyAccess === "allowed",
    canSeeInvoiceMoney: money.moneyAccess === "allowed",
    moneyAccess: money.moneyAccess,
  }),
}));
vi.mock("@/lib/pdf/invoiceV23/downloadById", () => ({
  downloadInvoiceV23ById: (invoiceId: string, access: string) =>
    downloadById(invoiceId, access),
}));
vi.mock("sonner", () => ({ toast }));
vi.mock("@/lib/errorHandler", () => ({ logErrorSafely: vi.fn() }));

import {
  MONEY_PENDING_HINT,
  MONEY_PERMISSION_HINT,
} from "@/lib/invoices/moneyAccess";
import { useInvoicePdfDownload } from "@/hooks/invoices/useInvoicePdfDownload";

describe("useInvoicePdfDownload", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    money.moneyAccess = "allowed";
    downloadById.mockResolvedValue("فاتورة INV-000123.pdf");
  });

  it("builds and downloads the file for a role that may see invoice money", async () => {
    const { result } = renderHook(() => useInvoicePdfDownload());

    await act(async () => {
      await result.current.download("invoice-1");
    });

    expect(downloadById).toHaveBeenCalledWith("invoice-1", "allowed");
    expect(toast.success).toHaveBeenCalledWith(
      "تم تحميل فاتورة INV-000123.pdf",
      expect.objectContaining({ id: "toast-1" }),
    );
  });

  it("never builds a file for a role without the money field permission", async () => {
    money.moneyAccess = "denied";
    const { result } = renderHook(() => useInvoicePdfDownload());

    await act(async () => {
      await result.current.download("invoice-1");
    });

    expect(downloadById).not.toHaveBeenCalled();
    expect(toast.loading).not.toHaveBeenCalled();
    expect(toast.error).toHaveBeenCalledWith(MONEY_PERMISSION_HINT);
  });

  it("produces nothing while the permissions are still loading", async () => {
    money.moneyAccess = "pending";
    const { result } = renderHook(() => useInvoicePdfDownload());

    await act(async () => {
      await result.current.download("invoice-1");
    });

    expect(downloadById).not.toHaveBeenCalled();
    expect(toast.error).toHaveBeenCalledWith(MONEY_PENDING_HINT);
  });
});
