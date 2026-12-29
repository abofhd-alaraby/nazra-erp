import { describe, it, expect } from "vitest";
import {
  countsAsSale,
  countsAsPurchase,
  remainingOn,
  sumSales,
  sumCollected,
  sumOutstanding,
  startOfDayIso,
  startOfNextDayIso,
  localDateOnly,
  SALES_COUNTED_STATUSES,
  PURCHASE_COUNTED_STATUSES,
} from "../inclusion";

describe("which documents count (H14)", () => {
  it("counts approved and completed invoices", () => {
    expect(SALES_COUNTED_STATUSES).toEqual(["approved", "completed"]);
    expect(countsAsSale({ status: "approved" })).toBe(true);
    expect(countsAsSale({ status: "completed" })).toBe(true);
  });

  it("never counts a draft, a pending approval or a cancelled invoice", () => {
    expect(countsAsSale({ status: "draft" })).toBe(false);
    expect(countsAsSale({ status: "pending" })).toBe(false);
    expect(countsAsSale({ status: "cancelled" })).toBe(false);
    expect(countsAsSale({})).toBe(false);
  });

  it("counts posted and paid purchase invoices only", () => {
    expect(PURCHASE_COUNTED_STATUSES).toEqual(["posted", "paid"]);
    expect(countsAsPurchase({ status: "posted" })).toBe(true);
    expect(countsAsPurchase({ status: "paid" })).toBe(true);
    expect(countsAsPurchase({ status: "draft" })).toBe(false);
    expect(countsAsPurchase({ status: "cancelled" })).toBe(false);
  });
});

describe("what a balance means (H14)", () => {
  it("reads what a document still owes, not its full total", () => {
    expect(remainingOn({ total_amount: 1000, paid_amount: 400 })).toBe(600);
    expect(remainingOn({ total_amount: 1000, paid_amount: null })).toBe(1000);
    expect(remainingOn({ total_amount: "1250.50", paid_amount: "0.50" })).toBe(
      1250,
    );
  });

  it("sums only the documents that count", () => {
    const rows = [
      { status: "approved", total_amount: 100, paid_amount: 40 },
      { status: "completed", total_amount: 50, paid_amount: 50 },
      { status: "draft", total_amount: 9999, paid_amount: 0 },
      { status: "cancelled", total_amount: 9999, paid_amount: 0 },
      { status: "pending", total_amount: 9999, paid_amount: 0 },
    ];
    expect(sumSales(rows)).toBe(150);
    expect(sumCollected(rows)).toBe(90);
    expect(sumOutstanding(rows)).toBe(60);
  });

  it("rounds once, with the same rule the screen uses", () => {
    const rows = [
      { status: "approved", total_amount: 0.1, paid_amount: 0 },
      { status: "approved", total_amount: 0.2, paid_amount: 0 },
    ];
    expect(sumSales(rows)).toBe(0.3);
  });
});

describe("report periods (H14)", () => {
  const day = new Date(2026, 11, 28, 14, 30, 0);

  it("starts at local midnight and ends at the next local midnight", () => {
    const start = new Date(startOfDayIso(day));
    const end = new Date(startOfNextDayIso(day));
    expect(start.getHours()).toBe(0);
    expect(start.getMinutes()).toBe(0);
    expect(end.getTime() - start.getTime()).toBe(24 * 60 * 60 * 1000);
  });

  it("writes a plain local date for date columns", () => {
    expect(localDateOnly(day)).toBe("2026-12-28");
  });
});
