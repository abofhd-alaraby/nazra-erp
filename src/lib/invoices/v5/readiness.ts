/**
 * v5 invoice screen — the "جاهزية الفاتورة" checklist.
 *
 * The mockup lists five checks: customer chosen, at least one line, due date,
 * quantity above what is available (warning only), and seller/branch data.
 * Each row can be clicked to jump to the field it talks about, so every check
 * carries the id of the element it points at.
 */
import { money } from './format';

export type ReadyState = 'ok' | 'warn' | 'miss';

export interface ReadyCheck {
  id: 'customer' | 'items' | 'due' | 'stock' | 'seller';
  label: string;
  state: ReadyState;
  /** the short value shown at the end of the row */
  marker?: string;
  /** id of the element the row scrolls to */
  target: string;
}

export interface ReadinessInput {
  customerName: string | null;
  customerCode: string | null;
  lineCount: number;
  dueDate: string | null;
  dueDateLabel: string;
  overStockLines: Array<{ name: string; available: number; quantity: number }>;
  warehouseName: string | null;
  salesRepName: string | null;
  /** false when invoices.warehouse_id does not exist yet: the value cannot be saved, so it must not block */
  warehousePersistable?: boolean;
  /** false when invoices.sales_rep_id does not exist yet */
  salesRepPersistable?: boolean;
}

export function buildReadiness(input: ReadinessInput): ReadyCheck[] {
  const stockLabel = input.overStockLines.length
    ? input.overStockLines.map((line) => line.name).slice(0, 2).join('، ')
    : undefined;

  // A seller datum that the database cannot store yet cannot block issuing:
  // the field is shown as not-available and the invoice goes out with the
  // default, so the row reads as a warning instead of a missing requirement.
  const sellerPending = input.warehousePersistable === false || input.salesRepPersistable === false;
  const sellerMissing =
    (input.warehousePersistable !== false && !input.warehouseName) ||
    (input.salesRepPersistable !== false && !input.salesRepName);

  return [
    {
      id: 'customer',
      label: input.customerName ? 'العميل محدد' : 'العميل غير محدد',
      state: input.customerName ? 'ok' : 'miss',
      marker: input.customerCode ?? undefined,
      target: 'nzv5-customer',
    },
    {
      id: 'items',
      label: input.lineCount > 0 ? `${input.lineCount} أصناف على الأقل` : 'أضف صنفًا واحدًا على الأقل',
      state: input.lineCount > 0 ? 'ok' : 'miss',
      marker: input.lineCount > 0 ? String(input.lineCount) : undefined,
      target: 'nzv5-items',
    },
    {
      id: 'due',
      label: input.dueDate ? 'تاريخ الاستحقاق' : 'تاريخ الاستحقاق مطلوب',
      state: input.dueDate ? 'ok' : 'miss',
      marker: input.dueDate ? input.dueDateLabel : undefined,
      target: 'nzv5-due',
    },
    {
      id: 'stock',
      label: input.overStockLines.length
        ? 'كمية أكبر من المتاح — تنبيه فقط'
        : 'الكميات داخل المتاح',
      state: input.overStockLines.length ? 'warn' : 'ok',
      marker: stockLabel,
      target: 'nzv5-items',
    },
    {
      id: 'seller',
      label: 'بيانات البائع والفرع',
      state: sellerMissing ? 'miss' : sellerPending ? 'warn' : 'ok',
      marker: sellerPending
        ? 'الافتراضي — العمود لسه مش موجود'
        : input.salesRepName ?? input.warehouseName ?? undefined,
      target: 'nzv5-warehouse',
    },
  ];
}

export function isInvoiceReady(checks: ReadyCheck[]): boolean {
  return checks.every((check) => check.state !== 'miss');
}

/** "هيُخصم من المخزون 3 أصناف · كمية أكبر من المتاح لصنف واحد" */
export function stockNote(input: {
  lineCount: number;
  overStockCount: number;
  warehouseName: string | null;
}): string {
  if (!input.lineCount) return 'لا أصناف بعد — المخزون مش هيتحرك';
  const lines = `هيُخصم من المخزون ${input.lineCount} ${input.lineCount === 1 ? 'صنف' : 'أصناف'}`;
  const over = input.overStockCount
    ? ` · كمية أكبر من المتاح ل${input.overStockCount === 1 ? 'صنف واحد' : `${input.overStockCount} أصناف`}`
    : '';
  const store = input.warehouseName ? ` · ${input.warehouseName}` : '';
  return `${lines}${over}${store}`;
}

/** short helper for the customer card: "12,400 ← 20,448" */
export function balancePair(before: number, after: number): string {
  return `${money(before)} ← ${money(after)}`;
}
