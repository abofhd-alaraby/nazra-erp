/**
 * v5 invoice screen — the right rail: «ملخص الفاتورة» and «جاهزية الفاتورة».
 *
 * The extra discount can be typed as an amount or as a percentage (the mockup's
 * two-way switch), and the readiness rows jump to the field they talk about.
 */
import { AlertTriangle, Check, ChevronLeft, Box, Lock } from "lucide-react";
import { money } from "@/lib/invoices/v5/format";
import type { InvoiceTotals } from "@/lib/invoices/v5/pricing";
import type { ReadyCheck } from "@/lib/invoices/v5/readiness";
import { isInvoiceReady, stockNote } from "@/lib/invoices/v5/readiness";

export type ExtraDiscountMode = "amount" | "percent";

export interface SummaryRailProps {
  totals: InvoiceTotals;
  lineCount: number;
  extraDiscountMode: ExtraDiscountMode;
  extraDiscountValue: number;
  onExtraDiscountModeChange: (mode: ExtraDiscountMode) => void;
  onExtraDiscountValueChange: (value: number) => void;
  vatRate: number;
  overStockCount: number;
  warehouseName: string | null;
  checks: ReadyCheck[];
  onJump: (target: string) => void;
}

export function SummaryRail(props: SummaryRailProps) {
  const {
    totals,
    lineCount,
    extraDiscountMode,
    extraDiscountValue,
    onExtraDiscountModeChange,
    onExtraDiscountValueChange,
    vatRate,
    overStockCount,
    warehouseName,
    checks,
    onJump,
  } = props;

  const ready = isInvoiceReady(checks);

  return (
    <aside className="col-rail">
      <div className="card">
        <div className="rail-h">
          <h3>ملخص الفاتورة</h3>
          <span className="tag">{lineCount} أصناف</span>
        </div>
        <div className="card-b">
          <div className="srow">
            <span>المجموع الفرعي</span>
            <b className="mono">{money(totals.subtotal)}</b>
          </div>
          <div className="srow disc">
            <span>خصم الأصناف</span>
            <b className="mono">−{money(totals.itemsDiscount)}</b>
          </div>

          <div className="xd">
            <div className="xd-top">
              <span className="xd-l">خصم إضافي</span>
              <span className="xseg">
                <button
                  type="button"
                  className={`xs${extraDiscountMode === "percent" ? " on" : ""}`}
                  onClick={() => onExtraDiscountModeChange("percent")}
                >
                  ٪ نسبة
                </button>
                <button
                  type="button"
                  className={`xs${extraDiscountMode === "amount" ? " on" : ""}`}
                  onClick={() => onExtraDiscountModeChange("amount")}
                >
                  ج.م مبلغ
                </button>
              </span>
            </div>
            <div className="xd-bot">
              <span className="xd-fld">
                <input
                  className="nzv5-num-input mono"
                  inputMode="decimal"
                  value={extraDiscountValue}
                  onChange={(event) =>
                    onExtraDiscountValueChange(Number(event.target.value) || 0)
                  }
                  aria-label="قيمة الخصم الإضافي"
                />
                <span className="u">
                  {extraDiscountMode === "percent" ? "٪" : "ج.م"}
                </span>
              </span>
              <span className="xd-note">
                {extraDiscountValue > 0
                  ? "الخصم الإضافي مطبّق على الصافي"
                  : "مفيش خصم إضافي — الصافي زي ما هو"}
              </span>
            </div>
          </div>

          <div className="hr" />
          <div className="srow">
            <span>الصافي قبل الضريبة</span>
            <b className="mono">{money(totals.net)}</b>
          </div>
          <div className="srow">
            <span>
              الضريبة{" "}
              <span className="inline-hint">{Math.round(vatRate * 100)}%</span>
            </span>
            <b className="mono">{money(totals.tax)}</b>
          </div>
          <div className="total">
            <span className="l">الإجمالي</span>
            <span className="v">
              {money(totals.total)} <small>ج.م</small>
            </span>
          </div>
          <div className="stock-note">
            <Box style={{ width: 11, height: 11 }} />
            <span>{stockNote({ lineCount })}</span>
          </div>
          <div className="srow" style={{ marginTop: 8 }}>
            <span>المدفوع مقدمًا</span>
            <b className="mono">{money(totals.paid)}</b>
          </div>
          <div className="srow">
            <span>المتبقي</span>
            <b className="mono" style={{ color: "var(--amber)" }}>
              {money(totals.remaining)}
            </b>
          </div>
          <div className="help" style={{ marginTop: 8 }}>
            <Check />
            الأسعار لا تشمل الضريبة — تُحسب على الصافي.
          </div>
        </div>
      </div>

      <div className="card">
        <div className="rail-h">
          <h3>جاهزية الفاتورة</h3>
          {ready ? (
            <span className="chip green rail-ok" style={{ height: 20 }}>
              <Check />
              جاهزة
            </span>
          ) : (
            <span className="chip red" style={{ height: 20 }}>
              <AlertTriangle />
              غير جاهزة
            </span>
          )}
        </div>
        <div className="card-b">
          <div className="ready-hint">اضغط أي بند يوديك على الحقل على طول</div>
          {checks.map((check) => (
            <button
              key={check.id}
              type="button"
              className={`ready link ${check.state}`}
              onClick={() => onJump(check.target)}
            >
              <span className="ic">
                {check.state === "ok" ? (
                  <Check />
                ) : check.state === "warn" ? (
                  <AlertTriangle />
                ) : (
                  <AlertTriangle />
                )}
              </span>
              {check.label}
              {check.marker && <span className="mk">{check.marker}</span>}
              <span className="go">
                <ChevronLeft style={{ width: 9, height: 9 }} />
              </span>
            </button>
          ))}
          <div className="hr" />
          <div className="help">
            <Lock />
            الإصدار يقفل الفاتورة ويخصم المخزون.
          </div>
        </div>
      </div>
    </aside>
  );
}
