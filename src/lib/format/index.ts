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

/**
 * The space between an amount and its currency suffix in display output.
 * A no-break space (U+00A0) keeps "1,234.50" and "ج.م" on one line, so a total
 * never wraps in the middle of an amount on a narrow card.
 *
 * Display only. U+00A0 breaks CSV and Excel columns, and parseFloat over a
 * rendered amount returns NaN at the first one. Any path that reads, exports
 * or copies a number passes `plain: true`, which uses a normal space.
 */
export const MONEY_JOINER = "\u00A0";

/**
 * Display symbols for the ISO currencies a document may carry. The default is
 * EGP; a document with its own `currency` renders that symbol instead, so the
 * screen and the printed PDF say the same thing.
 */
export const CURRENCY_SYMBOLS: Readonly<Record<string, string>> = Object.freeze(
  {
    EGP: CURRENCY_SUFFIX,
  },
);

/** Minor-unit exponent per currency, matching the domain Currency value object. */
const CURRENCY_EXPONENT: Readonly<Record<string, number>> = Object.freeze({
  EGP: 2,
  USD: 2,
  EUR: 2,
  SAR: 2,
  AED: 2,
  QAR: 2,
  KWD: 3,
  BHD: 3,
  JOD: 3,
  OMR: 3,
  JPY: 0,
});

function normaliseCurrency(currency?: string | null): string {
  const code = (currency ?? "").trim().toUpperCase();
  // No currency at all means the app default; a currency we do not have a
  // symbol for keeps its ISO code rather than silently becoming EGP.
  return code || "EGP";
}

/**
 * "EGP" → "ج.م". Any other currency prints its ISO code, which is what the
 * printed documents already carried (the tests pin "1,345.50 SAR"), so screen
 * and print stay identical without inventing a symbol for a currency nobody
 * specified.
 */
export function currencySymbol(currency?: string | null): string {
  const code = normaliseCurrency(currency);
  return CURRENCY_SYMBOLS[code] ?? code;
}

/** 2 for EGP/USD/SAR…, 3 for KWD/BHD/JOD/OMR, 0 for JPY. */
export function currencyExponent(currency?: string | null): number {
  return CURRENCY_EXPONENT[normaliseCurrency(currency)] ?? 2;
}

/**
 * The app-wide display currency. Set once at boot by `CurrencyProvider` from
 * `company_settings.currency`, so the 241 existing `formatMoney(value)` call
 * sites render the company's currency without threading a prop through the
 * tree. Unset (or unreadable settings) means EGP.
 */
let activeCurrency: string | undefined;

export function setDisplayCurrency(currency?: string | null): void {
  activeCurrency = currency ? normaliseCurrency(currency) : undefined;
}

export function displayCurrency(): string {
  return activeCurrency ?? "EGP";
}

const BIDI_MARKS = /[\u200e\u200f\u061c]/g;

const numberFormatters = new Map<string, Intl.NumberFormat>();
const dateFormatters = new Map<string, Intl.DateTimeFormat>();

function numberFormatter(
  options?: Intl.NumberFormatOptions,
): Intl.NumberFormat {
  const key = options ? JSON.stringify(options) : "";
  let formatter = numberFormatters.get(key);
  if (!formatter) {
    formatter = new Intl.NumberFormat(LOCALE, options);
    numberFormatters.set(key, formatter);
  }
  return formatter;
}

function dateFormatter(
  options: Intl.DateTimeFormatOptions,
): Intl.DateTimeFormat {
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
  return numberFormatter(options)
    .format(toFinite(value))
    .replace(BIDI_MARKS, "");
}

/** 125450.5 → "125,450.50 ج.م"; -1500 → "-1,500.00 ج.م". */
export function formatMoney(
  value: number | string | null | undefined,
  options: {
    withSuffix?: boolean;
    currency?: string | null;
    trimZeros?: boolean;
    /** Machine-readable output: MONEY_JOINER becomes a normal space. */
    plain?: boolean;
  } = {},
): string {
  const amount = roundMoney(value);
  const code = options.currency ?? activeCurrency;
  const digits = currencyExponent(code);
  // trimZeros drops a trailing ".00" for lists where the piasters are almost
  // always zero, and keeps real piasters (1,250.50 stays 1,250.50) — the value
  // is never rounded away.
  // Sign is written by hand: Intl renders some locales with U+2212, and the
  // accounting rule is a plain minus sign.
  const text = numberFormatter({
    minimumFractionDigits: options.trimZeros ? 0 : digits,
    maximumFractionDigits: digits,
  })
    .format(Math.abs(amount))
    .replace(BIDI_MARKS, "");
  const signed = amount < 0 ? `-${text}` : text;
  if (options.withSuffix === false) return signed;
  return `${signed}${options.plain ? " " : MONEY_JOINER}${currencySymbol(code)}`;
}

/** Table cell: zero (or empty) renders as "-". */
export function formatTableAmount(
  value: number | string | null | undefined,
  options: {
    withSuffix?: boolean;
    currency?: string | null;
    trimZeros?: boolean;
    plain?: boolean;
  } = {},
): string {
  if (value === null || value === undefined) return "-";
  const n = roundMoney(value);
  if (n === 0) return "-";
  return formatMoney(n, options);
}

