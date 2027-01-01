import { describe, it, expect } from "vitest";
import {
  CURRENCY_SUFFIX,
  LOCALE,
  MONEY_JOINER,
  formatCompactMoney,
  formatCompactNumber,
  formatDate,
  formatDateTime,
  formatDateTimeWithSeconds,
  formatLongDate,
  formatMoney,
  formatNumber,
  formatPercent,
  formatTableAmount,
  formatTime,
  formatTimeWithSeconds,
} from "./index";

describe("format module — one locale for numbers, dates and money", () => {
  it("uses one locale with Latin digits and Latin separators", () => {
    expect(LOCALE).toBe("ar-EG-u-nu-latn");
    expect(CURRENCY_SUFFIX).toBe("ج.م");
    expect(formatNumber(1234567.891)).toBe("1,234,567.891");
    expect(formatNumber(1234.5, { maximumFractionDigits: 0 })).toBe("1,235");
  });

  it("formats money with two decimals and the currency suffix", () => {
    expect(formatMoney(125450.5)).toBe("125,450.50 ج.م");
    expect(formatMoney(-1500)).toBe("-1,500.00 ج.م");
    expect(formatMoney(10.005, { withSuffix: false })).toBe("10.01");
  });

  it("adds through the same module and prints the same way", () => {
    const sum = 1250.5 + 749.5;
    expect(formatMoney(sum)).toBe("2,000.00 ج.م");
    expect(formatNumber(sum)).toBe("2,000");
  });

  it("renders dates day-first with Latin digits and no bidi marks", () => {
    expect(formatDate("2026-12-09T14:30:00")).toBe("09/12/2026");
    expect(formatLongDate("2026-12-09T14:30:00")).toBe("9 ديسمبر 2026");
    expect(formatDateTime("2026-12-09T14:30:00")).toBe("09/12/2026، 02:30 م");
    expect(formatTime("2026-12-09T14:30:00")).toBe("02:30 م");
    expect(formatDate("2026-12-09")).not.toMatch(/[\u200e\u200f]/);
  });

  it("keeps seconds on immutable records", () => {
    expect(formatDateTimeWithSeconds("2026-12-09T14:30:05")).toBe(
      "09/12/2026، 02:30:05 م",
    );
    expect(formatTimeWithSeconds("2026-12-09T14:30:05")).toBe("02:30:05 م");
    expect(formatDateTime("2026-12-09T14:30:05")).toBe("09/12/2026، 02:30 م");
  });

  it("never prints 1000K", () => {
    expect(formatCompactNumber(999499)).toBe("999.5K");
    expect(formatCompactNumber(999500)).toBe("1M");
    expect(formatCompactNumber(999999)).toBe("1M");
    expect(formatCompactNumber(999500000)).toBe("1B");
    expect(formatCompactNumber(1450000)).toBe("1.45M");
  });

  it("keeps the table and KPI conventions", () => {
    expect(formatTableAmount(0)).toBe("-");
    expect(formatTableAmount(null)).toBe("-");
    expect(formatTableAmount(-20)).toBe("-20.00 ج.م");
    expect(formatCompactMoney(1452380.5)).toBe("1.45M ج.م");
    expect(formatCompactMoney(850000)).toBe("850K ج.م");
  });

  it("formats percentages from a ratio", () => {
    expect(formatPercent(0.1234)).toBe("12.3%");
    expect(formatPercent(1, 0)).toBe("100%");
  });

  it("never throws on empty input", () => {
    expect(formatMoney(null)).toBe("0.00 ج.م");
    expect(formatNumber(undefined)).toBe("0");
    expect(formatDate(null)).toBe("-");
  });
});

describe("money joiner: display uses U+00A0, exports pass plain", () => {
  it("display keeps the amount and suffix on one line", () => {
    expect(formatMoney(1234.5)).toContain(MONEY_JOINER);
    expect(MONEY_JOINER).toBe("\u00A0");
  });

  it("plain: true emits no U+00A0", () => {
    const out = formatMoney(1234.5, { plain: true });
    expect(out).not.toContain("\u00A0");
    expect(out).toBe("1,234.50 ج.م");
  });

  it("a plain total parses back to the number", () => {
    const out = formatMoney(9876.54, { plain: true, withSuffix: false });
    expect(Number(out.replace(/,/g, ""))).toBe(9876.54);
  });
});
