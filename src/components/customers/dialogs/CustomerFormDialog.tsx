import { formatMoney } from "@/lib/format";
import { useEffect, useState, useRef } from "react";
import { useForm, FormProvider } from "react-hook-form";
import { zodResolver } from "@hookform/resolvers/zod";
import { useMutation, useQueryClient, useQuery } from "@tanstack/react-query";
import { customerRepository } from "@/application/queries/customers";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import { Button } from "@/components/ui/button";
import { Separator } from "@/components/ui/separator";
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@/components/ui/alert-dialog";
import { useToast } from "@/hooks/use-toast";
import { PHONE_INVALID_MESSAGE } from "@/lib/validations";
import { getSafeErrorMessage, logErrorSafely } from "@/lib/errorHandler";
import { customerSchema, type CustomerFormData } from "@/lib/validations";
import {
  verifyPermissionOnServer,
  verifyFinancialLimit,
} from "@/lib/api/secureOperations";
import type { Database } from "@/integrations/supabase/types";
import { User, Phone, MapPin, Wallet, AlertTriangle } from "@/ui/icons";
import { AdaptiveContainer } from "@/components/mobile/AdaptiveContainer";
import { FullScreenForm } from "@/components/mobile/FullScreenForm";
import { useFormWizard } from "@/hooks/useFormWizard";
import { useFormDraft } from "@/hooks/useFormDraft";
import { useDuplicateCheck } from "@/hooks/customers/useDuplicateCheck";
import { Alert, AlertDescription } from "@/components/ui/alert";
import type { Path } from "react-hook-form";

// Sub-components
import CustomerFormBasicInfo from "@/components/customers/form/CustomerFormBasicInfo";
import CustomerFormContact from "@/components/customers/form/CustomerFormContact";
import CustomerFormLocation from "@/components/customers/form/CustomerFormLocation";
import CustomerFormFinancial from "@/components/customers/form/CustomerFormFinancial";
import { SURFACE_TONE_CLASS } from "@/ui/composites";

type Customer = Database["public"]["Tables"]["customers"]["Row"];
type CustomerCategory =
  Database["public"]["Tables"]["customer_categories"]["Row"];

interface CustomerFormDialogProps {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  customer?: Customer | null;
}

const SectionHeader = ({
  icon: Icon,
  title,
}: {
  icon: React.ElementType;
  title: string;
}) => (
  <div className="flex items-center gap-2 pt-4 pb-2">
    <Icon className="h-4 w-4 text-primary" />
    <h3 className="text-sm font-semibold text-primary">{title}</h3>
    <Separator className="flex-1" />
  </div>
);

const WIZARD_STEP_FIELDS: Record<number, Path<CustomerFormData>[]> = {
  0: ["name", "customer_type", "vip_level"],
  1: ["phone", "email"],
  2: ["governorate", "city"],
  3: ["credit_limit", "discount_percentage"],
};

const defaultValues: CustomerFormData = {
  name: "",
  customer_type: "individual",
  vip_level: "regular",
  phone: "",
  phone2: "",
  email: "",
  tax_number: "",
  credit_limit: 0,
  category_id: "",
  notes: "",
  is_active: true,
  governorate: "",
  city: "",
  discount_percentage: 0,
  contact_person: "",
  contact_person_role: "",
  payment_terms_days: 0,
  preferred_payment_method: "",
  facebook_url: "",
  website_url: "",
};

