import { renderHook } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import type { ReactNode } from "react";
import { beforeEach, describe, expect, it, vi } from "vitest";

/**
 * Raw-state tests: nothing is injected as a ready answer. The session state and
 * the Supabase results (a returned `error` in the result, or a thrown one) go
 * through the real `usePermissions`, the real React Query and the real denial
 * chain, separately for each of the two reads.
 */
const { auth, tables } = vi.hoisted(() => ({
  auth: { user: null as { id: string } | null, loading: true },
  tables: {
    userRoles: { data: null as unknown, error: null as unknown },
    fieldPermissions: { data: [] as unknown, error: null as unknown },
    throwOn: null as string | null,
  },
}));

vi.mock("@/hooks/useAuth", () => ({
  useAuth: () => ({
    user: auth.user,
    userRole: "sales",
    loading: auth.loading,
  }),
}));

vi.mock("@/integrations/supabase/client", () => {
  const make = (table: string) => {
    const result = () => {
      if (tables.throwOn === table)
        return Promise.reject(new Error(`${table} read failed`));
      if (table === "user_roles") return Promise.resolve(tables.userRoles);
      if (table === "role_field_permissions")
        return Promise.resolve(tables.fieldPermissions);
      return Promise.resolve({ data: [], error: null });
    };
    const chain: Record<string, unknown> = {};
    chain.select = () => chain;
    chain.eq = () => chain;
    chain.maybeSingle = () => result();
    chain.single = () => result();
    chain.then = (
      resolve: (v: unknown) => unknown,
      reject: (e: unknown) => unknown,
    ) => result().then(resolve, reject);
    return chain;
  };
  return { supabase: { from: (table: string) => make(table) } };
});

import { useMoneyVisibility } from "@/hooks/useMoneyVisibility";
import {
  MONEY_ERROR_HINT,
  MONEY_PENDING_HINT,
  moneyOutputDenial,
} from "@/lib/invoices/moneyAccess";

function wrapper({ children }: { children: ReactNode }) {
  const client = new QueryClient({
    defaultOptions: { queries: { retry: false, gcTime: 0 } },
  });
  return <QueryClientProvider client={client}>{children}</QueryClientProvider>;
}

const roleRow = {
  data: { custom_role_id: "role-1", custom_roles: { id: "role-1" } },
  error: null,
};

describe("money access from raw state", () => {
  beforeEach(() => {
    auth.user = null;
    auth.loading = true;
    tables.userRoles = { data: null, error: null };
    tables.fieldPermissions = { data: [], error: null };
    tables.throwOn = null;
  });

  it("an unresolved session is unknown and blocks the output, not the visible default", () => {
    const { result } = renderHook(() => useMoneyVisibility(), { wrapper });
    expect(result.current.moneyAccess).toBe("pending");
    expect(moneyOutputDenial(result.current.moneyAccess)).toBe(
      MONEY_PENDING_HINT,
    );
  });

  it("a finished session with no signed-in user stays blocked", () => {
    auth.loading = false;
    auth.user = null;
    const { result } = renderHook(() => useMoneyVisibility(), { wrapper });
    expect(result.current.moneyAccess).toBe("error");
    expect(moneyOutputDenial(result.current.moneyAccess)).toBe(
      MONEY_ERROR_HINT,
    );
  });

  it('an error returned inside the custom-role result is a failure, not "no custom role"', async () => {
    auth.loading = false;
    auth.user = { id: "user-1" };
    tables.userRoles = { data: null, error: { message: "permission denied" } };

    const { result } = renderHook(() => useMoneyVisibility(), { wrapper });
    await vi.waitFor(() => {
      expect(result.current.moneyAccess).toBe("error");
    });
    expect(moneyOutputDenial(result.current.moneyAccess)).toBe(
      MONEY_ERROR_HINT,
    );
  });

  it("an error returned inside the field-permission result is a failure, not the visible default", async () => {
    auth.loading = false;
    auth.user = { id: "user-1" };
    tables.userRoles = roleRow;
    tables.fieldPermissions = {
      data: null,
      error: { message: "permission denied" },
    };

    const { result } = renderHook(() => useMoneyVisibility(), { wrapper });
    await vi.waitFor(() => {
      expect(result.current.moneyAccess).toBe("error");
    });
    expect(moneyOutputDenial(result.current.moneyAccess)).toBe(
      MONEY_ERROR_HINT,
    );
  });

  it("a thrown custom-role read is a failure too", async () => {
    auth.loading = false;
    auth.user = { id: "user-1" };
    tables.throwOn = "user_roles";

    const { result } = renderHook(() => useMoneyVisibility(), { wrapper });
    await vi.waitFor(() => {
      expect(result.current.moneyAccess).toBe("error");
    });
  });

  it("a thrown field-permission read is a failure too", async () => {
    auth.loading = false;
    auth.user = { id: "user-1" };
    tables.userRoles = roleRow;
    tables.throwOn = "role_field_permissions";

    const { result } = renderHook(() => useMoneyVisibility(), { wrapper });
    await vi.waitFor(() => {
      expect(result.current.moneyAccess).toBe("error");
    });
  });

  it("a successful read with no rows keeps the documented default (visible)", async () => {
    auth.loading = false;
    auth.user = { id: "user-1" };
    tables.userRoles = roleRow;
    tables.fieldPermissions = { data: [], error: null };

    const { result } = renderHook(() => useMoneyVisibility(), { wrapper });
    await vi.waitFor(() => {
      expect(result.current.moneyAccess).toBe("allowed");
    });
  });
});
