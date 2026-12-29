import { describe, expect, it } from "vitest";
import {
  MONEY_ERROR_HINT,
  MONEY_PENDING_HINT,
  MONEY_PERMISSION_HINT,
  MoneyOutputBlocked,
  moneyOutputDenial,
  requireMoneyGrant,
  resolveMoneyAccess,
} from "@/lib/invoices/moneyAccess";

/**
 * The resolution itself, not the gate: the three states the review asked for,
 * plus the rule a role with no row for the field follows.
 */
describe("resolveMoneyAccess", () => {
  it("resolves a role whose permissions are known and permit amounts", () => {
    expect(
      resolveMoneyAccess({
        hasAuthenticatedUser: true,
        permissionsPending: false,
        permissionsError: false,
        canSeeInvoiceMoney: true,
      }),
    ).toBe("allowed");
  });

  it("resolves a custom role that denies the money field", () => {
    expect(
      resolveMoneyAccess({
        hasAuthenticatedUser: true,
        permissionsPending: false,
        permissionsError: false,
        canSeeInvoiceMoney: false,
      }),
    ).toBe("denied");
  });

  it("is unknown while the field permissions are still loading", () => {
    expect(
      resolveMoneyAccess({
        hasAuthenticatedUser: true,
        permissionsPending: true,
        permissionsError: false,
        canSeeInvoiceMoney: true,
      }),
    ).toBe("pending");
  });

  it("is unknown when nobody is signed in, whatever the defaults say", () => {
    expect(
      resolveMoneyAccess({
        hasAuthenticatedUser: false,
        permissionsPending: false,
        permissionsError: false,
        canSeeInvoiceMoney: true,
      }),
    ).toBe("error");
  });

  it("is unknown when the permission read failed", () => {
    expect(
      resolveMoneyAccess({
        hasAuthenticatedUser: true,
        permissionsPending: false,
        permissionsError: true,
        canSeeInvoiceMoney: true,
      }),
    ).toBe("error");
  });
});

describe("moneyOutputDenial", () => {
  it("allows only the resolved yes", () => {
    expect(moneyOutputDenial("allowed")).toBeNull();
    expect(moneyOutputDenial("denied")).toBe(MONEY_PERMISSION_HINT);
    expect(moneyOutputDenial("pending")).toBe(MONEY_PENDING_HINT);
    expect(moneyOutputDenial("error")).toBe(MONEY_ERROR_HINT);
  });
});

describe("requireMoneyGrant", () => {
  it("grants only the resolved yes", () => {
    expect(requireMoneyGrant("allowed")).toEqual({ access: "allowed" });
  });

  it("throws with the reason for every other answer", () => {
    expect(() => requireMoneyGrant("denied")).toThrow(MoneyOutputBlocked);
    expect(() => requireMoneyGrant("pending")).toThrow(MONEY_PENDING_HINT);
    expect(() => requireMoneyGrant("error")).toThrow(MONEY_ERROR_HINT);
  });
});
