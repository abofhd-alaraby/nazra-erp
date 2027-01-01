import { useEffect, useRef, useState } from "react";
import { useQueryClient, useQuery } from "@tanstack/react-query";
import {
  ResponsiveDialog as Dialog,
  ResponsiveDialogContent as DialogContent,
  ResponsiveDialogHeader as DialogHeader,
  ResponsiveDialogTitle as DialogTitle,
} from "@/components/ui/responsive-dialog";
import { Button } from "@/components/ui/button";
import { Printer } from "@/ui/icons";
import { toast as sonnerToast } from "sonner";
import { useAuth } from "@/hooks/useAuth";
import {
  invoiceFormSchema,
  invoiceItemSchema,
  type InvoiceFormData,
} from "@/lib/validations";
import { validateInvoice, getErrorMessage } from "@/lib/api/secureOperations";
import { saveInvoiceWithItems } from "@/lib/services/invoiceService";
import { customerRepository } from "@/application/queries/customers";
import { settingsRepository } from "@/lib/repositories/settingsRepository";
import { productRepository } from "@/application/queries/products";
import { queryKeys } from "@/lib/queryKeys";
import { useInvoiceItems } from "./useInvoiceItems";
import {
  findBelowCostLines,
  type BelowCostLine,
} from "@/lib/pricing/belowCost";
import { evaluateCreditLimit } from "@/lib/invoices/creditLimit";
import { BelowCostConfirmDialog } from "./BelowCostConfirmDialog";
import { useFormDraft } from "@/hooks/useFormDraft";
import { useSaveShortcut } from "@/hooks/forms/useSaveShortcut";
import { useUnsavedChangesGuard } from "@/hooks/forms/useUnsavedChangesGuard";
import { scrollToFirstError } from "@/lib/forms/scrollToFirstError";
import { DraftRestoreBanner } from "@/components/shared/forms/DraftRestoreBanner";
import { UnsavedChangesDialog } from "@/components/shared/forms/UnsavedChangesDialog";
import { StickyTotalsBar } from "@/components/shared/forms/StickyTotalsBar";
import InvoiceFormHeader from "./InvoiceFormHeader";
import { InvoiceItemsTable } from "./InvoiceItemsTable";
import { InvoiceTotalsSection } from "./InvoiceTotalsSection";
import InvoiceValidation from "./InvoiceValidation";
import { AdaptiveContainer } from "@/components/mobile/AdaptiveContainer";
import { FullScreenForm } from "@/components/mobile/FullScreenForm";
import { useFormWizard } from "@/hooks/useFormWizard";
import { LivePreviewPanel } from "@/components/settings/ExportCenter/LivePreviewPanel";
import { useLivePreviewProfile } from "@/components/settings/ExportCenter/useLivePreviewProfile";
import { InvoicePrintView } from "@/components/print/InvoicePrintView";
import { useFormDialog } from "@/hooks/useFormDialog";
import { useCashRegisters } from "@/hooks/treasury";
import { useMutationToast } from "@/hooks/useMutationToast";
import type { Database } from "@/integrations/supabase/types";

type Invoice = Database["public"]["Tables"]["invoices"]["Row"];

interface InvoiceFormDialogProps {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  invoice?: Invoice | null;
  prefillCustomerId?: string;
}

