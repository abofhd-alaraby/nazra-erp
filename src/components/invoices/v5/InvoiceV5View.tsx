/**
 * Invoice screen v5 — the approved layout, with no data loading of its own.
 *
 * `InvoiceV5Page` feeds it from the database; the dev preview route feeds it
 * from fixtures so the screen can be rendered and screenshotted without a
 * database connection. Both render exactly this component, so the screenshots
 * and the shipped screen cannot drift apart.
 */
import type { ReactNode } from "react";
import { dateSlash } from "@/lib/invoices/v5/format";
import { stockNote, type ReadyCheck } from "@/lib/invoices/v5/readiness";
import type { InvoiceTotals } from "@/lib/invoices/v5/pricing";
import type { CreditLimitResult } from "@/lib/invoices/creditLimit";
import type {
  InvoiceCustomerOption,
  InvoiceProductOption,
  InvoiceSalesRepOption,
  InvoiceWarehouseOption,
} from "@/application/queries/invoiceV5";
import { CustomerCard, type PaymentMethodValue } from "./CustomerCard";
import { ItemsCard } from "./ItemsCard";
import { NotesCard } from "./NotesCard";
import { SummaryRail, type ExtraDiscountMode } from "./SummaryRail";
import { StickyBar } from "./StickyBar";
import type { V5Line } from "./useInvoiceV5Items";

export interface InvoiceV5ViewProps {
  customers: InvoiceCustomerOption[];
  customer: InvoiceCustomerOption | null;
  onCustomerChange: (id: string) => void;
  invoiceDate: string;
  onInvoiceDateChange: (value: string) => void;
  dueDate: string;
  onDueDateChange: (value: string) => void;
  warehouses: InvoiceWarehouseOption[];
  warehouseId: string;
  onWarehouseChange: (id: string) => void;
  salesReps: InvoiceSalesRepOption[];
  salesRepId: string;
  onSalesRepChange: (id: string) => void;
  customerRef: string;
  onCustomerRefChange: (value: string) => void;
  paymentMethod: PaymentMethodValue;
  onPaymentMethodChange: (value: PaymentMethodValue) => void;
  credit: CreditLimitResult;
  balanceAfter: number;
  lastPaymentLabel: string | null;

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

  notes: string;
  onNotesChange: (value: string) => void;
  internalNotes: string;
  onInternalNotesChange: (value: string) => void;
  templates: string[];
  onUseTemplate: (template: string) => void;

  totals: InvoiceTotals;
  extraDiscountMode: ExtraDiscountMode;
  extraDiscountValue: number;
  onExtraDiscountModeChange: (mode: ExtraDiscountMode) => void;
  onExtraDiscountValueChange: (value: number) => void;
  vatRate: number;
  overStockCount: number;
  warehouseName: string | null;
  checks: ReadyCheck[];
  onJump: (target: string) => void;

  ready: boolean;
  creditReason: string;
  onReasonChange: (value: string) => void;
  /** false until the database can store the credit-override reason */
  reasonPersistenceAvailable?: boolean;
  /** false until the database can store the invoice-level warehouse */
  warehousePersistenceAvailable?: boolean;
  /** false until the database can store the sales rep */
  salesRepPersistenceAvailable?: boolean;
  /** false until the database can store the customer reference */
  customerReferencePersistenceAvailable?: boolean;
  onWhatsApp: () => void;
  onPreview: () => void;
  onIssue: () => void;
  issuing?: boolean;

  suggestedNumber: string | null;
  onCancel: () => void;
  /** the A4 preview dialog; passed in so the preview harness can omit it */
  preview?: ReactNode;
}

