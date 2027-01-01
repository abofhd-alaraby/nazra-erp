/**
 * Dev-only render harness for the v5 invoice screen.
 *
 * It renders the same `InvoiceV5View` the real page renders, fed from fixtures,
 * so screenshots can be taken without a database. It renders nothing outside a
 * dev build, and it is not linked from anywhere in the app.
 *
 *   /[__dev__]/invoice-v5                       cash, inside the limit
 *   /[__dev__]/invoice-v5?state=block           credit over the limit (issuing blocked)
 *   /[__dev__]/invoice-v5?state=warn            cash over the limit (warning only)
 *
 * The two new invoice fields (credit-override reason, invoice warehouse) are
 * only persistable once the migration adds the columns, so by default the harness renders them
 * in their not-available-yet state, the same as the real page does against the
 * current database. Add `&db=ready` to render them as they will look once the
 * migration is applied.
 */
import { useEffect, useMemo, useRef, useState } from "react";
import { createFileRoute } from "@tanstack/react-router";
import { evaluateCreditLimit } from "@/lib/invoices/creditLimit";
import { buildReadiness, isInvoiceReady } from "@/lib/invoices/v5/readiness";
import { dateSlash, round2 } from "@/lib/invoices/v5/format";
import { InvoiceV5View } from "@/components/invoices/v5/InvoiceV5View";
import { useInvoiceV5Items } from "@/components/invoices/v5/useInvoiceV5Items";
import type { PaymentMethodValue } from "@/components/invoices/v5/CustomerCard";
import {
  FIXTURE_CUSTOMERS,
  FIXTURE_NOTE_TEMPLATES,
  FIXTURE_PRICE_LIST,
  FIXTURE_PRICE_LIST_ENTRIES,
  FIXTURE_PRODUCTS,
  FIXTURE_SALES_REPS,
  FIXTURE_STOCK,
  FIXTURE_WAREHOUSES,
} from "@/pages/invoices/__fixtures__/invoiceV5Fixtures";

