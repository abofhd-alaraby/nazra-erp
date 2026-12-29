import { describe, expect, it } from "vitest";
import { evaluateCreditLimit } from "../creditLimit";

describe("evaluateCreditLimit", () => {
  it("no limit set means no restriction", () => {
    expect(
      evaluateCreditLimit({
        creditLimit: null,
        used: 50000,
        paymentMethod: "credit",
      }).state,
    ).toBe("ok");
    expect(
      evaluateCreditLimit({
        creditLimit: 0,
        used: 50000,
        paymentMethod: "credit",
      }).state,
    ).toBe("ok");
  });

  it("inside the limit is ok and reports the percentage", () => {
    const r = evaluateCreditLimit({
      creditLimit: 15000,
      used: 12400,
      newAmount: 0,
      paymentMethod: "credit",
    });
    expect(r.state).toBe("ok");
    expect(r.percent).toBe(83);
    expect(r.excess).toBe(0);
  });

  it("over the limit on credit is blocked and needs a reason", () => {
    const r = evaluateCreditLimit({
      creditLimit: 15000,
      used: 16200,
      paymentMethod: "credit",
    });
    expect(r.state).toBe("block");
    expect(r.blocked).toBe(true);
    expect(r.requiresReason).toBe(true);
    expect(r.excess).toBe(1200);
    expect(r.percent).toBe(108);
  });

  it("over the limit on installment is blocked too", () => {
    expect(
      evaluateCreditLimit({
        creditLimit: 15000,
        used: 16200,
        paymentMethod: "installment",
      }).state,
    ).toBe("block");
  });

  it("over the limit on cash only warns", () => {
    const r = evaluateCreditLimit({
      creditLimit: 15000,
      used: 16200,
      paymentMethod: "cash",
    });
    expect(r.state).toBe("warn");
    expect(r.blocked).toBe(false);
    expect(r.requiresReason).toBe(false);
  });

  it("cash does not add the new amount to the debt", () => {
    expect(
      evaluateCreditLimit({
        creditLimit: 15000,
        used: 10000,
        newAmount: 9000,
        paymentMethod: "cash",
      }).state,
    ).toBe("ok");
  });

  it("a credit invoice that pushes the customer over is blocked", () => {
    const r = evaluateCreditLimit({
      creditLimit: 15000,
      used: 10000,
      newAmount: 6000,
      paymentMethod: "credit",
    });
    expect(r.state).toBe("block");
    expect(r.excess).toBe(1000);
  });

  it("exactly at the limit is not over", () => {
    expect(
      evaluateCreditLimit({
        creditLimit: 15000,
        used: 9000,
        newAmount: 6000,
        paymentMethod: "credit",
      }).state,
    ).toBe("ok");
  });
});
