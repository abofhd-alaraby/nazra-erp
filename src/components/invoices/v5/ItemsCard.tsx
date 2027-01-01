/**
 * v5 invoice screen — card 2 «الأصناف».
 *
 * Item 2 (كرّر آخر سطر), item 3 (اسم قائمة الأسعار على عمود السعر) and item 6
 * (رجّع سعر القائمة) all live here, plus the keyboard hints and the row-level
 * warning when a quantity is above what the warehouse has.
 */
import { useMemo, useRef, useState } from "react";
import {
  Search,
  Plus,
  Trash2,
  Copy,
  FileText,
  Box,
  Undo2,
  AlertTriangle,
  Check,
} from "lucide-react";
import { money } from "@/lib/invoices/v5/format";
import type { V5Line } from "./useInvoiceV5Items";
import type { InvoiceProductOption } from "@/application/queries/invoiceV5";

export interface ItemsCardProps {
  lines: V5Line[];
  lineTotals: number[];
  products: InvoiceProductOption[];
  priceListName: string | null;
  onAdd: (productId: string) => void;
  onUpdate: (
    key: string,
    patch: Partial<
      Pick<V5Line, "quantity" | "unitPrice" | "discountPercentage">
    >,
  ) => void;
  onRemove: (key: string) => void;
  onRepeatLast: () => void;
  onResetPrice: (key: string) => void;
}