function InvoiceV5Preview() {
  const isDev = import.meta.env.DEV;
  const state =
    typeof window === "undefined"
      ? "ok"
      : (new URLSearchParams(window.location.search).get("state") ?? "ok");
  const dbReady =
    typeof window !== "undefined" &&
    new URLSearchParams(window.location.search).get("db") === "ready";

  const [paymentMethod, setPaymentMethod] = useState<PaymentMethodValue>(
    state === "block" ? "credit" : "cash",
  );
  const notesEmpty =
    typeof window !== "undefined" &&
    new URLSearchParams(window.location.search).get("notes") === "empty";
  const [notes, setNotes] = useState(
    notesEmpty ? "" : "التسليم يوم السبت قبل الظهر والدفع عند الاستلام.",
  );
  const [internalNotes, setInternalNotes] = useState(
    "اتفق مع العميل على تقسيط المتبقي على دفعتين.",
  );
  const [warehouseId] = useState(FIXTURE_WAREHOUSES[0].id);
  const [salesRepId] = useState(FIXTURE_SALES_REPS[0].id);
  const [customerRef] = useState("");
  const [extraDiscountValue, setExtraDiscountValue] = useState(0);

  const customer = FIXTURE_CUSTOMERS[0];
  const {
    lines,
    lineTotals,
    totals,
    addLine,
    updateLine,
    removeLine,
    repeatLastLine,
    resetToPriceList,
  } = useInvoiceV5Items();

  // three lines, exactly the shapes the approved mockup shows
  const seeded = useRef(false);
  useEffect(() => {
    if (seeded.current) return;
    seeded.current = true;
    const add = (productId: string, quantity: number) => {
      const product = FIXTURE_PRODUCTS.find((item) => item.id === productId)!;
      const entry = FIXTURE_PRICE_LIST_ENTRIES.find(
        (item) => item.product_id === productId,
      );
      const available =
        FIXTURE_STOCK.find((row) => row.product_id === productId)?.quantity ??
        null;
      addLine({
        product,
        unit: product.unit,
        available,
        entry,
        listName: FIXTURE_PRICE_LIST.name,
      });
    };
    add("fixture-product-1", 10);
    add("fixture-product-2", 5);
    add("fixture-product-3", 8);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  useEffect(() => {
    if (lines.length !== 3) return;
    if (
      lines[0].quantity === 10 &&
      lines[1].quantity === 5 &&
      lines[2].quantity === 8
    )
      return;
    updateLine(lines[0].key, { quantity: 10 });
    updateLine(lines[1].key, { quantity: 5 });
    updateLine(lines[2].key, { quantity: 8 });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [lines.length]);

  // ?state=manual prices the first line by hand (460 instead of the 450 list
  // price), which is what makes the "رجّع سعر القائمة" link appear under it
  const priced = useRef(false);
  useEffect(() => {
    if (priced.current || lines.length !== 3 || state !== "manual") return;
    priced.current = true;
    updateLine(lines[0].key, { unitPrice: 460 });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [lines.length, state]);

  const credit = useMemo(
    () =>
      evaluateCreditLimit({
        creditLimit: customer.credit_limit,
        used: customer.current_balance,
        newAmount: totals.total,
        paymentMethod,
      }),
    [
      customer.credit_limit,
      customer.current_balance,
      totals.total,
      paymentMethod,
    ],
  );

  const overStockLines = lines
    .filter((line) => line.available != null && line.quantity > line.available)
    .map((line) => ({
      name: line.name,
      available: line.available ?? 0,
      quantity: line.quantity,
    }));

  const checks = buildReadiness({
    customerName: customer.name,
    customerCode: customer.code,
    lineCount: lines.length,
    dueDate: "2027-01-03",
    dueDateLabel: dateSlash("2027-01-03"),
    overStockLines,
    warehouseName: FIXTURE_WAREHOUSES[0].name,
    salesRepName: FIXTURE_SALES_REPS[0].full_name,
  });

  if (!isDev) return null;

  return (
    <>
      <InvoiceV5View
        customers={FIXTURE_CUSTOMERS}
        customer={customer}
        onCustomerChange={() => undefined}
        invoiceDate="2026-12-04"
        onInvoiceDateChange={() => undefined}
        dueDate="2027-01-03"
        onDueDateChange={() => undefined}
        warehouses={FIXTURE_WAREHOUSES}
        warehouseId={warehouseId}
        onWarehouseChange={() => undefined}
        salesReps={FIXTURE_SALES_REPS}
        salesRepId={salesRepId}
        onSalesRepChange={() => undefined}
        customerRef={customerRef}
        onCustomerRefChange={() => undefined}
        paymentMethod={paymentMethod}
        onPaymentMethodChange={setPaymentMethod}
        credit={credit}
        balanceAfter={round2((customer.current_balance ?? 0) + totals.total)}
        lastPaymentLabel="آخر طريقة دفع: نقدي · 12/11"
        lines={lines}
        lineTotals={lineTotals}
        products={FIXTURE_PRODUCTS}
        priceListName={FIXTURE_PRICE_LIST.name}
        onAdd={() => undefined}
        onUpdate={updateLine}
        onRemove={removeLine}
        onRepeatLast={repeatLastLine}
        onResetPrice={resetToPriceList}
        notes={notes}
        onNotesChange={setNotes}
        internalNotes={internalNotes}
        onInternalNotesChange={setInternalNotes}
        templates={FIXTURE_NOTE_TEMPLATES}
        onUseTemplate={() => undefined}
        totals={totals}
        extraDiscountMode="percent"
        extraDiscountValue={extraDiscountValue}
        onExtraDiscountModeChange={() => undefined}
        onExtraDiscountValueChange={setExtraDiscountValue}
        vatRate={0.14}
        overStockCount={overStockLines.length}
        warehouseName={FIXTURE_WAREHOUSES[0].name}
        checks={checks}
        onJump={() => undefined}
        ready={isInvoiceReady(checks)}
        creditReason=""
        onReasonChange={() => undefined}
        reasonPersistenceAvailable={dbReady}
        warehousePersistenceAvailable={dbReady}
        salesRepPersistenceAvailable={dbReady}
        customerReferencePersistenceAvailable={dbReady}
        onWhatsApp={() => undefined}
        onPreview={() => undefined}
        onIssue={() => undefined}
        suggestedNumber="INV-202612-497"
        onCancel={() => undefined}
      />
      {new URLSearchParams(window.location.search).get("probe") === "1" ? (
        <WidthProbe />
      ) : null}
    </>
  );
}

export const Route = createFileRoute("/__dev__/invoice-v5")({
  component: InvoiceV5Preview,
});

/** Shows the page's scrollWidth against its clientWidth, so a screenshot proves
 *  there is no sideways scroll at phone width. Dev-only, like the rest. */
function WidthProbe() {
  const [text, setText] = useState("");
  useEffect(() => {
    const timer = setTimeout(() => {
      const doc = document.documentElement;
      const root = document.querySelector(".nzv5") as HTMLElement | null;
      const all = [...document.querySelectorAll<HTMLElement>(".nzv5 *")];
      const overflows = (el: HTMLElement) =>
        el.getBoundingClientRect().right > doc.clientWidth + 1;
      const leaves = all
        .filter(
          (el) =>
            overflows(el) &&
            ![...el.children].some((child) => overflows(child as HTMLElement)),
        )
        .slice(0, 4)
        .map(
          (el) =>
            `${el.tagName.toLowerCase()}.${el.className.toString().split(" ")[0] || "-"}@${Math.round(el.getBoundingClientRect().width)}`,
        );
      setText(
        `doc ${doc.scrollWidth}/${doc.clientWidth} · root ${root?.scrollWidth ?? 0}/${root?.clientWidth ?? 0}` +
          (leaves.length ? ` · wide: ${leaves.join(" ")}` : " · no overflow"),
      );
    }, 800);
    return () => clearTimeout(timer);
  }, []);
  return (
    <div
      style={{
        position: "fixed",
        bottom: 0,
        left: 0,
        zIndex: 9999,
        background: "var(--text)",
        color: "var(--bg)",
        fontSize: 10,
        padding: "2px 6px",
        fontFamily: "monospace",
        direction: "ltr",
      }}
    >
      {text}
    </div>
  );
}
