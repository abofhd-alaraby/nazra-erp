/**
 * H14 — one definition for the numbers the reports show.
 *
 * Every report reads its documents through this module, so "إجمالي المبيعات"
 * is the same set of rows on every screen. Three rules live here and nowhere
 * else:
 *
 *  1. Which document statuses count. A sale is real once it is approved (or
 *     completed); a draft, a pending approval and a cancelled document are not
 *     sales. A purchase is real once its purchase invoice is posted (or paid).
 *  2. Which date field defines the period. Every report measures the period on
 *     the same field — `created_at`, the instant the document was registered.
 *     `invoices` has no document-date column and `purchase_invoices.invoice_date`
 *     is the supplier's date, so measuring sales on `created_at` and purchases on
 *     `invoice_date` would make one report compare two different things. When a
 *     document-date column lands on `invoices`, this constant changes once and
 *     every report follows.
 *  3. How a balance is read. What a document still owes is
 *     `total_amount - paid_amount`; it is never "the total of the documents
 *     that are not fully paid", which counts a partially paid invoice at its
 *     full value.
 *
 * The figures below are the named numbers the reports show. `basis` is the
 * sentence the screen has to be able to print under the number, so a reader
 * can tell which set of rows produced it.
 */
import type { Database } from "@/integrations/supabase/types";
import { roundMoney } from "@/lib/format";

type SalesStatus = Database["public"]["Enums"]["document_status"];
type PurchaseStatus = Database["public"]["Enums"]["purchase_invoice_status"];

/** Statuses of `invoices` that count as a sale. Mutable on purpose: the query
 *  builder takes a plain array, and nothing here may be reassigned. */
export const SALES_COUNTED_STATUSES: SalesStatus[] = ["approved", "completed"];

/** Statuses of `invoices` that never count. Kept explicit for the query filters. */
export const SALES_EXCLUDED_STATUSES: readonly SalesStatus[] = [
  "draft",
  "pending",
  "cancelled",
];

/** Statuses of `purchase_invoices` that count as a purchase. */
export const PURCHASE_COUNTED_STATUSES: PurchaseStatus[] = ["posted", "paid"];

/** Statuses of `purchase_invoices` that never count. */
export const PURCHASE_EXCLUDED_STATUSES: readonly PurchaseStatus[] = [
  "draft",
  "cancelled",
];

/** The date field that defines a period, for every document type (see rule 2). */
export const PERIOD_FIELD = "created_at" as const;

/** Expenses count once they are approved. */
export const EXPENSE_COUNTED_STATUSES: string[] = ["approved"];

export interface MoneyDocumentRow {
  status?: string | null;
  total_amount?: number | string | null;
  paid_amount?: number | string | null;
}

/** True when the invoice row counts as a sale. */
export function countsAsSale(row: MoneyDocumentRow): boolean {
  return (
    typeof row.status === "string" &&
    (SALES_COUNTED_STATUSES as readonly string[]).includes(row.status)
  );
}

/** True when the expense row counts as an expense. */
export function countsAsExpense(row: { status?: string | null }): boolean {
  return (
    typeof row.status === "string" &&
    EXPENSE_COUNTED_STATUSES.includes(row.status)
  );
}

/** True when the purchase-invoice row counts as a purchase. */
export function countsAsPurchase(row: MoneyDocumentRow): boolean {
  return (
    typeof row.status === "string" &&
    (PURCHASE_COUNTED_STATUSES as readonly string[]).includes(row.status)
  );
}

/** What the document still owes: total minus what was actually paid on it. */
export function remainingOn(row: MoneyDocumentRow): number {
  return roundMoney(
    Number(row.total_amount ?? 0) - Number(row.paid_amount ?? 0),
  );
}

/** Sum of money rows, rounded once at the end with the same rule the screen uses. */
export function sumMoney(
  rows: readonly MoneyDocumentRow[],
  pick: (row: MoneyDocumentRow) => number,
): number {
  return roundMoney(rows.reduce((total, row) => total + pick(row), 0));
}

/** Sum of the totals of the rows that count as sales. */
export function sumSales(rows: readonly MoneyDocumentRow[]): number {
  return sumMoney(rows.filter(countsAsSale), (row) =>
    Number(row.total_amount ?? 0),
  );
}

/** Sum of the paid amounts of the rows that count as sales. */
export function sumCollected(rows: readonly MoneyDocumentRow[]): number {
  return sumMoney(rows.filter(countsAsSale), (row) =>
    Number(row.paid_amount ?? 0),
  );
}

/** What is still owed on the rows that count as sales. */
export function sumOutstanding(rows: readonly MoneyDocumentRow[]): number {
  return sumMoney(rows.filter(countsAsSale), remainingOn);
}

/** 00:00 of the given local day, as the instant Postgres compares against. */
export function startOfDayIso(day: Date): string {
  const start = new Date(day);
  start.setHours(0, 0, 0, 0);
  return start.toISOString();
}

/** 00:00 of the day after the given local day — the exclusive end of a period. */
export function startOfNextDayIso(day: Date): string {
  const start = new Date(day);
  start.setHours(0, 0, 0, 0);
  start.setDate(start.getDate() + 1);
  return start.toISOString();
}

/** `yyyy-mm-dd` of the given local day, for date columns compared as plain dates. */
export function localDateOnly(day: Date): string {
  const start = new Date(day);
  start.setHours(0, 0, 0, 0);
  const month = String(start.getMonth() + 1).padStart(2, "0");
  const date = String(start.getDate()).padStart(2, "0");
  return `${start.getFullYear()}-${month}-${date}`;
}

export type FigureBasis = "documents" | "ledger";

export interface FigureDefinition {
  /** Stable id used by tests and by the basis line. */
  id: string;
  /** Arabic label shown on the card. */
  label: string;
  /** Which book the number comes from. */
  basis: FigureBasis;
  /** The sentence printed under the number. */
  basisNote: string;
}

/**
 * The named figures. A card and the report it links to must both read the
 * figure's definition, so they can never disagree.
 */
export const FIGURES: Readonly<Record<string, FigureDefinition>> =
  Object.freeze({
    salesTotal: {
      id: "salesTotal",
      label: "إجمالي المبيعات",
      basis: "documents",
      basisNote:
        "فواتير معتمدة ومكتملة فقط، بتاريخ إنشاء الفاتورة، بلا مرتجعات.",
    },
    salesCollected: {
      id: "salesCollected",
      label: "المبالغ المحصلة",
      basis: "documents",
      basisNote: "المدفوع فعليًا على الفواتير المعتمدة والمكتملة.",
    },
    salesOutstanding: {
      id: "salesOutstanding",
      label: "المبالغ المستحقة",
      basis: "documents",
      basisNote:
        "المتبقي على كل فاتورة (الإجمالي ناقص المدفوع)، وليس إجمالي الفواتير غير المسددة.",
    },
    purchasesTotal: {
      id: "purchasesTotal",
      label: "إجمالي المشتريات",
      basis: "documents",
      basisNote:
        "فواتير مشتريات مرحّلة أو مدفوعة، بتاريخ إنشاء فاتورة المشتريات.",
    },
    receivablesLedger: {
      id: "receivablesLedger",
      label: "ذمم العملاء (الدفتر)",
      basis: "ledger",
      basisNote:
        "أرصدة القيود المرحّلة على حسابات العملاء — يقابلها رقم المستندات ولا يستبدلها.",
    },
  });