/** KPI card: 1452380.5 → "1.45M ج.م", 850000 → "850K ج.م". */
export function formatCompactMoney(
  value: number | string | null | undefined,
  options: { currency?: string | null; plain?: boolean } = {},
): string {
  return `${formatCompactNumber(value)}${options.plain ? " " : MONEY_JOINER}${currencySymbol(options.currency ?? activeCurrency)}`;
}

/**
 * Compact magnitude with no currency: 1452380.5 → "1.45M", 850000 → "850K".
 * Intl's own compact notation renders Arabic words ("1.5 مليون"), so the
 * magnitude is written here to keep charts and KPI cards byte-identical.
 */
export function formatCompactNumber(
  value: number | string | null | undefined,
): string {
  const v = roundMoney(value);
  const abs = Math.abs(v);
  const sign = v < 0 ? "-" : "";
  const trim = (n: number) => n.toFixed(2).replace(/\.?0+$/, "");
  let body: string;
  // 999,500 and up rounds to the next unit: 999,999 prints "1M", never "1000K".
  if (abs >= 999_500_000) body = `${trim(abs / 1_000_000_000)}B`;
  else if (abs >= 999_500) body = `${trim(abs / 1_000_000)}M`;
  else if (abs >= 1_000) body = `${trim(abs / 1_000)}K`;
  else {
    // Byte-for-byte parity with the legacy implementation: whole values print
    // with no decimals, fractional values print with exactly two.
    const digits = abs % 1 === 0 ? 0 : 2;
    body = formatNumber(abs, {
      minimumFractionDigits: digits,
      maximumFractionDigits: digits,
    });
  }
  return `${sign}${body}`;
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
  return dateFormatter(
    options ?? { year: "numeric", month: "2-digit", day: "2-digit" },
  )
    .format(date)
    .replace(BIDI_MARKS, "");
}

/** 2026-12-09 → "9 ديسمبر 2026". */
export function formatLongDate(
  value: Date | string | number | null | undefined,
): string {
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
export function formatTime(
  value: Date | string | number | null | undefined,
): string {
  return formatDate(value, { hour: "2-digit", minute: "2-digit" });
}

/**
 * 2026-12-09 14:30:05 → "09/12/2026، 02:30:05 م". Seconds belong on immutable
 * records: audit trails, posting timestamps, activity feeds, and the "printed
 * at" stamp on a document that leaves the app.
 */
export function formatDateTimeWithSeconds(
  value: Date | string | number | null | undefined,
  options?: Intl.DateTimeFormatOptions,
): string {
  return formatDate(value, {
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
    ...options,
  });
}

/** 14:30:05 → "02:30:05 م". */
export function formatTimeWithSeconds(
  value: Date | string | number | null | undefined,
): string {
  return formatDate(value, {
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
  });
}

/** 2026-12-09 14:30 → "9 ديسمبر 2026، 02:30 م". For audit and login logs. */
export function formatDateTimeLong(
  value: Date | string | number | null | undefined,
): string {
  return formatDate(value, {
    year: "numeric",
    month: "long",
    day: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  });
}

/* ---------------------------------------------------------------------------
 * Names kept from main's format module.
 *
 * main grew its own `src/lib/format` while this branch was building the v5
 * screen, and both files were added independently, so the merge is add/add.
 * The branch's module is the richer one (currency-aware, trimmable, cached
 * formatters), so it stays; these aliases keep every call site that main's
 * work introduced compiling and printing the same text it printed before.
 * ------------------------------------------------------------------------- */

export const FORMAT_LOCALE = LOCALE;
export const FORMAT_CURRENCY = "EGP";
export type DateInput = string | Date | null | undefined;
export type NumberOptions = Intl.NumberFormatOptions;

/** main's name for a money string: 125450.5 → "125,450.50 ج.م". */
export function formatCurrency(
  value: number | string | null | undefined,
  options: { withSymbol?: boolean; digits?: number; plain?: boolean } = {},
): string {
  if (
    options.digits === undefined ||
    options.digits === currencyExponent(activeCurrency)
  ) {
    return formatMoney(value, {
      withSuffix: options.withSymbol !== false,
      plain: options.plain,
    });
  }
  // A non-default digit count: same rounding rule, explicit fraction digits.
  const amount = roundMoney(value);
  const text = numberFormatter({
    minimumFractionDigits: options.digits,
    maximumFractionDigits: options.digits,
  })
    .format(Math.abs(amount))
    .replace(BIDI_MARKS, "");
  const signed = amount < 0 ? `-${text}` : text;
  if (options.withSymbol === false) return signed;
  return `${signed}${options.plain ? " " : MONEY_JOINER}${currencySymbol(activeCurrency)}`;
}

/** main's name for the compact KPI amount. */
export function formatCompactCurrency(
  value: number | string | null | undefined,
  options: { currency?: string | null; plain?: boolean } = {},
): string {
  return formatCompactMoney(value, options);
}

/** main's name for the long Arabic date: 8 ديسمبر 2026. */
export function formatDateLong(
  value: Date | string | number | null | undefined,
): string {
  return formatLongDate(value);
}
