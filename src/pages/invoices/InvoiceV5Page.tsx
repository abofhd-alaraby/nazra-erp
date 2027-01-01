/**
 * Invoice screen v5 — «فاتورة جديدة» (container).
 *
 * Built to the approved mockup (Drive → نظرة → فاتورة v5 → حزمة تصميم v5 كاملة,
 * nazra-v5-mockups). The nine approved items and where each one lives:
 *
 *  1  credit limit blocks credit/installment with a reason, cash only warns
 *     → lib/invoices/creditLimit.ts + StickyBar (reason field) + the gate below
 *  2  كرّر آخر سطر            → useInvoiceV5Items.repeatLastLine + ItemsCard
 *  3  price-list name on the price column → ItemsCard + lib/invoices/v5/pricing.ts
 *  4  نص جاهز                → lib/invoices/v5/noteTemplates.ts + NotesCard
 *  5  invoice-level warehouse → CustomerCard (header select) + save payload
 *  6  رجّع سعر القائمة        → useInvoiceV5Items.resetToPriceList + ItemsCard
 *  7  sales rep, customer reference, balance before → after → CustomerCard
 *  8  WhatsApp from the screen, no thermal print → StickyBar
 *  9  density and order exactly as the mockup → styles/v5/invoice-v5-screen.css
 *
 * Numbers are Latin, as the mockup prints them (see lib/invoices/v5/format.ts).
 */
import { useCallback, useEffect, useMemo, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useNavigate } from "@/lib/router-compat";
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import { useToast } from "@/hooks/use-toast";
import { useAuth } from "@/hooks/useAuth";
import { supabase } from "@/integrations/supabase/client";
import { useWhatsAppShare } from "@/hooks/useWhatsAppShare";
import { saveInvoiceWithItems } from "@/lib/services/invoiceService";
import { evaluateCreditLimit } from "@/lib/invoices/creditLimit";
import {
  addDaysIso,
  dateSlash,
  round2,
  todayIso,
} from "@/lib/invoices/v5/format";
import { buildReadiness, isInvoiceReady } from "@/lib/invoices/v5/readiness";
import {
  appendTemplate,
  loadNoteTemplates,
} from "@/lib/invoices/v5/noteTemplates";
import {
  probeV5Persistence,
  V5_PERSISTENCE_MISSING,
} from "@/lib/invoices/v5/capabilities";
import {
  listInvoiceCustomers,
  listInvoicePriceLists,
  listInvoiceProducts,
  listInvoiceSalesReps,
  listInvoiceWarehouses,
  listPriceListEntries,
  listStock,
  peekNextInvoiceNumber,
} from "@/application/queries/invoiceV5";
import type { PaymentMethodValue } from "@/components/invoices/v5/CustomerCard";
import type { ExtraDiscountMode } from "@/components/invoices/v5/SummaryRail";
import { InvoiceV5View } from "@/components/invoices/v5/InvoiceV5View";
import { useInvoiceV5Items } from "@/components/invoices/v5/useInvoiceV5Items";
import { LivePreviewPanel } from "@/components/settings/ExportCenter/LivePreviewPanel";
import { useLivePreviewProfile } from "@/components/settings/ExportCenter/useLivePreviewProfile";

