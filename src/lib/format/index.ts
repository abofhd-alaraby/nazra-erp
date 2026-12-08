/**
 * One formatting entry point for numbers, currency, dates and percentages.
 *
 * Rules (ADR-aligned, and the reason this module exists):
 *  - One locale for the whole app: Arabic UI with Latin digits (accounting parity).
 *  - One rounding rule: Math.round(value * 100) / 100, owned by `@/lib/format/money`.
 *  - One output for screen and print: the PDF path calls the same functions.
 *
 * Anything that formats a number, an amount or a date should call this module
 * instead of `toLocaleString` / `toLocaleDateString` / `new Intl.*` at the call site.
 */

import { EGP_SUFFIX, roundMoney } from '@/lib/format/money';

/** Arabic UI, Latin digits. The `-u-nu-latn` extension is what keeps the digits Latin. */
export const FORMAT_LOCALE = 'ar-EG-u-nu-latn';

/** The product is Egypt-only, so the display currency is fixed. */
export const FORMAT_CURRENCY = 'EGP';

export type DateInput = string | Date | null | undefined;

function toNumber(value: number | string | null | undefined): number {
  if (value === null || value === undefined || value === '') return 0;
  const n = typeof value === 'number' ? value : Number(value);
  return Number.isFinite(n) ? n : 0;
}

function parseDate(value: DateInput): Date | null {
  if (value === null || value === undefined || value === '') return null;
  const d = value instanceof Date ? value : new Date(value);
  return Number.isNaN(d.getTime()) ? null : d;
}

export interface NumberOptions {
  minimumFractionDigits?: number;
  maximumFractionDigits?: number;
}

/** 125450.5 → "125,450.5" (Latin digits, grouped). */
export function formatNumber(
  value: number | string | null | undefined,
  opts: NumberOptions = {},
): string {
  const n = toNumber(value);
  return new Intl.NumberFormat(FORMAT_LOCALE, {
    minimumFractionDigits: opts.minimumFractionDigits ?? 0,
    maximumFractionDigits: opts.maximumFractionDigits ?? 2,
  }).format(n);
}

/** 125450.5 → "125,450.50 ج.م". Pass `withSymbol: false` for a bare amount. */
export function formatCurrency(
  value: number | string | null | undefined,
  opts: { withSymbol?: boolean; digits?: number } = {},
): string {
  const digits = opts.digits ?? 2;
  const rounded = roundMoney(toNumber(value));
  const body = new Intl.NumberFormat(FORMAT_LOCALE, {
    minimumFractionDigits: digits,
    maximumFractionDigits: digits,
  }).format(rounded);
  return opts.withSymbol === false ? body : `${body} ${EGP_SUFFIX}`;
}

/** Table cell: zero (or empty) renders as "-". */
export function formatTableAmount(
  value: number | string | null | undefined,
  opts: { withSymbol?: boolean } = {},
): string {
  if (value === null || value === undefined || value === '') return '-';
  if (roundMoney(toNumber(value)) === 0) return '-';
  return formatCurrency(value, opts);
}

/** KPI card: 1452380.5 → "1.45M ج.م", 850000 → "850K ج.م". */
export function formatCompactCurrency(value: number | string | null | undefined): string {
  const v = roundMoney(toNumber(value));
  const abs = Math.abs(v);
  const sign = v < 0 ? '-' : '';
  const trim = (n: number) => n.toFixed(2).replace(/\.?0+$/, '');
  let body: string;
  if (abs >= 1_000_000_000) body = `${trim(abs / 1_000_000_000)}B`;
  else if (abs >= 1_000_000) body = `${trim(abs / 1_000_000)}M`;
  else if (abs >= 1_000) body = `${trim(abs / 1_000)}K`;
  else body = formatNumber(abs, { maximumFractionDigits: abs % 1 === 0 ? 0 : 2 });
  return `${sign}${body} ${EGP_SUFFIX}`;
}

/** 0.4567 → "45.7%". */
export function formatPercent(
  value: number | string | null | undefined,
  digits = 1,
): string {
  const n = toNumber(value);
  return `${new Intl.NumberFormat(FORMAT_LOCALE, {
    minimumFractionDigits: digits,
    maximumFractionDigits: digits,
  }).format(n * 100)}%`;
}

function pad2(n: number): string {
  return n < 10 ? `0${n}` : String(n);
}

/**
 * dd/MM/yyyy, assembled from parts on purpose: the output must not depend on
 * the host ICU's idea of the locale's field order.
 */
export function formatDate(value: DateInput): string {
  const d = parseDate(value);
  if (!d) return '-';
  return `${pad2(d.getDate())}/${pad2(d.getMonth() + 1)}/${d.getFullYear()}`;
}

/** dd/MM/yyyy HH:mm. */
export function formatDateTime(value: DateInput): string {
  const d = parseDate(value);
  if (!d) return '-';
  return `${formatDate(d)} ${pad2(d.getHours())}:${pad2(d.getMinutes())}`;
}

/** 8 ديسمبر 2026: long Arabic month, Latin digits, same locale as everything else. */
export function formatDateLong(value: DateInput): string {
  const d = parseDate(value);
  if (!d) return '-';
  return new Intl.DateTimeFormat(FORMAT_LOCALE, {
    day: 'numeric',
    month: 'long',
    year: 'numeric',
  }).format(d);
}
