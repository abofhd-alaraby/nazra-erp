import { formatNumber } from '@/lib/format';

/**
 * Arabic counted-noun forms for «فاتورة»: 0 / 1 / 2 / 3-10 / 11+.
 *
 * Shared by the invoices screen and the debt-aging strip so a count always
 * reads as a count ("4 فواتير") instead of a bare digit next to a number.
 */
export function invoiceCountLabel(count: number): string {
  if (count === 0) return 'لا فواتير';
  if (count === 1) return 'فاتورة واحدة';
  if (count === 2) return 'فاتورتين';
  if (count <= 10) return `${formatNumber(count)} فواتير`;
  return `${formatNumber(count)} فاتورة`;
}
