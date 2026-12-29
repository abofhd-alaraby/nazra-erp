import { describe, expect, it } from "vitest";
import {
  agingBuckets,
  agingOutstanding,
  bucketOf,
  daysOverdue,
  delayStateOf,
  oldestOverdueBucket,
  orderForDisplay,
  remainingOf,
} from "../aging";

const TODAY = new Date("2026-12-09T10:00:00+02:00");

const row = (due: string | null, total: number, paid = 0) => ({
  due_date: due,
  total_amount: total,
  paid_amount: paid,
});

describe("daysOverdue", () => {
  it("counts whole days from the due date to today", () => {
    expect(daysOverdue("2026-12-09", TODAY)).toBe(0);
    expect(daysOverdue("2026-11-09", TODAY)).toBe(30);
    expect(daysOverdue("2026-12-20", TODAY)).toBe(-11);
  });

  it("reads a timestamp by its date part", () => {
    expect(daysOverdue("2026-11-30T23:30:00+02:00", TODAY)).toBe(9);
  });

  it("returns null for a missing or unreadable date", () => {
    expect(daysOverdue(null, TODAY)).toBeNull();
    expect(daysOverdue("not a date", TODAY)).toBeNull();
  });
});

describe("bucketOf", () => {
  it("skips invoices with nothing left to collect", () => {
    expect(bucketOf(row("2026-11-01", 1000, 1000), TODAY)).toBeNull();
    expect(bucketOf(row("2026-11-01", 1000, 1200), TODAY)).toBeNull();
  });

  it("splits overdue balances at 30, 60 and 90 days", () => {
    expect(bucketOf(row("2026-12-09", 1000), TODAY)).toBe("d0_30");
    expect(bucketOf(row("2026-11-09", 1000), TODAY)).toBe("d0_30");
    expect(bucketOf(row("2026-11-08", 1000), TODAY)).toBe("d31_60");
    expect(bucketOf(row("2026-10-10", 1000), TODAY)).toBe("d31_60");
    expect(bucketOf(row("2026-10-09", 1000), TODAY)).toBe("d61_90");
    expect(bucketOf(row("2026-09-30", 1000), TODAY)).toBe("d61_90");
    expect(bucketOf(row("2026-09-01", 1000), TODAY)).toBe("d90_plus");
  });

  it("keeps a not-yet-due balance out of the overdue buckets", () => {
    expect(bucketOf(row("2026-12-20", 1000), TODAY)).toBe("not_due");
  });

  it("reports a missing due date instead of guessing a range", () => {
    expect(bucketOf(row(null, 1000), TODAY)).toBe("no_due_date");
  });
});

describe("agingBuckets", () => {
  it("returns every bucket in order, with counts and remaining balances", () => {
    const buckets = agingBuckets(
      [
        row("2026-12-09", 1000, 400), // 600, due today      -> d0_30
        row("2026-11-08", 500), // 500, 31 days        -> d31_60
        row("2026-10-09", 700), // 700, 61 days        -> d61_90
        row("2026-09-01", 100), // 100, 99 days        -> d90_plus
        row("2026-12-20", 300), // 300, not due yet    -> not_due
        row(null, 200), // 200, no due date    -> no_due_date
        row("2026-10-01", 900, 900), // paid in full        -> skipped
      ],
      TODAY,
    );

    expect(buckets.map((b) => b.key)).toEqual([
      "not_due",
      "d0_30",
      "d31_60",
      "d61_90",
      "d90_plus",
      "no_due_date",
    ]);
    expect(buckets.map((b) => b.count)).toEqual([1, 1, 1, 1, 1, 1]);
    expect(buckets.map((b) => b.remaining)).toEqual([
      300, 600, 500, 700, 100, 200,
    ]);
    expect(agingOutstanding(buckets)).toBe(2400);
  });

  it("returns zeros rather than an empty strip when there is no debt", () => {
    const buckets = agingBuckets([row("2026-11-01", 100, 100)], TODAY);
    expect(buckets).toHaveLength(6);
    expect(agingOutstanding(buckets)).toBe(0);
  });
});

describe("remainingOf", () => {
  it("never reports a negative balance", () => {
    expect(remainingOf({ total_amount: 100, paid_amount: 150 })).toBe(0);
    expect(remainingOf({ total_amount: null, paid_amount: null })).toBe(0);
  });
});

describe("delayStateOf", () => {
  it("separates lateness from payment state instead of one dash", () => {
    expect(delayStateOf(row("2026-11-09", 1000), TODAY)).toEqual({
      kind: "late",
      days: 30,
    });
    expect(delayStateOf(row("2026-12-09", 1000), TODAY)).toEqual({
      kind: "due_today",
    });
    expect(delayStateOf(row("2026-12-20", 1000), TODAY)).toEqual({
      kind: "not_due",
      daysLeft: 11,
    });
    expect(delayStateOf(row(null, 1000), TODAY)).toEqual({
      kind: "no_due_date",
    });
    expect(delayStateOf(row("not a date", 1000), TODAY)).toEqual({
      kind: "no_due_date",
    });
    expect(delayStateOf(row("2026-11-09", 1000, 1000), TODAY)).toEqual({
      kind: "settled",
    });
  });

  it("calls a part-paid invoice late, because it still owes money", () => {
    expect(delayStateOf(row("2026-11-09", 1000, 400), TODAY)).toEqual({
      kind: "late",
      days: 30,
    });
  });
});

describe("orderForDisplay", () => {
  const buckets = agingBuckets(
    [
      row("2026-12-09", 300), // not due
      row("2026-12-09", 600), // due today, 0-30
      row("2026-08-01", 700), // +90
      row(null, 200), // no due date
    ],
    TODAY,
  );

  it("leads with the oldest bucket that carries debt", () => {
    expect(oldestOverdueBucket(buckets)).toBe("d90_plus");
    expect(orderForDisplay(buckets)[0].key).toBe("d90_plus");
  });

  it("never lets a not-due or no-due-date bucket claim the lead, whatever it carries", () => {
    const heavy = agingBuckets(
      [
        row("2027-06-01", 90_000), // not due, and by far the largest balance
        row(null, 40_000), // no due date at all
        row("2026-11-20", 1_000), // the only overdue row
      ],
      TODAY,
    );
    expect(oldestOverdueBucket(heavy)).toBe("d0_30");
    const lead = orderForDisplay(heavy)[0];
    expect(lead.key).toBe("d0_30");
    expect(lead.remaining).toBeGreaterThan(0);
  });

  it("keeps the canonical order when nothing is overdue", () => {
    const quiet = agingBuckets([row("2026-12-30", 500), row(null, 100)], TODAY);
    expect(oldestOverdueBucket(quiet)).toBeNull();
    expect(orderForDisplay(quiet).map((b) => b.key)).toEqual(
      quiet.map((b) => b.key),
    );
  });
});
