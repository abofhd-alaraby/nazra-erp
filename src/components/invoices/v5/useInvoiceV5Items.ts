/**
 * v5 invoice screen — line and totals state.
 *
 * Holds the line list, keeps each line's list price so item 6 (رجّع سعر القائمة)
 * can restore it, and recomputes the totals the rail and the sticky bar show.
 */
import { useCallback, useMemo, useState } from "react";
import {
  computeTotals,
  lineTotal,
  priceSourceFor,
  type PriceListEntry,
} from "@/lib/invoices/v5/pricing";
import { round2 } from "@/lib/invoices/v5/format";

export interface V5Line {
  key: string;
  productId: string;
  name: string;
  sku: string | null;
  unit: string;
  quantity: number;
  /** stock available in the chosen warehouse, null when unknown */
  available: number | null;
  unitPrice: number;
  discountPercentage: number;
  /** the price the customer's list says; null when the product has no list entry */
  listPrice: number | null;
  listName: string | null;
  /** true when unitPrice differs from listPrice */
  manual: boolean;
}

export interface AddLineInput {
  product: {
    id: string;
    name: string;
    sku: string | null;
    selling_price: number | null;
  };
  unit: string;
  available: number | null;
  entry: PriceListEntry | undefined;
  listName: string | null;
}

let lineSeq = 0;
const nextKey = () => {
  lineSeq += 1;
  return `line-${Date.now()}-${lineSeq}`;
};

export interface UseInvoiceV5ItemsOptions {
  /** نسبة الضريبة ككسر (0.14 = ١٤٪). الافتراضي ٠: مفيش ضريبة. */
  vatRate?: number;
  /** الضريبة بتتحسب بس لما الشركة عندها نسبة محددة. */
  vatEnabled?: boolean;
}

export function useInvoiceV5Items(options: UseInvoiceV5ItemsOptions = {}) {
  const { vatRate = 0, vatEnabled = false } = options;
  const [lines, setLines] = useState<V5Line[]>([]);

  const addLine = useCallback((input: AddLineInput) => {
    const source = priceSourceFor({
      product: input.product,
      entry: input.entry,
      quantity: 1,
      currentPrice: Number(
        input.entry?.price ?? input.product.selling_price ?? 0,
      ),
      listName: input.listName,
    });
    const price = input.entry
      ? source.listPrice
      : Number(input.product.selling_price ?? 0);
    setLines((prev) => [
      ...prev,
      {
        key: nextKey(),
        productId: input.product.id,
        name: input.product.name,
        sku: input.product.sku,
        unit: input.unit,
        quantity: 1,
        available: input.available,
        unitPrice: price,
        discountPercentage: source.listDiscount,
        listPrice: input.entry ? source.listPrice : null,
        listName: input.entry ? source.listName : null,
        manual: false,
      },
    ]);
  }, []);

  const updateLine = useCallback(
    (
      key: string,
      patch: Partial<
        Pick<V5Line, "quantity" | "unitPrice" | "discountPercentage">
      >,
    ) => {
      setLines((prev) =>
        prev.map((line) => {
          if (line.key !== key) return line;
          const next = { ...line, ...patch };
          return {
            ...next,
            unitPrice: round2(Math.max(0, Number(next.unitPrice || 0))),
            quantity: Math.max(0, Number(next.quantity || 0)),
            manual:
              line.listPrice != null
                ? round2(Number(next.unitPrice || 0)) !== round2(line.listPrice)
                : false,
          };
        }),
      );
    },
    [],
  );

  const removeLine = useCallback((key: string) => {
    setLines((prev) => prev.filter((line) => line.key !== key));
  }, []);

  /** item 2: duplicates the last line as-is */
  const repeatLastLine = useCallback(() => {
    setLines((prev) => {
      if (!prev.length) return prev;
      const last = prev[prev.length - 1];
      return [...prev, { ...last, key: nextKey() }];
    });
  }, []);

  /** item 6: put the line back on the list price */
  const resetToPriceList = useCallback((key: string) => {
    setLines((prev) =>
      prev.map((line) =>
        line.key === key && line.listPrice != null
          ? { ...line, unitPrice: line.listPrice, manual: false }
          : line,
      ),
    );
  }, []);

  const resetLines = useCallback(() => setLines([]), []);

  const lineTotals = useMemo(
    () =>
      lines.map((line) =>
        lineTotal(line.quantity, line.unitPrice, line.discountPercentage),
      ),
    [lines],
  );

  const totals = useMemo(
    () =>
      computeTotals({
        lines: lines.map((line) => ({
          quantity: line.quantity,
          unitPrice: line.unitPrice,
          discountPercentage: line.discountPercentage,
        })),
        extraDiscount: 0,
        vatRate,
        vatEnabled,
      }),
    [lines, vatRate, vatEnabled],
  );

  return {
    lines,
    lineTotals,
    totals,
    addLine,
    updateLine,
    removeLine,
    repeatLastLine,
    resetToPriceList,
    resetLines,
  };
}