export default function InvoiceV5Page() {
  const navigate = useNavigate();
  const { toast } = useToast();
  const { user } = useAuth();

  // نسبة الضريبة بقت بيانات الشركة. مفيش نسبة = مفيش ضريبة على الفاتورة،
  // والترحيل مرفوض من القاعدة لحد ما تتحدد (حارس على سطور القيود).
  const { data: companyTaxRate } = useQuery({
    queryKey: ["company-tax-rate"],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("company_settings")
        .select("tax_rate")
        .limit(1)
        .maybeSingle();
      if (error) throw error;
      return (data as { tax_rate: number | null } | null)?.tax_rate ?? null;
    },
  });
  const taxRateDefined = typeof companyTaxRate === "number";
  const vatRate = taxRateDefined ? Number(companyTaxRate) / 100 : 0;
  const { shareViaWhatsApp } = useWhatsAppShare();
  const { profile: pdfProfile } = useLivePreviewProfile();

  const [customerId, setCustomerId] = useState("");
  const [invoiceDate, setInvoiceDate] = useState(todayIso());
  const [dueDate, setDueDate] = useState(addDaysIso(todayIso(), 30));
  const [dueDateTouched, setDueDateTouched] = useState(false);
  const [warehouseId, setWarehouseId] = useState("");
  const [salesRepId, setSalesRepId] = useState("");
  const [customerRef, setCustomerRef] = useState("");
  const [paymentMethod, setPaymentMethod] =
    useState<PaymentMethodValue>("cash");
  const [notes, setNotes] = useState("");
  const [internalNotes, setInternalNotes] = useState("");
  const [extraDiscountMode, setExtraDiscountMode] =
    useState<ExtraDiscountMode>("percent");
  const [extraDiscountValue, setExtraDiscountValue] = useState(0);
  const [creditReason, setCreditReason] = useState("");
  const [issuing, setIssuing] = useState(false);
  const [previewOpen, setPreviewOpen] = useState(false);

  const { data: customers = [] } = useQuery({
    queryKey: ["invoice-v5", "customers"],
    queryFn: () => listInvoiceCustomers(),
  });
  const { data: products = [] } = useQuery({
    queryKey: ["invoice-v5", "products"],
    queryFn: () => listInvoiceProducts(),
  });
  const { data: warehouses = [] } = useQuery({
    queryKey: ["invoice-v5", "warehouses"],
    queryFn: listInvoiceWarehouses,
  });
  const { data: salesReps = [] } = useQuery({
    queryKey: ["invoice-v5", "reps"],
    queryFn: listInvoiceSalesReps,
  });
  const { data: priceLists = [] } = useQuery({
    queryKey: ["invoice-v5", "price-lists"],
    queryFn: listInvoicePriceLists,
  });
  const { data: templates = [] } = useQuery({
    queryKey: ["invoice-v5", "note-templates"],
    queryFn: loadNoteTemplates,
  });
  const { data: suggestedNumber = null } = useQuery({
    queryKey: ["invoice-v5", "next-number"],
    queryFn: peekNextInvoiceNumber,
  });
  const { data: persistence = V5_PERSISTENCE_MISSING } = useQuery({
    queryKey: ["invoice-v5", "persistence"],
    queryFn: probeV5Persistence,
    staleTime: 5 * 60 * 1000,
  });

  const customer = customers.find((option) => option.id === customerId) ?? null;

  const { data: listEntries = [] } = useQuery({
    queryKey: [
      "invoice-v5",
      "price-list-entries",
      customer?.price_list_id ?? "none",
    ],
    queryFn: () => listPriceListEntries(customer!.price_list_id!),
    enabled: Boolean(customer?.price_list_id),
  });

  const effectiveWarehouseId =
    warehouseId ||
    warehouses.find((store) => store.is_active !== false)?.id ||
    "";

  const { data: stock = [] } = useQuery({
    queryKey: ["invoice-v5", "stock", effectiveWarehouseId],
    queryFn: () => listStock(effectiveWarehouseId || null),
    enabled: Boolean(effectiveWarehouseId),
  });

  const priceListName =
    priceLists.find((list) => list.id === customer?.price_list_id)?.name ??
    null;

  const {
    lines,
    lineTotals,
    totals,
    addLine,
    updateLine,
    removeLine,
    repeatLastLine,
    resetToPriceList,
  } = useInvoiceV5Items({ vatRate, vatEnabled: taxRateDefined });

  const extraDiscount = useMemo(() => {
    if (extraDiscountMode === "percent") {
      const base = totals.subtotal - totals.itemsDiscount;
      return round2((base * extraDiscountValue) / 100);
    }
    return round2(extraDiscountValue);
  }, [
    extraDiscountMode,
    extraDiscountValue,
    totals.itemsDiscount,
    totals.subtotal,
  ]);

  const finalTotals = useMemo(() => {
    const net = round2(
      Math.max(0, totals.subtotal - totals.itemsDiscount - extraDiscount),
    );
    const tax = round2(net * vatRate);
    const total = round2(net + tax);
    return {
      ...totals,
      net,
      tax,
      total,
      remaining: round2(total - totals.paid),
    };
  }, [totals, extraDiscount, vatRate]);

  const credit = useMemo(
    () =>
      evaluateCreditLimit({
        creditLimit: customer?.credit_limit ?? null,
        used: customer?.current_balance ?? 0,
        newAmount: finalTotals.total,
        paymentMethod,
      }),
    [
      customer?.credit_limit,
      customer?.current_balance,
      finalTotals.total,
      paymentMethod,
    ],
  );

  const overStockLines = useMemo(
    () =>
      lines
        .filter(
          (line) => line.available != null && line.quantity > line.available,
        )
        .map((line) => ({
          name: line.name,
          available: line.available ?? 0,
          quantity: line.quantity,
        })),
    [lines],
  );

  const checks = useMemo(
    () =>
      buildReadiness({
        customerName: customer?.name ?? null,
        customerCode: customer?.code ?? null,
        lineCount: lines.length,
        dueDate: dueDate || null,
        dueDateLabel: dateSlash(dueDate),
        overStockLines,
        warehouseName:
          warehouses.find((store) => store.id === effectiveWarehouseId)?.name ??
          null,
        salesRepName:
          salesReps.find((rep) => rep.id === salesRepId)?.full_name ?? null,
        warehousePersistable: persistence.invoiceWarehouse,
        salesRepPersistable: persistence.salesRep,
      }),
    [
      customer?.name,
      customer?.code,
      lines.length,
      dueDate,
      overStockLines,
      warehouses,
      effectiveWarehouseId,
      salesReps,
      salesRepId,
      persistence.invoiceWarehouse,
      persistence.salesRep,
    ],
  );

  const ready = isInvoiceReady(checks);

  // the due date follows the customer's payment terms until it is changed by hand
  useEffect(() => {
    if (dueDateTouched || !customer?.payment_terms_days) return;
    setDueDate(addDaysIso(invoiceDate, customer.payment_terms_days));
  }, [customer?.payment_terms_days, invoiceDate, dueDateTouched]);

  useEffect(() => {
    const preferred = customer?.preferred_payment_method;
    if (!preferred) return;
    const known: PaymentMethodValue[] = [
      "cash",
      "bank_transfer",
      "credit",
      "advance_payment",
      "installment",
    ];
    if (known.includes(preferred as PaymentMethodValue)) {
      setPaymentMethod(preferred as PaymentMethodValue);
    }
  }, [customer?.preferred_payment_method]);

  const handleAddProduct = useCallback(
    (productId: string) => {
      const product = products.find((item) => item.id === productId);
      if (!product) return;
      const entry = listEntries.find((item) => item.product_id === productId);
      const available =
        stock.find((row) => row.product_id === productId)?.quantity ?? null;
      addLine({
        product,
        unit: product.unit,
        available,
        entry,
        listName: priceListName,
      });
    },
    [products, listEntries, stock, priceListName, addLine],
  );

  const jumpTo = useCallback((target: string) => {
    document
      .getElementById(target)
      ?.scrollIntoView({ behavior: "smooth", block: "center" });
  }, []);

  const handleWhatsApp = useCallback(() => {
    shareViaWhatsApp({
      documentNumber: suggestedNumber ?? "فاتورة جديدة",
      customerName: customer?.name ?? "العميل",
      customerPhone: customer?.phone ?? null,
      totalAmount: finalTotals.total,
      documentType: "invoice",
      dueDate: dueDate || null,
      items: lines.map((line, index) => ({
        name: line.name,
        quantity: line.quantity,
        price: lineTotals[index] ?? 0,
      })),
    });
  }, [
    shareViaWhatsApp,
    suggestedNumber,
    customer,
    finalTotals.total,
    dueDate,
    lines,
    lineTotals,
  ]);

  const handleIssue = useCallback(async () => {
    if (!customer) {
      toast({ title: "العميل مطلوب", variant: "destructive" });
      jumpTo("nzv5-customer");
      return;
    }
    if (!lines.length) {
      toast({ title: "أضف صنفًا واحدًا على الأقل", variant: "destructive" });
      jumpTo("nzv5-items");
      return;
    }
    if (!dueDate) {
      toast({ title: "تاريخ الاستحقاق مطلوب", variant: "destructive" });
      jumpTo("nzv5-due");
      return;
    }
    // item 1: a credit or installment invoice over the limit cannot be issued
    if (credit.blocked && !persistence.creditOverrideReason) {
      toast({
        title: "السبب لسه مش بيتحفظ",
        description:
          "عمود credit_override_reason لسه مش موجود — السبب مش هيتحفظ",
        variant: "destructive",
      });
      return;
    }
    if (credit.blocked && !creditReason.trim()) {
      toast({
        title: "الفاتورة تتجاوز حد الائتمان",
        description: "اكتب سبب التجاوز أو رقم الموافقة في الشريط السفلي",
        variant: "destructive",
      });
      return;
    }

    setIssuing(true);
    try {
      const invoiceId = await saveInvoiceWithItems({
        header: {
          customer_id: customer.id,
          payment_method: paymentMethod,
          due_date: dueDate,
          notes: notes.trim() || null,
          // the column does not exist yet, so the key is only added when the
          // screen found it in the schema
          ...(persistence.creditOverrideReason
            ? { credit_override_reason: creditReason.trim() || null }
            : {}),
          // none of the three columns exists yet; each key is added only when
          // the screen found it in the schema, so nothing is sent blindly
          ...(persistence.invoiceWarehouse
            ? { warehouse_id: effectiveWarehouseId || null }
            : {}),
          ...(persistence.salesRep ? { sales_rep_id: salesRepId || null } : {}),
          ...(persistence.customerReference
            ? { customer_reference: customerRef.trim() || null }
            : {}),
          subtotal: round2(finalTotals.subtotal - finalTotals.itemsDiscount),
          discount_amount: round2(finalTotals.itemsDiscount + extraDiscount),
          tax_amount: finalTotals.tax,
          total_amount: finalTotals.total,
          status: "pending",
          payment_status: "pending",
          created_by: user?.id ?? null,
        },
        items: lines.map((line, index) => ({
          product_id: line.productId,
          quantity: line.quantity,
          unit_price: line.unitPrice,
          discount_percentage: line.discountPercentage,
          total_price: lineTotals[index] ?? 0,
        })),
      });
      toast({
        title: "تم حفظ الفاتورة",
        description: suggestedNumber ?? undefined,
      });
      navigate(`/invoices/${invoiceId}`);
    } catch (error) {
      const message =
        error instanceof Error ? error.message : "تعذّر حفظ الفاتورة";
      toast({
        title: "لم تُحفظ الفاتورة",
        description: message,
        variant: "destructive",
      });
    } finally {
      setIssuing(false);
    }
  }, [
    customer,
    lines,
    lineTotals,
    dueDate,
    credit.blocked,
    creditReason,
    persistence.creditOverrideReason,
    persistence.invoiceWarehouse,
    paymentMethod,
    notes,
    internalNotes,
    effectiveWarehouseId,
    salesRepId,
    customerRef,
    finalTotals,
    extraDiscount,
    user?.id,
    toast,
    navigate,
    suggestedNumber,
    jumpTo,
  ]);

  const previewDocument = {
    title: "فاتورة",
    number: suggestedNumber,
    companyName: null,
    lines: lines.map((line, index) => ({
      name: line.name,
      quantity: line.quantity,
      unitPrice: line.unitPrice,
      total: lineTotals[index] ?? 0,
    })),
    total: finalTotals.total,
  };

  return (
    <>
      {!taxRateDefined && (
        <div className="container-wide pt-3">
          <div className="rounded-md border border-warning/30 bg-warning/10 px-4 py-2 text-sm text-warning-text">
            نسبة الضريبة غير محددة لهذه الشركة — الفاتورة هتتحفظ{" "}
            <strong>بدون ضريبة</strong>، والترحيل مقفول لحد ما تحددها من إعدادات
            الشركة.
          </div>
        </div>
      )}
      <InvoiceV5View
        customers={customers}
        customer={customer}
        onCustomerChange={setCustomerId}
        invoiceDate={invoiceDate}
        onInvoiceDateChange={setInvoiceDate}
        dueDate={dueDate}
        onDueDateChange={(value) => {
          setDueDateTouched(true);
          setDueDate(value);
        }}
        warehouses={warehouses}
        warehouseId={effectiveWarehouseId}
        onWarehouseChange={setWarehouseId}
        salesReps={salesReps}
        salesRepId={salesRepId}
        onSalesRepChange={setSalesRepId}
        customerRef={customerRef}
        onCustomerRefChange={setCustomerRef}
        paymentMethod={paymentMethod}
        onPaymentMethodChange={setPaymentMethod}
        credit={credit}
        balanceAfter={round2(
          (customer?.current_balance ?? 0) +
            (paymentMethod === "credit" || paymentMethod === "installment"
              ? finalTotals.total
              : 0),
        )}
        lastPaymentLabel={
          customer?.preferred_payment_method
            ? `آخر طريقة دفع: ${customer.preferred_payment_method === "cash" ? "نقدي" : customer.preferred_payment_method}`
            : null
        }
        lines={lines}
        lineTotals={lineTotals}
        products={products}
        priceListName={priceListName}
        onAdd={handleAddProduct}
        onUpdate={updateLine}
        onRemove={removeLine}
        onRepeatLast={repeatLastLine}
        onResetPrice={resetToPriceList}
        notes={notes}
        onNotesChange={setNotes}
        internalNotes={internalNotes}
        onInternalNotesChange={setInternalNotes}
        templates={templates}
        onUseTemplate={(template) =>
          setNotes((current) => appendTemplate(current, template))
        }
        totals={finalTotals}
        extraDiscountMode={extraDiscountMode}
        extraDiscountValue={extraDiscountValue}
        onExtraDiscountModeChange={setExtraDiscountMode}
        onExtraDiscountValueChange={setExtraDiscountValue}
        vatRate={vatRate}
        overStockCount={overStockLines.length}
        warehouseName={
          warehouses.find((store) => store.id === effectiveWarehouseId)?.name ??
          null
        }
        checks={checks}
        onJump={jumpTo}
        ready={ready}
        creditReason={creditReason}
        onReasonChange={setCreditReason}
        reasonPersistenceAvailable={persistence.creditOverrideReason}
        warehousePersistenceAvailable={persistence.invoiceWarehouse}
        salesRepPersistenceAvailable={persistence.salesRep}
        customerReferencePersistenceAvailable={persistence.customerReference}
        onWhatsApp={handleWhatsApp}
        onPreview={() => setPreviewOpen(true)}
        onIssue={handleIssue}
        issuing={issuing}
        suggestedNumber={suggestedNumber}
        onCancel={() => navigate("/invoices")}
        preview={
          <Dialog open={previewOpen} onOpenChange={setPreviewOpen}>
            <DialogContent className="max-w-4xl">
              <DialogHeader>
                <DialogTitle>معاينة A4</DialogTitle>
              </DialogHeader>
              {pdfProfile ? (
                <LivePreviewPanel
                  profile={pdfProfile}
                  height={720}
                  document={previewDocument}
                />
              ) : (
                <p className="text-sm text-muted-foreground">
                  ملف الطباعة لسه بيتحمّل...
                </p>
              )}
            </DialogContent>
          </Dialog>
        }
      />
    </>
  );
}