export function ItemsCard(props: ItemsCardProps) {
  const {
    lines,
    lineTotals,
    products,
    priceListName,
    onAdd,
    onUpdate,
    onRemove,
    onRepeatLast,
    onResetPrice,
  } = props;
  const [query, setQuery] = useState("");
  const [open, setOpen] = useState(false);
  const searchRef = useRef<HTMLInputElement>(null);

  const matches = useMemo(() => {
    const term = query.trim();
    if (!term) return [];
    return products
      .filter(
        (product) =>
          product.name.includes(term) ||
          (product.sku ?? "").toLowerCase().includes(term.toLowerCase()),
      )
      .slice(0, 6);
  }, [products, query]);

  const addFirstMatch = () => {
    if (matches.length) {
      onAdd(matches[0].id);
      setQuery("");
      setOpen(false);
    }
  };

  return (
    <section className="card" id="nzv5-items">
      <div className="card-h">
        <span className="n">2</span>
        <h2>الأصناف</h2>
        <span className="end">
          <span className="chip">
            {lines.length} {lines.length === 1 ? "صنف" : "أصناف"}
          </span>
        </span>
      </div>

      <div className="tools">
        <div className="search-wrap">
          <div className="search">
            <Search
              style={{ width: 14, height: 14, color: "var(--primary)" }}
            />
            <input
              ref={searchRef}
              className="nzv5-search-input"
              placeholder="ابحث باسم الصنف أو امسح الباركود..."
              value={query}
              onChange={(event) => {
                setQuery(event.target.value);
                setOpen(true);
              }}
              onFocus={() => setOpen(true)}
              onKeyDown={(event) => {
                if (event.key === "Enter") {
                  event.preventDefault();
                  addFirstMatch();
                }
                if (event.key === "Escape") setOpen(false);
              }}
            />
            <span className="chip blue" style={{ height: 20 }}>
              F2
            </span>
          </div>
          {open && matches.length > 0 && (
            <div className="pop search-pop" style={{ display: "block" }}>
              {matches.map((product) => (
                <button
                  key={product.id}
                  type="button"
                  className="sug"
                  onClick={() => {
                    onAdd(product.id);
                    setQuery("");
                    setOpen(false);
                    searchRef.current?.focus();
                  }}
                >
                  <div
                    className="sug-ic"
                    style={{
                      background: "var(--primary-soft)",
                      color: "var(--primary)",
                    }}
                  >
                    <Box style={{ width: 13, height: 13 }} />
                  </div>
                  <div className="sug-t">
                    <b>{product.name}</b>
                    <small>{product.sku ?? "بدون كود"}</small>
                  </div>
                  <div className="sug-r">
                    <b className="mono">{money(product.selling_price ?? 0)}</b>
                  </div>
                </button>
              ))}
            </div>
          )}
        </div>
        <button
          type="button"
          className="btn btn-purple"
          style={{ height: 40 }}
          onClick={() => {
            const first = products[0];
            if (first) onAdd(first.id);
            searchRef.current?.focus();
          }}
        >
          <Plus style={{ width: 14, height: 14 }} />
          إضافة صنف
        </button>
      </div>

      <div className="keysbar">
        <span className="kb">
          <kbd>Enter</kbd> يضيف
        </span>
        <span className="kb">
          <kbd>Tab</kbd> الكمية ← السعر ← الخصم
        </span>
        <span className="kb">
          <kbd>F2</kbd> بحث سريع
        </span>
        <span className="kb">
          <kbd>Esc</kbd> يقفل النافذة
        </span>
      </div>

      <div className="nzv5-items-scroll">
        <table>
          <thead>
            <tr>
              <th style={{ width: "28%" }}>الصنف</th>
              <th style={{ width: "7%" }}>الوحدة</th>
              <th style={{ width: "7%" }}>المتاح</th>
              <th style={{ width: "14%" }}>الكمية</th>
              <th style={{ width: "18%" }}>
                <span className="th-price">
                  السعر
                  {priceListName ? (
                    <span className="plist">{priceListName}</span>
                  ) : null}
                </span>
              </th>
              <th style={{ width: "11%" }}>الخصم</th>
              <th style={{ width: "11%" }}>الإجمالي</th>
              <th style={{ width: "4%" }} />
            </tr>
          </thead>
          <tbody>
            {lines.map((line, index) => {
              const overStock =
                line.available != null && line.quantity > line.available;
              return (
                <tr key={line.key} className={overStock ? "warn" : undefined}>
                  <td>
                    <div className="it-name">{line.name}</div>
                    <div className="it-sub">{line.sku ?? "بدون كود"}</div>
                  </td>
                  <td>{line.unit}</td>
                  <td>
                    {line.available == null ? (
                      "—"
                    ) : (
                      <span className={`av ${overStock ? "a" : "g"}`}>
                        متاح {line.available}
                      </span>
                    )}
                  </td>
                  <td>
                    <div className="qcell">
                      <div className={`qty${overStock ? " warn" : ""}`}>
                        <button
                          type="button"
                          aria-label="أنقص"
                          onClick={() =>
                            onUpdate(line.key, {
                              quantity: Math.max(0, line.quantity - 1),
                            })
                          }
                        >
                          −
                        </button>
                        <b>{line.quantity}</b>
                        <button
                          type="button"
                          aria-label="زد"
                          onClick={() =>
                            onUpdate(line.key, { quantity: line.quantity + 1 })
                          }
                        >
                          +
                        </button>
                      </div>
                      {overStock && (
                        <span className="avail-in">
                          <AlertTriangle style={{ width: 9, height: 9 }} />
                          كمية أكبر من المتاح
                        </span>
                      )}
                    </div>
                  </td>
                  <td>
                    <div className={`pcell${line.manual ? " has-reset" : ""}`}>
                      <div className="pline">
                        <input
                          className="nzv5-num-input mono"
                          inputMode="decimal"
                          value={line.unitPrice}
                          onChange={(event) =>
                            onUpdate(line.key, {
                              unitPrice: Number(event.target.value) || 0,
                            })
                          }
                          aria-label={`سعر ${line.name}`}
                        />
                        {!line.manual && line.listPrice != null && (
                          <span className="pchip ok">
                            <Check />
                            سعر القائمة
                          </span>
                        )}
                      </div>
                      {line.manual && line.listPrice != null && (
                        <button
                          type="button"
                          className="reset-price"
                          onClick={() => onResetPrice(line.key)}
                        >
                          <Undo2 />
                          رجّع سعر القائمة
                        </button>
                      )}
                    </div>
                  </td>
                  <td>
                    <div className="dcell">
                      <input
                        className="nzv5-num-input mono"
                        inputMode="decimal"
                        value={line.discountPercentage || ""}
                        placeholder="—"
                        onChange={(event) =>
                          onUpdate(line.key, {
                            discountPercentage: Number(event.target.value) || 0,
                          })
                        }
                        aria-label={`خصم ${line.name}`}
                      />
                      <span>%</span>
                    </div>
                  </td>
                  <td>
                    <div className="num" style={{ fontWeight: 700 }}>
                      {money(lineTotals[index] ?? 0)}
                    </div>
                  </td>
                  <td>
                    <button
                      type="button"
                      className="nzv5-icon-btn"
                      aria-label="احذف السطر"
                      onClick={() => onRemove(line.key)}
                    >
                      <Trash2
                        style={{
                          width: 14,
                          height: 14,
                          color: "var(--muted-2)",
                        }}
                      />
                    </button>
                  </td>
                </tr>
              );
            })}
            {lines.length === 0 && (
              <tr>
                <td
                  colSpan={8}
                  style={{
                    textAlign: "center",
                    color: "var(--muted-2)",
                    padding: "18px 0",
                  }}
                >
                  ابحث عن صنف فوق وأضفه — أو امسح الباركود
                </td>
              </tr>
            )}
          </tbody>
        </table>
      </div>

      <div className="tbl-foot">
        <button
          type="button"
          className="dash"
          onClick={onRepeatLast}
          disabled={!lines.length}
        >
          <Copy style={{ width: 12, height: 12 }} />
          كرّر آخر سطر
        </button>
        <div
          className="dash is-soon"
          aria-disabled="true"
          title="لسه مش موصول — الاستيراد من عرض السعر هيتبني بعد كده"
        >
          <FileText style={{ width: 12, height: 12 }} />
          استيراد من عرض سعر
          <span className="soon">لسه مش موصول</span>
        </div>
        <div
          className="dash is-soon"
          aria-disabled="true"
          title="لسه مش موصول — الاختيار من المخزون هيتبني بعد كده"
        >
          <Box style={{ width: 12, height: 12 }} />
          اختيار من المخزون
          <span className="soon">لسه مش موصول</span>
        </div>
        <div className="help foot-legend">
          <span className="lockic">
            <Undo2 />
          </span>
          السعر المعدّل يدويًا يظهر معاه «رجّع سعر القائمة»
        </div>
      </div>
    </section>
  );
}
