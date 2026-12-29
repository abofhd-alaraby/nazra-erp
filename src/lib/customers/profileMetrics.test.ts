import { describe, it, expect } from "vitest";
import {
  creditUsePercent,
  computeProfileMetrics,
  overdueDays,
  buildSummarySentence,
} from "./profileMetrics";

const now = new Date("2026-11-27T00:00:00Z").getTime();
const inv = (o: Partial<Parameters<typeof overdueDays>[0]>) => ({
  id: "x",
  total_amount: 0,
  paid_amount: 0,
  due_date: null,
  created_at: "2026-11-27T00:00:00Z",
  ...o,
});

describe("profile metrics", () => {
  it("credit use = outstanding / credit limit", () => {
    expect(creditUsePercent(4000, 30000)).toBe(13);
    expect(creditUsePercent(4000, 0)).toBeNull();
  });
  it("overdue days from due date", () => {
    expect(overdueDays(inv({ due_date: "2026-09-25" }), now)).toBe(63);
    expect(overdueDays(inv({ due_date: "2026-12-30" }), now)).toBe(0);
  });
  it("outstanding ignores cancelled and paid invoices", () => {
    const m = computeProfileMetrics(
      [
        inv({ total_amount: 1000, paid_amount: 200, due_date: "2026-09-25" }),
        inv({ total_amount: 500, paid_amount: 500 }),
        inv({ total_amount: 900, status: "cancelled" }),
      ],
      now,
    );
    expect(m.outstanding).toBe(800);
    expect(m.openCount).toBe(1);
    expect(m.over60Amount).toBe(800);
    expect(m.oldestOverdueDays).toBe(63);
  });
  it("counts open invoices from payment_status when the money columns are refused", () => {
    const refused = [
      {
        id: "a",
        due_date: null,
        created_at: "2026-11-27T00:00:00Z",
        payment_status: "unpaid",
      },
      {
        id: "b",
        due_date: null,
        created_at: "2026-11-27T00:00:00Z",
        payment_status: "partial",
      },
      {
        id: "c",
        due_date: null,
        created_at: "2026-11-27T00:00:00Z",
        payment_status: "paid",
      },
    ] as Parameters<typeof computeProfileMetrics>[0];
    const m = computeProfileMetrics(refused, now);
    expect(m.openCount).toBe(2);
    expect(m.outstanding).toBe(0);
  });
  it("a paid invoice is never open, even with no amount columns", () => {
    const m = computeProfileMetrics(
      [
        {
          id: "a",
          due_date: null,
          created_at: "2026-11-27T00:00:00Z",
          payment_status: "paid",
        },
      ] as Parameters<typeof computeProfileMetrics>[0],
      now,
    );
    expect(m.openCount).toBe(0);
  });
  it("arabic count phrases follow the number", () => {
    expect(
      buildSummarySentence({
        name: "عميل",
        outstanding: 0,
        openCount: 1,
        oldestOverdueDays: 11,
        fmt: String,
        hideMoney: true,
      }),
    ).toBe("عميل: فاتورة واحدة مفتوحة. أقدم دين متأخر 11 يومًا.");
    expect(
      buildSummarySentence({
        name: "عميل",
        outstanding: 0,
        openCount: 5,
        oldestOverdueDays: 2,
        fmt: String,
        hideMoney: true,
      }),
    ).toBe("عميل: 5 فواتير مفتوحة. أقدم دين متأخر يومين.");
    expect(
      buildSummarySentence({
        name: "عميل",
        outstanding: 0,
        openCount: 0,
        oldestOverdueDays: 0,
        fmt: String,
        hideMoney: true,
      }),
    ).toBe("عميل: لا فواتير مفتوحة.");
  });
  it("summary sentence", () => {
    expect(
      buildSummarySentence({
        name: "أحمد",
        outstanding: 10,
        openCount: 2,
        lastPayment: null,
        oldestOverdueDays: 0,
        fmt: String,
      }),
    ).toBe("أحمد مدين بـ 10 على فاتورتين مفتوحتين. لا توجد دفعات مسجلة.");
  });
});
