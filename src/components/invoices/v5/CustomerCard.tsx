/**
 * v5 invoice screen — card 1 «بيانات الفاتورة».
 *
 * Carries the customer card (credit state, balance before → after), the invoice
 * and due dates, the invoice-level warehouse, the sales rep and the customer
 * reference, plus the payment method segmented control.
 */
import {
  Search,
  Calendar,
  ChevronDown,
  AlertTriangle,
  Clock,
} from "lucide-react";
import type { CreditLimitResult } from "@/lib/invoices/creditLimit";
import { compactMoney, money, dateSlash } from "@/lib/invoices/v5/format";
import type {
  InvoiceCustomerOption,
  InvoiceSalesRepOption,
  InvoiceWarehouseOption,
} from "@/application/queries/invoiceV5";

const PAYMENT_METHODS = [
  { value: "cash", label: "نقدي" },
  { value: "bank_transfer", label: "تحويل بنكي" },
  { value: "credit", label: "آجل" },
  { value: "advance_payment", label: "دفعة مقدمة" },
  { value: "installment", label: "تقسيط" },
] as const;

export type PaymentMethodValue = (typeof PAYMENT_METHODS)[number]["value"];

export interface CustomerCardProps {
  customers: InvoiceCustomerOption[];
  customer: InvoiceCustomerOption | null;
  onCustomerChange: (id: string) => void;
  invoiceDate: string;
  onInvoiceDateChange: (value: string) => void;
  dueDate: string;
  onDueDateChange: (value: string) => void;
  termsDays: number | null;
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
  /** false until invoices.warehouse_id exists; the field then refuses input */
  warehousePersistenceAvailable?: boolean;
  /** false until invoices.sales_rep_id exists; the field then refuses input */
  salesRepPersistenceAvailable?: boolean;
  /** false until invoices.customer_reference exists; the field then refuses input */
  customerReferencePersistenceAvailable?: boolean;
}

