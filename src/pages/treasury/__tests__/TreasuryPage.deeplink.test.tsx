import { describe, expect, it, vi, beforeEach } from "vitest";
import { render, screen, waitFor } from "@/test/utils";

/**
 * ?action=new opens the cash-register form — but only if the person may create
 * in treasury. Permissions arrive asynchronously, so the first render sees
 * `hasPermission -> false`. The link must still open the form when the
 * permission arrives.
 */

// Stable across renders, like the real useSearchParams.
const SEARCH = new URLSearchParams("action=new");
const SET_SEARCH = vi.fn();

let permissionsLoaded = false;
const denyAll = () => false;
const allowAll = () => true;

vi.mock("@/hooks/usePermissions", () => ({
  usePermissions: () => ({
    hasPermission: permissionsLoaded ? allowAll : denyAll,
    canViewField: () => true,
    isAdmin: false,
  }),
}));

vi.mock("@/lib/router-compat", () => ({
  useSearchParams: () => [SEARCH, SET_SEARCH],
  useNavigate: () => vi.fn(),
}));

vi.mock("@/hooks/use-mobile", () => ({ useIsMobile: () => false }));

vi.mock("@/hooks/treasury", () => ({
  useCashRegisters: () => ({
    data: [],
    isLoading: false,
    error: null,
    refetch: vi.fn(),
  }),
  useTreasuryBalances: () => ({ data: null }),
}));

vi.mock("@/components/navigation/PageHeader", () => ({
  default: ({ title }: { title?: string }) => <h1>{title}</h1>,
}));

vi.mock("@/components/mobile/PullToRefresh", () => ({
  PullToRefresh: ({ children }: { children: React.ReactNode }) => (
    <>{children}</>
  ),
}));

vi.mock("@/components/treasury/CashRegisterFormDialog", () => ({
  CashRegisterFormDialog: ({ open }: { open: boolean }) =>
    open ? <div data-testid="register-dialog" /> : null,
}));

vi.mock("@/components/treasury/CashTransactionDialog", () => ({
  CashTransactionDialog: () => null,
}));

import TreasuryPage from "../TreasuryPage";

describe("TreasuryPage — ?action=new deep link", () => {
  beforeEach(() => {
    permissionsLoaded = false;
  });

  it("opens the register form when the permission arrives after the first render", async () => {
    const { rerender } = render(<TreasuryPage />);
    expect(screen.queryByTestId("register-dialog")).toBeNull();

    permissionsLoaded = true;
    rerender(<TreasuryPage />);

    await waitFor(() =>
      expect(screen.getByTestId("register-dialog")).toBeTruthy(),
    );
  });
});