export function InvoiceV5View(props: InvoiceV5ViewProps) {
  const {
    customer,
    credit,
    suggestedNumber,
    dueDate,
    lines,
    checks,
    ready,
    onJump,
    onCancel,
  } = props;

  const rootClass = [
    "nzv5",
    credit.state === "block" ? "credit-block" : "",
    credit.state === "warn" ? "credit-warn" : "",
    credit.limit != null && credit.projected > credit.limit
      ? "credit-over"
      : "",
  ]
    .filter(Boolean)
    .join(" ");

  return (
    <div className={rootClass}>
      <div className="page">
        <div className="crumbs">
          الرئيسية
          <span>‹</span>
          الفواتير
          <span>‹</span>
          <b>فاتورة جديدة</b>
        </div>

        <div className="page-head">
          <div>
            <div className="ph-title">
              <h1>فاتورة جديدة</h1>
              {suggestedNumber && (
                <span className="chip blue">رقم مقترح: {suggestedNumber}</span>
              )}
            </div>
            <div className="ph-sub">
              <span>
                يُحفظ تلقائيًا أثناء الكتابة — الحقول المعلّمة بـ&nbsp;
                <span className="req">*</span> إجبارية للإصدار.
              </span>
            </div>
          </div>
          <div className="ph-actions">
            <div className="autosave">
              <span className="live" />
              مسودة محلية
            </div>
            <button type="button" className="btn btn-ghost" onClick={onCancel}>
              إلغاء
            </button>
          </div>
        </div>

        <div className="grid">
          <div className="col-main">
            <CustomerCard
              customers={props.customers}
              customer={customer}
              onCustomerChange={props.onCustomerChange}
              invoiceDate={props.invoiceDate}
              onInvoiceDateChange={props.onInvoiceDateChange}
              dueDate={props.dueDate}
              onDueDateChange={props.onDueDateChange}
              termsDays={customer?.payment_terms_days ?? null}
              warehouses={props.warehouses}
              warehouseId={props.warehouseId}
              onWarehouseChange={props.onWarehouseChange}
              salesReps={props.salesReps}
              salesRepId={props.salesRepId}
              onSalesRepChange={props.onSalesRepChange}
              customerRef={props.customerRef}
              onCustomerRefChange={props.onCustomerRefChange}
              paymentMethod={props.paymentMethod}
              onPaymentMethodChange={props.onPaymentMethodChange}
              credit={credit}
              balanceAfter={props.balanceAfter}
              lastPaymentLabel={props.lastPaymentLabel}
              warehousePersistenceAvailable={
                props.warehousePersistenceAvailable
              }
              salesRepPersistenceAvailable={props.salesRepPersistenceAvailable}
              customerReferencePersistenceAvailable={
                props.customerReferencePersistenceAvailable
              }
            />

            <ItemsCard
              lines={lines}
              lineTotals={props.lineTotals}
              products={props.products}
              priceListName={props.priceListName}
              onAdd={props.onAdd}
              onUpdate={props.onUpdate}
              onRemove={props.onRemove}
              onRepeatLast={props.onRepeatLast}
              onResetPrice={props.onResetPrice}
            />

            <NotesCard
              notes={props.notes}
              onNotesChange={props.onNotesChange}
              internalNotes={props.internalNotes}
              onInternalNotesChange={props.onInternalNotesChange}
              templates={props.templates}
              onUseTemplate={props.onUseTemplate}
            />
          </div>

          <SummaryRail
            totals={props.totals}
            lineCount={lines.length}
            extraDiscountMode={props.extraDiscountMode}
            extraDiscountValue={props.extraDiscountValue}
            onExtraDiscountModeChange={props.onExtraDiscountModeChange}
            onExtraDiscountValueChange={props.onExtraDiscountValueChange}
            vatRate={props.vatRate}
            overStockCount={props.overStockCount}
            warehouseName={props.warehouseName}
            checks={checks}
            onJump={onJump}
          />
        </div>
      </div>

      <StickyBar
        total={props.totals.total}
        customerName={customer?.name ?? null}
        dueDateLabel={dateSlash(dueDate)}
        stockNoteText={stockNote({ lineCount: lines.length })}
        ready={ready}
        credit={credit}
        reason={props.creditReason}
        onReasonChange={props.onReasonChange}
        reasonPersistenceAvailable={props.reasonPersistenceAvailable}
        onWhatsApp={props.onWhatsApp}
        onPreview={props.onPreview}
        onIssue={props.onIssue}
        issuing={props.issuing}
      />

      {props.preview}
    </div>
  );
}
