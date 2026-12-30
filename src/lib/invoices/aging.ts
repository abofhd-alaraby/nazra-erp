/**
 * Debt aging for the invoices screen.
 *
 * The age is measured from `invoices.due_date`, not from the invoice date:
 * a customer owes money from the day it was due, not from the day the
 * document was written. Only rows that still carry a balance are aged — a
 * fully paid invoice is not debt. A row with no due date is reported in its
 * own bucket instead of being guessed into a range, because a guessed bucket
 * would invent a collection priority.
 *
 * Dates are compared as UTC calendar days, so a DST change cannot move an
 * invoice into the wrong bucket. Nothing here reads the clock: the caller
 * passes `today`, which keeps the result reproducible in tests.
 */

export const AGING_BUCKETS = [
  "not_due",
  "d0_30",
  "d31_60",
  "d61_90",
  "d90_plus",
  "no_due_date",
] as const;

export type AgingBucketKey = (typeof AGING_BUCKETS)[number];

/** The three columns this module needs; any extra field is ignored. */
export interface AgingSourceRow {
  total_amount: number | string | null;
  paid_amount: number | string | null;
  due_date: string | null;
}

export interface AgingBucketResult {
  key: AgingBucketKey;
  /** Number of invoices in the bucket. */
  count: number;
  /** Sum of the remaining balances in the bucket, in the document currency. */
  remaining: number;
}

const DAY_MS = 86_400_000;

/** Calendar day of `value` as a UTC millisecond stamp, or null when unreadable. */
function utcCalendarDay(
  value: string | Date | null | undefined,
): number | null {
  if (value === null || value === undefined) return null;
  if (value instanceof Date) {
    if (Number.isNaN(value.getTime())) return null;
    return Date.UTC(value.getFullYear(), value.getMonth(), value.getDate());
  }
  // A date column arrives as "YYYY-MM-DD"; a timestamp keeps its date part.
  const match = /^(\d{4})-(\d{2})-(\d{2})/.exec(value);
  if (!match) return null;
  const stamp = Date.UTC(
    Number(match[1]),
    Number(match[2]) - 1,
    Number(match[3]),
  );
  return Number.isNaN(stamp) ? null : stamp;
}

/** total - paid, floored at 0 so a credit is not counted as debt. */
export function remainingOf(
  row: Pick<AgingSourceRow, "total_amount" | "paid_amount">,
): number {
  const remaining =
    Number(row.total_amount ?? 0) - Number(row.paid_amount ?? 0);
  return Number.isFinite(remaining) && remaining > 0 ? remaining : 0;
}

/**
 * Whole days past the due date. Negative means not due yet, 0 means due
 * today. `null` when the row carries no usable due date.
 */
export function daysOverdue(
  dueDate: string | Date | null | undefined,
  today: Date,
): number | null {
  const due = utcCalendarDay(dueDate);
  const now = utcCalendarDay(today);
  if (due === null || now === null) return null;
  return Math.round((now - due) / DAY_MS);
}

/** Bucket for one invoice, or null when it carries no debt. */
export function bucketOf(
  row: AgingSourceRow,
  today: Date,
): AgingBucketKey | null {
  if (remainingOf(row) <= 0) return null;
  const days = daysOverdue(row.due_date, today);
  if (days === null) return "no_due_date";
  if (days < 0) return "not_due";
  if (days <= 30) return "d0_30";
  if (days <= 60) return "d31_60";
  if (days <= 90) return "d61_90";
  return "d90_plus";
}

/** Every bucket in a stable order, zeros included, so the strip never jumps. */
export function agingBuckets(
  rows: readonly AgingSourceRow[],
  today: Date,
): AgingBucketResult[] {
  const totals = new Map<AgingBucketKey, AgingBucketResult>(
    AGING_BUCKETS.map((key) => [key, { key, count: 0, remaining: 0 }]),
  );
  for (const row of rows) {
    const key = bucketOf(row, today);
    if (!key) continue;
    const bucket = totals.get(key)!;
    bucket.count += 1;
    bucket.remaining += remainingOf(row);
  }
  return AGING_BUCKETS.map((key) => totals.get(key)!);
}

/** Total unpaid balance across every bucket. */
export function agingOutstanding(
  buckets: readonly AgingBucketResult[],
): number {
  return buckets.reduce((sum, bucket) => sum + bucket.remaining, 0);
}

/**
 * What the delay column says for one invoice.
 *
 * The column used to print a bare dash for three different situations, so
 * "not due yet" and "no due date recorded" looked identical. They are not the
 * same thing to the office: the first needs nothing, the second needs the due
 * date filled in. Payment state is reported separately from lateness, because a
 * settled invoice is not late however old its due date is.
 */
export type InvoiceDelayState =
  | { kind: "settled" }
  | { kind: "no_due_date" }
  | { kind: "late"; days: number }
  | { kind: "due_today" }
  | { kind: "not_due"; daysLeft: number };

export function delayStateOf(
  row: AgingSourceRow,
  today: Date,
): InvoiceDelayState {
  if (remainingOf(row) <= 0) return { kind: "settled" };
  const days = daysOverdue(row.due_date, today);
  if (days === null) return { kind: "no_due_date" };
  if (days > 0) return { kind: "late", days };
  if (days === 0) return { kind: "due_today" };
  return { kind: "not_due", daysLeft: -days };
}

/** Overdue buckets from the oldest inward. */
const OVERDUE_ORDER: readonly AgingBucketKey[] = [
  "d90_plus",
  "d61_90",
  "d31_60",
  "d0_30",
];

/** The overdue bucket that has waited longest, or null when nothing is overdue. */
export function oldestOverdueBucket(
  buckets: readonly AgingBucketResult[],
): AgingBucketKey | null {
  for (const key of OVERDUE_ORDER) {
    const bucket = buckets.find((candidate) => candidate.key === key);
    if (bucket && bucket.count > 0) return key;
  }
  return null;
}

/**
 * Strip order for display: the oldest bucket that actually carries debt leads,
 * so the number that needs action is the first thing read. Everything else
 * keeps the canonical range order, and a strip with nothing overdue is left
 * exactly as it is.
 */
export function orderForDisplay(
  buckets: readonly AgingBucketResult[],
): AgingBucketResult[] {
  const lead = oldestOverdueBucket(buckets);
  if (!lead) return [...buckets];
  return [...buckets].sort((a, b) =>
    a.key === lead ? -1 : b.key === lead ? 1 : 0,
  );
}
