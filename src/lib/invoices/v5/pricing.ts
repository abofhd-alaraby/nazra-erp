/**
 * v5 invoice screen — price resolution.
 *
 * Two approved items depend on this:
 *  - item 3: the line shows which price list the price came from;
 *  - item 6: a price edited by hand can be put back to the list price.
 *
 * The list price is the customer's price list entry for the product when one
 * exists, otherwise the product's own selling price. "Manual" is not stored in
 * the line; it is the fact that the current price differs from the list price.
 */
import { round2 } from "./format";

export interface PriceListEntry {
  product_id: string;
  price: number;
  discount_percentage: number | null;
  min_quantity: number | null;
}

export interface PriceSource {
  /** the price the list says this customer pays */
  listPrice: number;
  /** the discount the list carries for this entry, in percent */
  listDiscount: number;
  /** the price list name to show on the line, null when the product falls back to its own price */
  listName: string | null;
  /** true when the current price was typed by hand over the list price */
  manual: boolean;
}

export function resolveListPrice(
  product: { id: string; selling_price: number | null },
  entry: PriceListEntry | undefined,
  quantity: number,
): { price: number; discount: number } {
  if (!entry) {
    return { price: Number(product.selling_price ?? 0), discount: 0 };
  }
  // min_quantity on a list entry means the price applies from that quantity up
  if (entry.min_quantity != null && quantity < entry.min_quantity) {
    return { price: Number(product.selling_price ?? 0), discount: 0 };
  }
  return {
    price: Number(entry.price ?? 0),
    discount: Number(entry.discount_percentage ?? 0),
  };
}

export function priceSourceFor(input: {
  product: { id: string; selling_price: number | null };
  entry: PriceListEntry | undefined;
  quantity: number;
  currentPrice: number;
  listName: string | null;
}): PriceSource {
  const { price, discount } = resolveListPrice(
    input.product,
    input.entry,
    input.quantity,
  );
  return {
    listPrice: round2(price),
    listDiscount: discount,
    listName: input.entry ? input.listName : null,
    manual: round2(input.currentPrice) !== round2(price),
  };
}

/** qty × price − line discount, rounded like the money layer */
export function lineTotal(
  quantity: number,
  unitPrice: number,
  discountPercentage: number,
): number {
  const gross = Number(quantity || 0) * Number(unitPrice || 0);
  const discount = gross * (Number(discountPercentage || 0) / 100);
  return round2(gross - discount);
}

export interface InvoiceTotalsInput {
  lines: Array<{
    quantity: number;
    unitPrice: number;
    discountPercentage: number;
  }>;
  extraDiscount: number;
  vatRate: number;
  vatEnabled: boolean;
  paidAmount?: number;
}

export interface InvoiceTotals {
  subtotal: number;
  itemsDiscount: number;
  net: number;
  tax: number;
  total: number;
  paid: number;
  remaining: number;
}

export function computeTotals(input: InvoiceTotalsInput): InvoiceTotals {
  const gross = input.lines.reduce(
    (sum, line) =>
      sum + Number(line.quantity || 0) * Number(line.unitPrice || 0),
    0,
  );
  const lineTotals = input.lines.reduce(
    (sum, line) =>
      sum + lineTotal(line.quantity, line.unitPrice, line.discountPercentage),
    0,
  );
  const subtotal = round2(gross);
  const itemsDiscount = round2(gross - lineTotals);
  const net = round2(
    Math.max(0, lineTotals - Number(input.extraDiscount || 0)),
  );
  const tax = input.vatEnabled ? round2(net * input.vatRate) : 0;
  const total = round2(net + tax);
  const paid = round2(Number(input.paidAmount || 0));
  return {
    subtotal,
    itemsDiscount,
    net,
    tax,
    total,
    paid,
    remaining: round2(total - paid),
  };
}