export function CustomerCard(props: CustomerCardProps) {
  const {
    customers,
    customer,
    onCustomerChange,
    invoiceDate,
    onInvoiceDateChange,
    dueDate,
    onDueDateChange,
    termsDays,
    warehouses,
    warehouseId,
    onWarehouseChange,
    salesReps,
    salesRepId,
    onSalesRepChange,
    customerRef,
    onCustomerRefChange,
    paymentMethod,
    onPaymentMethodChange,
    credit,
    balanceAfter,
    lastPaymentLabel,
  } = props;

  const warehouseAvailable = props.warehousePersistenceAvailable !== false;
  const salesRepAvailable = props.salesRepPersistenceAvailable !== false;
  const customerRefAvailable =
    props.customerReferencePersistenceAvailable !== false;
  const activeWarehouses = warehouses.filter(
    (store) => store.is_active !== false,
  );
  const defaultWarehouse = activeWarehouses[0] ?? null;
  const selectedWarehouse =
    warehouses.find((store) => store.id === warehouseId) ?? defaultWarehouse;

  const overLimit = credit.limit != null && credit.projected > credit.limit;
  const usedNow = credit.used;
  const limitText =
    credit.limit == null ? "بدون حد" : compactMoney(credit.limit);

  return (
    <section className="card" id="nzv5-customer">
      <div className="card-h">
        <span className="n">1</span>
        <h2>بيانات الفاتورة</h2>
        <span className="end">
          الحقول المعلّمة بـ&nbsp;<span className="req">*</span> إجبارية
        </span>
      </div>
      <div className="card-b">
        <label className="lbl" htmlFor="nzv5-customer-select">
          العميل <span className="req">*</span>
        </label>
        <div className="field" style={{ height: 42 }}>
          <div className="cust" style={{ width: "100%" }}>
            <div className="cu-av">
              {customer ? customer.name.trim().charAt(0) : "؟"}
            </div>
            <div style={{ minWidth: 0 }}>
              <div className="cu-n">
                {customer ? customer.name : "اختر العميل"}
              </div>
              {customer && (
                <div className="cu-m">
                  {customer.code && (
                    <span className="mono">{customer.code}</span>
                  )}
                  <span>
                    المستخدم{" "}
                    <b className="mono used">{compactMoney(usedNow)}</b>{" "}
                    <b className="mono used used-over">
                      {compactMoney(usedNow)}
                    </b>{" "}
                    من <span className="mono">{limitText}</span>
                  </span>
                  <span className="limbar" aria-hidden>
                    <i
                      style={{
                        width: `${Math.min(100, credit.percent ?? 0)}%`,
                      }}
                    />
                  </span>
                  <span className="chip amber lim-chip lim-ok">
                    {credit.percent ?? 0}% من الحد
                  </span>
                  <span className="chip red lim-chip lim-over">
                    <AlertTriangle />
                    {credit.percent ?? 0}% من الحد
                  </span>
                  <span className="chip red lim-chip lim-over lim-excess">
                    زايد {compactMoney(credit.excess)} ج.م
                  </span>
                </div>
              )}
            </div>
            {customer && (
              <div className="bal">
                <span className="bl">الرصيد قبل ← بعد الفاتورة</span>
                <span className="bv mono">
                  {compactMoney(usedNow)} ←{" "}
                  <b
                    className={
                      balanceAfter > (credit.limit ?? Number.POSITIVE_INFINITY)
                        ? "over"
                        : undefined
                    }
                  >
                    {compactMoney(balanceAfter)}
                  </b>
                </span>
              </div>
            )}
            <select
              id="nzv5-customer-select"
              className="nzv5-select-overlay"
              value={customer?.id ?? ""}
              onChange={(event) => onCustomerChange(event.target.value)}
              aria-label="العميل"
            >
              <option value="">اختر العميل</option>
              {customers.map((option) => (
                <option key={option.id} value={option.id}>
                  {option.name}
                </option>
              ))}
            </select>
            <span className="chg">
              <Search style={{ width: 12, height: 12 }} />
              تغيير
            </span>
          </div>
        </div>

        <div className="row-hdr">
          <div>
            <label className="lbl" htmlFor="nzv5-invoice-date">
              تاريخ الفاتورة <span className="req">*</span>
            </label>
            <div className="field">
              <input
                id="nzv5-invoice-date"
                className="nzv5-input mono"
                type="date"
                value={invoiceDate}
                onChange={(event) => onInvoiceDateChange(event.target.value)}
              />
              <Calendar className="ic" style={{ marginInlineStart: "auto" }} />
            </div>
          </div>
          <div>
            <label className="lbl" htmlFor="nzv5-due">
              تاريخ الاستحقاق <span className="req">*</span>
              {termsDays ? (
                <span className="inline-hint">{termsDays} يومًا</span>
              ) : null}
            </label>
            <div className="field" id="nzv5-due">
              <input
                id="nzv5-due-input"
                className="nzv5-input mono"
                type="date"
                value={dueDate}
                onChange={(event) => onDueDateChange(event.target.value)}
              />
              <Calendar className="ic" style={{ marginInlineStart: "auto" }} />
            </div>
          </div>
          <div id="nzv5-warehouse">
            <label className="lbl" htmlFor="nzv5-warehouse-select">
              المخزن
              <span className="inline-hint">
                {warehouseAvailable ? "اختياري" : "غير متاح"}
              </span>
            </label>
            <div
              className={`field sm${warehouseAvailable ? "" : " nzv5-field-locked"}`}
            >
              <select
                id="nzv5-warehouse-select"
                className="nzv5-select"
                value={warehouseAvailable ? (selectedWarehouse?.id ?? "") : ""}
                onChange={(event) => onWarehouseChange(event.target.value)}
                disabled={!warehouseAvailable}
                title={
                  warehouseAvailable
                    ? undefined
                    : "العمود warehouse_id لسه مش موجود"
                }
              >
                <option value="">
                  {warehouseAvailable ? "الافتراضي" : "الافتراضي (مش بيتحفظ)"}
                </option>
                {activeWarehouses.map((store) => (
                  <option key={store.id} value={store.id}>
                    {store.name}
                  </option>
                ))}
              </select>
              <ChevronDown
                className="ic"
                style={{ marginInlineStart: "auto", width: 13, height: 13 }}
              />
            </div>
          </div>
          <div>
            <label className="lbl" htmlFor="nzv5-rep">
              مندوب المبيعات
              <span className="inline-hint">
                {salesRepAvailable ? "اختياري" : "غير متاح"}
              </span>
            </label>
            <div
              className={`field sm${salesRepAvailable ? "" : " nzv5-field-locked"}`}
            >
              <select
                id="nzv5-rep"
                className="nzv5-select"
                value={salesRepAvailable ? salesRepId : ""}
                onChange={(event) => onSalesRepChange(event.target.value)}
                disabled={!salesRepAvailable}
                title={
                  salesRepAvailable
                    ? undefined
                    : "العمود sales_rep_id لسه مش موجود"
                }
              >
                <option value="">
                  {salesRepAvailable ? "اختر المندوب" : "غير محدد (مش بيتحفظ)"}
                </option>
                {salesReps.map((rep) => (
                  <option key={rep.id} value={rep.id}>
                    {rep.full_name}
                  </option>
                ))}
              </select>
              <ChevronDown
                className="ic"
                style={{ marginInlineStart: "auto", width: 13, height: 13 }}
              />
            </div>
          </div>
          <div>
            <label className="lbl" htmlFor="nzv5-ref">
              رقم مرجع العميل / أمر شراء
              <span className="inline-hint">
                {customerRefAvailable ? "اختياري" : "غير متاح"}
              </span>
            </label>
            <div
              className={`field sm${customerRefAvailable ? "" : " nzv5-field-locked"}`}
            >
              <input
                id="nzv5-ref"
                className="nzv5-input"
                placeholder={customerRefAvailable ? "PO-" : "مش بيتحفظ"}
                value={customerRefAvailable ? customerRef : ""}
                onChange={(event) => onCustomerRefChange(event.target.value)}
                disabled={!customerRefAvailable}
                title={
                  customerRefAvailable
                    ? undefined
                    : "العمود customer_reference لسه مش موجود"
                }
              />
            </div>
          </div>
        </div>

        {!warehouseAvailable || !salesRepAvailable || !customerRefAvailable ? (
          <p className="help nzv5-pending">
            <AlertTriangle style={{ width: 11, height: 11 }} />
            المخزن والمندوب ومرجع العميل محتاجين أعمدة لسه مش موجودة — ظاهرين
            ومقفولين، ومش هيتحفظوا.
          </p>
        ) : null}

        <div style={{ marginTop: 12 }}>
          <label className="lbl">
            طريقة الدفع <span className="req">*</span>
            {lastPaymentLabel ? (
              <span className="inline-hint">
                <Clock style={{ width: 10, height: 10 }} />
                {lastPaymentLabel}
              </span>
            ) : null}
          </label>
          <div className="seg" role="radiogroup" aria-label="طريقة الدفع">
            {PAYMENT_METHODS.map((method) => (
              <button
                key={method.value}
                type="button"
                role="radio"
                aria-checked={paymentMethod === method.value}
                className={`s${paymentMethod === method.value ? " on" : ""}`}
                onClick={() => onPaymentMethodChange(method.value)}
              >
                {method.label}
              </button>
            ))}
          </div>
        </div>
      </div>
    </section>
  );
}

export function customerCardCaption(
  customer: InvoiceCustomerOption | null,
  dueDate: string,
): string {
  if (!customer) return "";
  return `${customer.name} · ${dateSlash(dueDate)} · ${money(customer.current_balance ?? 0)}`;
}
