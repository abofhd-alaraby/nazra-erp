/**
 * v5 invoice screen — number and date formatting.
 *
 * The approved v5 mockup (nazra-v5-mockups) prints every number in Latin digits:
 * "8,048.40", "12,400", "2026/12/04". Its own script formats with
 * `toLocaleString('en-US')`. So the screen formats with `en-US` on purpose and
 * must not be switched to `ar-EG` (that renders Arabic-Indic digits).
 */

const moneyFormat = new Intl.NumberFormat('en-US', {
  minimumFractionDigits: 2,
  maximumFractionDigits: 2,
});

const intFormat = new Intl.NumberFormat('en-US', { maximumFractionDigits: 0 });

/** 8048.4 → "8,048.40" */
export function money(value: number | null | undefined): string {
  const n = Number(value);
  return moneyFormat.format(Number.isFinite(n) ? n : 0);
}

/** 12000 → "12,000" ; keeps at most two decimals when the value has them */
export function compactMoney(value: number | null | undefined): string {
  const n = Number(value);
  if (!Number.isFinite(n)) return '0';
  return Number.isInteger(n) ? intFormat.format(n) : money(n);
}

/** ISO date (2026-12-04) → the mockup's 2026/12/04 */
export function dateSlash(iso: string | null | undefined): string {
  if (!iso) return '';
  const head = iso.slice(0, 10);
  return head.replace(/-/g, '/');
}

/** Today as an ISO yyyy-mm-dd date, in the browser's local time */
export function todayIso(): string {
  const d = new Date();
  const pad = (v: number) => String(v).padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}

/** Adds whole days to an ISO date and returns an ISO date */
export function addDaysIso(iso: string, days: number): string {
  const base = new Date(`${iso.slice(0, 10)}T00:00:00`);
  base.setDate(base.getDate() + days);
  const pad = (v: number) => String(v).padStart(2, '0');
  return `${base.getFullYear()}-${pad(base.getMonth() + 1)}-${pad(base.getDate())}`;
}

/** Whole days between two ISO dates (b - a) */
export function daysBetweenIso(fromIso: string, toIso: string): number {
  const a = new Date(`${fromIso.slice(0, 10)}T00:00:00`).getTime();
  const b = new Date(`${toIso.slice(0, 10)}T00:00:00`).getTime();
  return Math.round((b - a) / 86400000);
}

/** Rounds to fils like the rest of the money layer */
export function round2(value: number): number {
  return Math.round(value * 100) / 100;
}