const InvoiceFormDialog = ({
  open,
  onOpenChange,
  invoice,
  prefillCustomerId,
}: InvoiceFormDialogProps) => {
  const { user } = useAuth();
  const queryClient = useQueryClient();
  const [isValidating, setIsValidating] = useState(false);
  const [lastSavedId, setLastSavedId] = useState<string | null>(
    invoice?.id ?? null,
  );
  const [printOpen, setPrintOpen] = useState(false);
  const { profile: pdfProfile } = useLivePreviewProfile();

  const { data: customers = [] } = useQuery({
    queryKey: queryKeys.customers.list({ active: true, safe: true }),
    queryFn: () => customerRepository.findActiveSafe(),
  });

  const { data: products = [] } = useQuery({
    queryKey: queryKeys.products.list({ active: true }),
    queryFn: () => productRepository.findActive(),
  });

  // a cash invoice records its receipt in a drawer, so the header offers the active ones
  const { data: registers = [] } = useCashRegisters();

  const { data: companySettings } = useQuery({
    queryKey: ["company-settings"],
    queryFn: () => settingsRepository.getCompany(),
  });

  const {
    items,
    subtotal,
    addItem,
    updateItem,
    removeItem,
    loadItems,
    resetItems,
  } = useInvoiceItems(products);

  const isEditingEntity = !!invoice;
  const toastHandlers = useMutationToast({
    successTitle: isEditingEntity
      ? "تم تحديث الفاتورة بنجاح"
      : "تم إنشاء الفاتورة بنجاح",
    successDescription: "يمكنك الآن طباعة PDF",
  });

  const { form, isEditing, isSubmitting, submit } = useFormDialog<
    InvoiceFormData,
    Invoice,
    InvoiceFormData
  >({
    schema: invoiceFormSchema,
    entity: invoice,
    toValues: (e) =>
      e
        ? {
            customer_id: e.customer_id,
            payment_method:
              e.payment_method as InvoiceFormData["payment_method"],
            cash_register_id: "",
            due_date: e.due_date || "",
            notes: e.notes || "",
            internal_notes:
              ((e as Record<string, unknown>).internal_notes as string) || "",
            discount_amount: Number(e.discount_amount) || 0,
            tax_amount: Number(e.tax_amount) || 0,
            credit_override_reason: "",
          }
        : {
            customer_id: prefillCustomerId || "",
            payment_method: "cash",
            cash_register_id: "",
            due_date: "",
            notes: "",
            internal_notes: "",
            discount_amount: 0,
            tax_amount: 0,
            credit_override_reason: "",
          },
    toPayload: (v) => v,
    // Pre-MUTATE discipline: validate → server-validate (if creating) → transform → submit.
    mutationFn: async (data, { isEditing }) => {
      // 1. VALIDATE (items)
      if (items.length === 0) throw new Error("يجب إضافة منتج واحد على الأقل");
      for (const item of items) {
        if (!item.product_id) throw new Error("يجب اختيار منتج لكل صف");
        const result = invoiceItemSchema.safeParse(item);
        if (!result.success) throw new Error(result.error.issues[0].message);
      }

      const discountAmount = data.discount_amount || 0;
      const taxAmount = data.tax_amount || 0;
      const total = subtotal - discountAmount + taxAmount;

      // 2. SERVER-VALIDATE (only on create)
      if (!isEditing) {
        setIsValidating(true);
        try {
          const validation = await validateInvoice({
            customer_id: data.customer_id,
            total_amount: total,
            payment_method: data.payment_method,
            items: items.map((it) => ({
              product_id: it.product_id,
              quantity: it.quantity,
              unit_price: it.unit_price,
            })),
          });
          if (!validation.valid)
            throw new Error(
              getErrorMessage(
                validation.code || "",
                validation.error || "فشل التحقق من الفاتورة",
              ),
            );
        } finally {
          setIsValidating(false);
        }
      }

      // 3. TRANSFORM
      const headerData = {
        customer_id: data.customer_id,
        invoice_number: invoice?.invoice_number, // assigned by the DB: next_doc_number()
        payment_method: data.payment_method,
        cash_register_id: data.cash_register_id || null,
        due_date: data.due_date || null,
        notes: data.notes?.trim() || null,
        internal_notes:
          [
            data.internal_notes?.trim(),
            data.credit_override_reason?.trim()
              ? `سبب تجاوز حد الائتمان: ${data.credit_override_reason.trim()}`
              : null,
          ]
            .filter(Boolean)
            .join(" | ") || null,
        subtotal,
        discount_amount: discountAmount,
        tax_amount: taxAmount,
        total_amount: total,
        status: "pending" as const,
        payment_status: "pending" as const,
        created_by: user?.id || null,
      };
      const itemsPayload = items.map((item) => ({
        product_id: item.product_id,
        quantity: item.quantity,
        unit_price: item.unit_price,
        discount_percentage: item.discount_percentage,
        total_price: item.total_price,
      }));

      // 4. SUBMIT
      const savedId = await saveInvoiceWithItems({
        id: isEditing ? invoice!.id : undefined,
        header: headerData,
        items: itemsPayload,
      });
      setLastSavedId(savedId ?? invoice?.id ?? null);
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: queryKeys.invoices.all });
      clearDraft();
      form.reset(form.getValues(), { keepValues: true }); // mark pristine
      toastHandlers.onSuccess();
    },
    onError: toastHandlers.onError,
  });

  const {
    register,
    setValue,
    watch,
    formState: { errors, isDirty },
  } = form;

  const wizard = useFormWizard({ totalSteps: 3 });
  const formData = watch();
  const { hasDraft, restoreDraft, clearDraft } = useFormDraft({
    key: `invoice_${invoice?.id || "new"}`,
    data: formData,
    enabled: !isEditing,
  });

  // Draft restore: user chooses via banner (decision 345)
  const showDraftBanner = hasDraft && !isEditing && open;
  const handleRestoreDraft = () => {
    const draft = restoreDraft();
    if (draft) form.reset(draft);
  };

  // Leave-protection, Ctrl+S, jump to first error (decisions 287, 340, 353)
  const formRef = useRef<HTMLFormElement>(null);
  const hasUnsaved =
    open && !isSubmitting && (isDirty || (items.length > 0 && !lastSavedId));
  const guard = useUnsavedChangesGuard(hasUnsaved, () => onOpenChange(false));
  // Decision 356: orange warning + confirmation before selling below cost
  const belowCostConfirmed = useRef(false);
  const [belowCost, setBelowCost] = useState<BelowCostLine[] | null>(null);
  const gatedSubmit = async (e?: React.FormEvent) => {
    // v5 item 9: an over-limit credit/installment invoice cannot be issued without a reason
    const creditNow = evaluateCreditLimit({
      creditLimit:
        customers.find((c) => c.id === form.getValues("customer_id"))
          ?.credit_limit ?? null,
      used:
        customers.find((c) => c.id === form.getValues("customer_id"))
          ?.current_balance ?? 0,
      newAmount:
        subtotal -
        (form.getValues("discount_amount") || 0) +
        (form.getValues("tax_amount") || 0),
      paymentMethod: form.getValues("payment_method"),
    });
    if (
      creditNow.blocked &&
      !String(form.getValues("credit_override_reason") ?? "").trim()
    ) {
      e?.preventDefault();
      sonnerToast.error(
        "الفاتورة تتجاوز حد الائتمان — اكتب سبب التجاوز أو رقم الموافقة",
      );
      scrollToFirstError(formRef.current ?? document);
      return;
    }
    if (!belowCostConfirmed.current) {
      const lines = findBelowCostLines(items, products);
      if (lines.length > 0) {
        e?.preventDefault();
        setBelowCost(lines);
        return;
      }
    }
    belowCostConfirmed.current = false;
    await submit(e);
  };
  // Focus the first field that failed, after React has painted the error
  // markers (plan item 7). A timeout lost the race with the dialog's focus
  // trap; an effect runs after the DOM is committed.
  const [errorFocusTick, setErrorFocusTick] = useState(0);
  useEffect(() => {
    if (!errorFocusTick) return;
    formRef.current
      ?.querySelector<HTMLElement>('[aria-invalid="true"]')
      ?.focus();
  }, [errorFocusTick]);

  const handleSubmit = async (e?: React.FormEvent) => {
    await gatedSubmit(e);
    const n = scrollToFirstError(formRef.current ?? document);
    // The invalid markers are painted after this handler runs, so the count
    // here is usually 0 even when the form is invalid. Bump the tick anyway
    // and let the effect above focus the first field once React has painted.
    setErrorFocusTick((t) => t + 1);
    if (n > 0) sonnerToast.error(`يوجد ${n} حقل يحتاج إلى استكمال`);
  };
  useSaveShortcut(
    () => formRef.current?.requestSubmit(),
    open && !isSubmitting,
  );

  // Items state sync (external — line items intentionally outside useFormDialog per Batch 2 rule)
  useEffect(() => {
    if (invoice) loadItems(invoice.id);
    else resetItems();
    wizard.reset();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [invoice]);

  const discountAmount = watch("discount_amount") || 0;
  const taxAmount = watch("tax_amount") || 0;
  const total = subtotal - discountAmount + taxAmount;

  const previewDoc = {
    title: "فاتورة",
    number: invoice?.invoice_number ?? null,
    companyName: companySettings?.company_name ?? null,
    lines: items
      .filter((it) => it.product_id)
      .map((it) => ({
        name: it.product_name,
        quantity: it.quantity,
        unitPrice: it.unit_price,
        total: it.total_price,
      })),
    total,
  };

  // ─── Wizard steps ────
  const Step1Header = (
    <InvoiceFormHeader
      customers={customers}
      registers={registers}
      isEditing={isEditing}
      total={total}
      watch={watch}
      setValue={setValue}
      register={register}
      errors={errors}
    />
  );
  const Step2Items = (
    <InvoiceItemsTable
      items={items}
      products={products}
      onAddItem={addItem}
      onUpdateItem={updateItem}
      onRemoveItem={removeItem}
    />
  );
  const canPrint = Boolean(lastSavedId) && !isDirty && !isSubmitting;
  const printButton = (
    <Button
      type="button"
      variant="outline"
      size="sm"
      disabled={!canPrint}
      onClick={() => setPrintOpen(true)}
      title={canPrint ? "طباعة PDF بعد الحفظ" : "احفظ الفاتورة أولاً"}
    >
      <Printer className="h-4 w-4 ms-2" />
      طباعة PDF
    </Button>
  );

  const Step3Totals = (
    <div className="space-y-6">
      <InvoiceTotalsSection
        subtotal={subtotal}
        total={total}
        register={register}
      />
      <div className="hidden lg:block">
        <LivePreviewPanel
          profile={pdfProfile}
          height={420}
          document={previewDoc}
        />
      </div>
      <div className="flex justify-between items-center gap-2">
        {printButton}
        <InvoiceValidation
          isValidating={isValidating}
          isPending={isSubmitting}
          isEditing={isEditing}
          onCancel={() => onOpenChange(false)}
        />
      </div>
    </div>
  );

  const wizardSteps = [
    { title: "بيانات العميل", content: Step1Header },
    { title: "المنتجات", content: Step2Items },
    { title: "المجاميع والحفظ", content: Step3Totals },
  ];

  const desktopForm = (
    <Dialog
      open={open}
      onOpenChange={(o) => (o ? onOpenChange(true) : guard.requestClose())}
    >
      <DialogContent className="max-w-4xl max-h-[90vh] overflow-y-auto">
        <DialogHeader>
          <DialogTitle>
            {isEditing ? "تعديل الفاتورة" : "فاتورة جديدة"}
          </DialogTitle>
        </DialogHeader>
        <form
          ref={formRef}
          onSubmit={handleSubmit}
          onKeyDown={(e) => {
            // Enter moves to the next field instead of sending the invoice;
            // Ctrl+Enter is the send. Escape is the dialog's own close and
            // keeps the draft (plan item 7 - keyboard on the entry screen).
            if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) {
              e.preventDefault();
              formRef.current?.requestSubmit();
              return;
            }
            if (e.key !== "Enter") return;
            const target = e.target as HTMLElement;
            if (
              target.tagName === "TEXTAREA" ||
              target.getAttribute("role") === "combobox"
            )
              return;
            if (target.tagName !== "INPUT" && target.tagName !== "SELECT")
              return;
            const fields = Array.from(
              e.currentTarget.querySelectorAll<HTMLElement>(
                'input, select, textarea, button[type="submit"]',
              ),
            ).filter(
              (el) => !el.hasAttribute("disabled") && el.offsetParent !== null,
            );
            const at = fields.indexOf(target);
            if (at === -1 || at === fields.length - 1) return;
            e.preventDefault();
            fields[at + 1]?.focus();
          }}
          className="space-y-6"
        >
          {showDraftBanner && (
            <DraftRestoreBanner
              onRestore={handleRestoreDraft}
              onDiscard={clearDraft}
            />
          )}
          {Step1Header}
          {Step2Items}
          <InvoiceTotalsSection
            subtotal={subtotal}
            total={total}
            register={register}
          />
          <div className="hidden lg:block">
            <LivePreviewPanel
              profile={pdfProfile}
              height={420}
              document={previewDoc}
            />
          </div>
          <div className="flex justify-between items-center gap-2">
            {printButton}
            <InvoiceValidation
              isValidating={isValidating}
              isPending={isSubmitting}
              isEditing={isEditing}
              onCancel={guard.requestClose}
            />
          </div>
          <StickyTotalsBar total={total} remaining={total} />
        </form>
      </DialogContent>
    </Dialog>
  );

  const mobileForm = (
    <FullScreenForm
      open={open}
      onOpenChange={onOpenChange}
      title={isEditing ? "تعديل الفاتورة" : "فاتورة جديدة"}
      steps={wizardSteps}
      activeStep={wizard.currentStep}
      onNext={wizard.nextStep}
      onPrev={wizard.prevStep}
      onSubmit={gatedSubmit}
      progress={wizard.progress}
      isSubmitting={isSubmitting || isValidating}
      submitLabel={isEditing ? "تحديث" : "إنشاء"}
    />
  );

  return (
    <>
      <AdaptiveContainer desktop={desktopForm} mobile={mobileForm} />
      <BelowCostConfirmDialog
        lines={belowCost}
        onCancel={() => setBelowCost(null)}
        onConfirm={() => {
          setBelowCost(null);
          belowCostConfirmed.current = true;
          if (formRef.current) formRef.current.requestSubmit();
          else void gatedSubmit();
        }}
      />
      <UnsavedChangesDialog
        open={guard.confirmOpen}
        onOpenChange={guard.setConfirmOpen}
        onConfirm={guard.confirmLeave}
      />
      {lastSavedId && (
        <InvoicePrintView
          invoiceId={lastSavedId}
          open={printOpen}
          onOpenChange={setPrintOpen}
        />
      )}
    </>
  );
};

export default InvoiceFormDialog;
