import { renderHook } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";

/**
 * Source-level tests: these run the real `usePermissions` and the real
 * `useMoneyVisibility` against injected *query* states, so they prove the
 * resolution itself — not a consumer reacting to a prepared answer.
 *
 * `useQuery` is emulated the way React Query behaves: a query that is disabled
 * (no custom role, so nothing to fetch) reports `isPending: true` forever.
 */
const { db } = vi.hoisted(() => ({
  db: {
    user: { id: "user-1" as string | null },
    userRole: "sales" as string,
    customRole: null as { id: string } | null,
    customRolePending: false,
    customRoleError: false,
    fieldPermissions: undefined as
      | Array<{ section: string; field_name: string; can_view: boolean }>
      | undefined,
    fieldPermissionsError: false,
  },
}));

vi.mock("@/hooks/useAuth", () => ({
  useAuth: () => ({
    user: db.user ? { id: db.user } : null,
    userRole: db.userRole,
  }),
}));

vi.mock("@tanstack/react-query", () => ({
  useQuery: (options: { queryKey: unknown[]; enabled?: boolean }) => {
    const key = String(options.queryKey[0]);
    if (key === "user-custom-role") {
      return {
        data: db.customRole,
        isPending: db.customRolePending,
        isError: db.customRoleError,
      };
    }
    if (key === "field-permissions") {
      // Disabled query: no custom role means nothing to read, and React Query
      // still reports it as pending.
      if (!db.customRole)
        return { data: undefined, isPending: true, isError: false };
      return {
        data: db.fieldPermissions,
        isPending: false,
        isError: db.fieldPermissionsError,
      };
    }
    return { data: [], isPending: false, isError: false };
  },
}));

// The hook module imports the client at load time; the query itself is injected.
vi.mock("@/integrations/supabase/client", () => ({
  supabase: { from: () => ({}) },
}));

import { useMoneyVisibility } from "@/hooks/useMoneyVisibility";

const moneyRow = { section: "invoices", field_name: "money", can_view: false };
const totalRow = {
  section: "invoices",
  field_name: "total_amount",
  can_view: false,
};
const paidRow = {
  section: "invoices",
  field_name: "paid_amount",
  can_view: false,
};

describe("useMoneyVisibility over the real usePermissions", () => {
  beforeEach(() => {
    db.user = { id: "user-1" };
    db.userRole = "sales";
    db.customRole = null;
    db.customRolePending = false;
    db.customRoleError = false;
    db.fieldPermissions = undefined;
    db.fieldPermissionsError = false;
  });

  it("a built-in role with no custom role resolves at once instead of staying pending", () => {
    const { result } = renderHook(() => useMoneyVisibility());
    expect(result.current.moneyAccess).toBe("allowed");
  });

  it("a custom role whose rows do not touch the money field keeps the documented default (visible)", () => {
    db.customRole = { id: "role-1" };
    db.fieldPermissions = [];
    const { result } = renderHook(() => useMoneyVisibility());
    expect(result.current.moneyAccess).toBe("allowed");
  });

  it("a custom role that denies the money field is denied", () => {
    db.customRole = { id: "role-1" };
    db.fieldPermissions = [moneyRow, totalRow, paidRow];
    const { result } = renderHook(() => useMoneyVisibility());
    expect(result.current.moneyAccess).toBe("denied");
  });

  it("a failed field-permission read is an error, not the visible default", () => {
    db.customRole = { id: "role-1" };
    db.fieldPermissions = undefined;
    db.fieldPermissionsError = true;
    const { result } = renderHook(() => useMoneyVisibility());
    expect(result.current.moneyAccess).toBe("error");
  });

  it("a read still in flight is pending", () => {
    db.customRolePending = true;
    const { result } = renderHook(() => useMoneyVisibility());
    expect(result.current.moneyAccess).toBe("pending");
  });
});
