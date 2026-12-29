/**
 * Legacy entry point for the EGP money rules (PRB-NAZRA-002 §9).
 *
 * The implementation lives in `src/lib/format/index.ts` — the single
 * formatting module for numbers, dates and money. These wrappers stay so
 * existing imports keep working; new code should import from `@/lib/format`.
 */
import {
  CURRENCY_SUFFIX,
  formatCompactMoney,
  formatMoney,
  formatTableAmount as formatTableAmountBase,
  roundMoney,
} from "./index";

export const EGP_SUFFIX = CURRENCY_SUFFIX;

/** 125450.5 → "125,450.50 ج.م"; -1500 → "-1,500.00 ج.م" */
export function formatEGP(
  value: number | string | null | undefined,
  opts: { withSymbol?: boolean; plain?: boolean } = {},
): string {
  return formatMoney(value, { withSuffix: opts.withSymbol, plain: opts.plain });
}

/** Table cell: zero (or empty) renders as "-". */
export function formatTableAmount(
  value: number | string | null | undefined,
  opts: { withSymbol?: boolean; trimZeros?: boolean; plain?: boolean } = {},
): string {
  return formatTableAmountBase(value, {
    withSuffix: opts.withSymbol,
    trimZeros: opts.trimZeros,
    plain: opts.plain,
  });
}

/** KPI card: 1452380.5 → "1.45M ج.م", 850000 → "850K ج.م". */
export function formatCompactEGP(
  value: number | string | null | undefined,
): string {
  return formatCompactMoney(value);
}

export { roundMoney };
