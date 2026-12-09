/**
 * The single formatting module for Nazra: numbers, dates and money.
 *
 * One locale, everywhere — screen, print and PDF: {@link LOCALE}
 * (`ar-EG` with Latin digits and Latin separators). It renders
 * "1,234,567.89", "09/12/2026", "9 ديسمبر 2026" and "02:30 م".
 * Eastern-Arabic digits are never produced.
 *
 * Rules this module owns:
 *  - Money is EGP with two decimals and the "ج.م" suffix (PRB-NAZRA-002 §9).
 *  - Rounding is Math.round(v * 100) / 100, applied before display.
 *  - A table cell shows zero as "-".
 *  - KPI cards use the compact form 1.45M / 850K.
 *  - Bidi control marks that Intl adds to date strings are stripped, so a
 *    formatted date can be embedded in a template or an HTML document
 *    without invisible characters.
 *
 * Call sites must not use `toLocaleString()` directly and must not write the
 * currency text by hand: use these helpers.
 */

export const LOCALE = "ar-EG-u-nu-latn";

/** Currency suffix used everywhere money is displayed. */
export const CURRENCY_SUFFIX = "ج.م";

const BIDI_MARKS = /[\u200e\u200f\u061c]/g;

const numberFormatters = new Map<string, Intl.NumberFormat>();
const dateFormatters = new Map<string, Intl.DateTimeFormat>();

function numberFormatter(options?: Intl.NumberFormatOptions): Intl.NumberFormat {
  const key = options ? JSON.stringify(options) : "";
  let formatter = numberFormatters.get(key);
  if (!formatter) {
    formatter = new Intl.NumberFormat(LOCALE, options);
    numberFormatters.set(key, formatter);
  }
  return formatter;
}

function dateFormatter(options: Intl.DateTimeFormatOptions): Intl.DateTimeFormat {
  const key = JSON.stringify(options);
  let formatter = dateFormatters.get(key);
  if (!formatter) {
    formatter = new Intl.DateTimeFormat(LOCALE, options);
    dateFormatters.set(key, formatter);
  }
  return formatter;
}

function toFinite(value: number | string | null | undefined): number {
  const n = Number(value);
  return Number.isFinite(n) ? n : 0;
}

function toDate(value: Date | string | number | null | undefined): Date | null {
  if (value === null || value === undefined || value === "") return null;
  const date = value instanceof Date ? value : new Date(value);
  return Number.isNaN(date.getTime()) ? null : date;
}

/**
 * 1234567.891 → "1,234,567.891". Default fraction digits match the platform
 * default (0–3), so plain counts keep printing as plain counts.
 */
export function formatNumber(
  value: number | string | null | undefined,
  options?: Intl.NumberFormatOptions,
): string {
  return numberFormatter(options).format(toFinite(value)).replace(BIDI_MARKS, "");
}

/** 125450.5 → "125,450.50 ج.م"; -1500 → "-1,500.00 ج.م". */
export function formatMoney(
  value: number | string | null | undefined,
  options: { withSuffix?: boolean } = {},
): string {
  const amount = roundMoney(value);
  // Sign is written by hand: Intl renders some locales with U+2212, and the
  // accounting rule is a plain minus sign.
  const text = numberFormatter({
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  }).format(Math.abs(amount)).replace(BIDI_MARKS, "");
  const signed = amount < 0 ? `-${text}` : text;
  return options.withSuffix === false ? signed : `${signed} ${CURRENCY_SUFFIX}`;
}

/** Table cell: zero (or empty) renders as "-". */
export function formatTableAmount(
  value: number | string | null | undefined,
  options: { withSuffix?: boolean } = {},
): string {
  if (value === null || value === undefined) return "-";
  const n = roundMoney(value);
  if (n === 0) return "-";
  return formatMoney(n, options);
}

/** KPI card: 1452380.5 → "1.45M ج.م", 850000 → "850K ج.م". */
export function formatCompactMoney(value: number | string | null | undefined): string {
  const v = roundMoney(value);
  const abs = Math.abs(v);
  const sign = v < 0 ? "-" : "";
  const trim = (n: number) => n.toFixed(2).replace(/\.?0+$/, "");
  let body: string;
  if (abs >= 1_000_000_000) body = `${trim(abs / 1_000_000_000)}B`;
  else if (abs >= 1_000_000) body = `${trim(abs / 1_000_000)}M`;
  else if (abs >= 1_000) body = `${trim(abs / 1_000)}K`;
  else {
    // Byte-for-byte parity with the legacy implementation: whole values print
    // with no decimals, fractional values print with exactly two.
    const digits = abs % 1 === 0 ? 0 : 2;
    body = formatNumber(abs, { minimumFractionDigits: digits, maximumFractionDigits: digits });
  }
  return `${sign}${body} ${CURRENCY_SUFFIX}`;
}

/** Rounding rule for money: Math.round(v * 100) / 100. */
export function roundMoney(value: number | string | null | undefined): number {
  return Math.round(toFinite(value) * 100) / 100;
}

/** 0.1234 → "12.3%" (takes a ratio, not percent units). */
export function formatPercent(
  ratio: number | string | null | undefined,
  fractionDigits = 1,
): string {
  return numberFormatter({
    style: "percent",
    minimumFractionDigits: fractionDigits,
    maximumFractionDigits: fractionDigits,
  })
    .format(toFinite(ratio))
    .replace(BIDI_MARKS, "");
}

/** 2026-12-09 → "09/12/2026" (day/month/year, Latin digits). */
export function formatDate(
  value: Date | string | number | null | undefined,
  options?: Intl.DateTimeFormatOptions,
): string {
  const date = toDate(value);
  if (!date) return "-";
  return dateFormatter(options ?? { year: "numeric", month: "2-digit", day: "2-digit" })
    .format(date)
    .replace(BIDI_MARKS, "");
}

/** 2026-12-09 → "9 ديسمبر 2026". */
export function formatLongDate(value: Date | string | number | null | undefined): string {
  return formatDate(value, { year: "numeric", month: "long", day: "numeric" });
}

/** 2026-12-09 14:30 → "09/12/2026، 02:30 م". */
export function formatDateTime(
  value: Date | string | number | null | undefined,
  options?: Intl.DateTimeFormatOptions,
): string {
  return formatDate(value, {
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    ...options,
  });
}

/** 14:30 → "02:30 م". */
export function formatTime(value: Date | string | number | null | undefined): string {
  return formatDate(value, { hour: "2-digit", minute: "2-digit" });
}