const CustomerFormDialog = ({
  open,
  onOpenChange,
  customer,
}: CustomerFormDialogProps) => {
  const { toast } = useToast();
  const queryClient = useQueryClient();
  const isEditing = !!customer;

  const { data: categories = [] } = useQuery({
    queryKey: ["customer-categories"],
    queryFn: () => customerRepository.findCategories(),
  });

  const methods = useForm<CustomerFormData>({
    resolver: zodResolver(customerSchema),
    defaultValues,
  });

  const {
    reset,
    handleSubmit,
    watch,
    trigger,
    setError,
    formState: { isDirty },
  } = methods;

  const [unsavedWarningOpen, setUnsavedWarningOpen] = useState(false);
  const pendingCloseRef = useRef(false);

  const handleOpenChange = (nextOpen: boolean) => {
    if (!nextOpen && isDirty) {
      setUnsavedWarningOpen(true);
      pendingCloseRef.current = true;
      return;
    }
    onOpenChange(nextOpen);
  };

  const clearDraftRef = useRef<(() => void) | null>(null);

  const confirmDiscard = () => {
    setUnsavedWarningOpen(false);
    pendingCloseRef.current = false;
    reset(defaultValues);
    clearDraftRef.current?.();
    onOpenChange(false);
  };

  const customerType = watch("customer_type");
  const watchedName = watch("name");
  const watchedPhone = watch("phone");

  const { nameDuplicates, phoneDuplicates } = useDuplicateCheck(
    watchedName,
    watchedPhone || "",
    customer?.id,
  );

  const duplicateWarning =
    nameDuplicates.length > 0 || phoneDuplicates.length > 0 ? (
      <Alert variant="default" className="border-warning/30 bg-warning/10">
        <AlertTriangle
          className={`h-4 w-4 ${SURFACE_TONE_CLASS.warning.text}`}
        />
        <AlertDescription
          className={`text-xs ${SURFACE_TONE_CLASS.warning.text}`}
        >
          {nameDuplicates.length > 0 && (
            <p>
              ⚠️ يوجد عميل مشابه بالاسم:{" "}
              {nameDuplicates.map((d) => d.name).join("، ")}
            </p>
          )}
          {phoneDuplicates.length > 0 && (
            <p>
              ⚠️ رقم الهاتف مسجل لدى:{" "}
              {phoneDuplicates.map((d) => d.name).join("، ")}
            </p>
          )}
        </AlertDescription>
      </Alert>
    ) : null;

  const wizard = useFormWizard<CustomerFormData>({
    totalSteps: 4,
    stepFields: WIZARD_STEP_FIELDS,
    trigger,
  });

  const formData = watch();
  const { hasDraft, restoreDraft, clearDraft } = useFormDraft({
    key: `customer_${customer?.id || "new"}`,
    data: formData,
    enabled: !isEditing,
  });
  clearDraftRef.current = clearDraft;

  useEffect(() => {
    if (hasDraft && !isEditing && open) {
      const draft = restoreDraft();
      if (draft) {
        toast({
          title: "تم استعادة المسودة",
          description: "تم استرجاع بيانات العميل المحفوظة",
        });
        reset(draft);
      }
    }
  }, [hasDraft, isEditing, open]);

  useEffect(() => {
    if (customer) {
      reset({
        name: customer.name,
        customer_type: customer.customer_type,
        vip_level: customer.vip_level,
        phone: customer.phone || "",
        phone2: customer.phone2 || "",
        email: customer.email || "",
        tax_number: customer.tax_number || "",
        credit_limit: Number(customer.credit_limit) || 0,
        category_id: customer.category_id || "",
        notes: customer.notes || "",
        is_active: customer.is_active ?? true,
        governorate: customer.governorate || "",
        city: customer.city || "",
        discount_percentage: Number(customer.discount_percentage) || 0,
        contact_person: customer.contact_person || "",
        contact_person_role: customer.contact_person_role || "",
        payment_terms_days: Number(customer.payment_terms_days) || 0,
        preferred_payment_method: customer.preferred_payment_method || "",
        facebook_url: customer.facebook_url || "",
        website_url: customer.website_url || "",
      });
    } else {
      reset(defaultValues);
    }
    wizard.reset();
  }, [customer, reset]);

  const mutation = useMutation({
    mutationFn: async (data: CustomerFormData) => {
      const sanitize = (val: string | undefined | null) =>
        val
          ?.trim()
          .replace(
            /[\u061C\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]/g,
            "",
          ) || null;

      const payload: Database["public"]["Tables"]["customers"]["Insert"] = {
        name: sanitize(data.name) || data.name.trim(),
        customer_type: data.customer_type,
        vip_level: data.vip_level,
        phone: sanitize(data.phone),
        phone2: sanitize(data.phone2),
        email: data.email?.trim().toLowerCase() || null,
        tax_number: sanitize(data.tax_number),
        credit_limit: data.credit_limit,
        category_id: data.category_id || null,
        notes: sanitize(data.notes),
        is_active: data.is_active,
        governorate: sanitize(data.governorate),
        city: sanitize(data.city),
        discount_percentage: data.discount_percentage || 0,
        contact_person: sanitize(data.contact_person),
        contact_person_role: sanitize(data.contact_person_role),
        payment_terms_days: data.payment_terms_days || 0,
        preferred_payment_method: data.preferred_payment_method || null,
        facebook_url: sanitize(data.facebook_url),
        website_url: sanitize(data.website_url),
      };

      if (isEditing) {
        await customerRepository.update(customer.id, payload);
      } else {
        await customerRepository.create(payload);
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ["customers"] });
      queryClient.invalidateQueries({ queryKey: ["customer", customer?.id] });
      clearDraft();
      toast({
        title: isEditing ? "تم تحديث العميل بنجاح" : "تم إضافة العميل بنجاح",
      });
      onOpenChange(false);
    },
    onError: (error) => {
      logErrorSafely("CustomerFormDialog", error);
      const msg = error instanceof Error ? error.message : "";
      if (msg.includes("رقم الهاتف") || /phone/i.test(msg)) {
        setError(
          "phone",
          { type: "server", message: PHONE_INVALID_MESSAGE },
          { shouldFocus: true },
        );
        return;
      }
      toast({
        title: "حدث خطأ",
        description: getSafeErrorMessage(error),
        variant: "destructive",
      });
    },
  });

  const onSubmit = async (data: CustomerFormData) => {
    const action = isEditing ? "edit" : "create";
    const hasPermission = await verifyPermissionOnServer("customers", action);
    if (!hasPermission) {
      toast({
        title: "غير مصرح",
        description: `ليس لديك صلاحية ${isEditing ? "تعديل" : "إضافة"} العملاء`,
        variant: "destructive",
      });
      return;
    }
    if (data.credit_limit && data.credit_limit > 0) {
      const creditAllowed = await verifyFinancialLimit(
        "credit",
        data.credit_limit,
      );
      if (!creditAllowed) {
        toast({
          title: "تجاوز الحد المسموح",
          description: `الحد الائتماني (${formatMoney(data.credit_limit)}) يتجاوز الحد المسموح لك`,
          variant: "destructive",
        });
        return;
      }
    }
    mutation.mutate(data);
  };

  // Wizard steps for mobile
  const wizardSteps = [
    {
      title: "المعلومات الأساسية",
      content: (
        <>
          {duplicateWarning}
          <SectionHeader icon={User} title="المعلومات الأساسية" />
          <CustomerFormBasicInfo categories={categories} />
        </>
      ),
    },
    {
      title: "معلومات الاتصال",
      content: (
        <>
          <SectionHeader icon={Phone} title="معلومات الاتصال" />
          <CustomerFormContact showCompanyFields={customerType === "company"} />
        </>
      ),
    },
    {
      title: "الموقع الجغرافي",
      content: (
        <>
          <SectionHeader icon={MapPin} title="الموقع الجغرافي" />
          <CustomerFormLocation />
        </>
      ),
    },
    {
      title: "المالي والملاحظات",
      content: (
        <>
          <SectionHeader icon={Wallet} title="المعلومات المالية" />
          <CustomerFormFinancial />
        </>
      ),
    },
  ];

  const unsavedDialog = (
    <AlertDialog open={unsavedWarningOpen} onOpenChange={setUnsavedWarningOpen}>
      <AlertDialogContent>
        <AlertDialogHeader>
          <AlertDialogTitle>بيانات غير محفوظة</AlertDialogTitle>
          <AlertDialogDescription>
            لديك تغييرات لم يتم حفظها. هل تريد تجاهلها؟
          </AlertDialogDescription>
        </AlertDialogHeader>
        <AlertDialogFooter>
          <AlertDialogCancel>متابعة التعديل</AlertDialogCancel>
          <AlertDialogAction
            onClick={confirmDiscard}
            className="bg-destructive text-destructive-foreground hover:bg-destructive/90"
          >
            تجاهل التغييرات
          </AlertDialogAction>
        </AlertDialogFooter>
      </AlertDialogContent>
    </AlertDialog>
  );

  const desktopForm = (
    <FormProvider {...methods}>
      {unsavedDialog}
      <Dialog open={open} onOpenChange={handleOpenChange}>
        <DialogContent
          className="max-w-2xl max-h-[90vh] overflow-y-auto"
          onInteractOutside={(e) => {
            if (isDirty) {
              e.preventDefault();
              setUnsavedWarningOpen(true);
            }
          }}
          onEscapeKeyDown={(e) => {
            if (isDirty) {
              e.preventDefault();
              setUnsavedWarningOpen(true);
            }
          }}
        >
          <DialogHeader>
            <DialogTitle>
              {isEditing ? "تعديل العميل" : "إضافة عميل جديد"}
            </DialogTitle>
            <DialogDescription>
              أدخل بيانات العميل الأساسية ووسائل التواصل والمعلومات التجارية
              المصرح بها.
            </DialogDescription>
          </DialogHeader>
          <form onSubmit={handleSubmit(onSubmit)} className="space-y-2">
            {duplicateWarning}
            <SectionHeader icon={User} title="المعلومات الأساسية" />
            <CustomerFormBasicInfo categories={categories} />
            <SectionHeader icon={Phone} title="معلومات الاتصال" />
            <CustomerFormContact
              showCompanyFields={customerType === "company"}
              idPrefix="desktop"
            />
            <SectionHeader icon={MapPin} title="الموقع الجغرافي" />
            <CustomerFormLocation />
            <SectionHeader icon={Wallet} title="المعلومات المالية" />
            <CustomerFormFinancial />
            <div className="flex justify-end gap-3 pt-4">
              <Button
                type="button"
                variant="outline"
                onClick={() => handleOpenChange(false)}
              >
                إلغاء
              </Button>
              <Button type="submit" disabled={mutation.isPending}>
                {mutation.isPending
                  ? "جاري الحفظ..."
                  : isEditing
                    ? "تحديث"
                    : "إضافة"}
              </Button>
            </div>
          </form>
        </DialogContent>
      </Dialog>
    </FormProvider>
  );

  const mobileForm = (
    <FormProvider {...methods}>
      {unsavedDialog}
      <FullScreenForm
        open={open}
        onOpenChange={handleOpenChange}
        title={isEditing ? "تعديل العميل" : "إضافة عميل جديد"}
        steps={wizardSteps}
        activeStep={wizard.currentStep}
        onNext={wizard.nextStep}
        onPrev={wizard.prevStep}
        onSubmit={handleSubmit(onSubmit)}
        progress={wizard.progress}
        isSubmitting={mutation.isPending}
        submitLabel={isEditing ? "تحديث" : "إضافة"}
      />
    </FormProvider>
  );

  return <AdaptiveContainer desktop={desktopForm} mobile={mobileForm} />;
};

export default CustomerFormDialog;
