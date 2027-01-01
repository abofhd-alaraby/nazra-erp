import { memo } from "react";
import { UseFormWatch, UseFormSetValue, FieldErrors } from "react-hook-form";
import { Label } from "@/components/ui/label";
import { Input } from "@/components/ui/input";
import { Textarea } from "@/components/ui/textarea";
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select";
import type { Database } from "@/integrations/supabase/types";
import { InvoiceFormData } from "@/lib/validations";
import {
  evaluateCreditLimit,
  type CreditLimitResult,
} from "@/lib/invoices/creditLimit";

type Customer = Database["public"]["Tables"]["customers"]["Row"];

interface InvoiceFormHeaderProps {
  customers: Customer[];
  registers?: Array<{ id: string; name: string; is_active: boolean | null }>;
  /** the register is chosen when the receipt is created, so it is not shown on an edit */
  isEditing?: boolean;
  /** invoice total before save, used by the credit-limit card */
  total?: number;
  watch: UseFormWatch<InvoiceFormData>;
  setValue: UseFormSetValue<InvoiceFormData>;
  register: ReturnType<
    typeof import("react-hook-form").useForm<InvoiceFormData>
  >["register"];
  errors: FieldErrors<InvoiceFormData>;
}

const paymentMethods = [
  { value: "cash", label: "نقدي" },
  { value: "bank_transfer", label: "تحويل بنكي" },
  { value: "credit", label: "آجل" },
  { value: "advance_payment", label: "دفعة مقدمة" },
  { value: "installment", label: "تقسيط" },
] as const;

const money = (n: number) =>
  n.toLocaleString("ar-EG", {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  });

function CreditLimitCard({
  credit,
  register,
  errors,
}: {
  credit: CreditLimitResult;
  register: InvoiceFormHeaderProps["register"];
  errors: FieldErrors<InvoiceFormData>;
}) {
  if (credit.limit == null || credit.state === "ok") return null;

  const blocked = credit.blocked;
  const tone = blocked
    ? "border-destructive/40 bg-destructive/5"
    : "border-amber-500/40 bg-amber-500/5";
  const title = blocked
    ? "الفاتورة تتجاوز حد الائتمان — الإصدار موقوف"
    : "تجاوز حد الائتمان — تنبيه فقط";

  return (
    <div className={`rounded-lg border p-3 space-y-2 ${tone}`}>
      <p
        className={`text-sm font-medium ${blocked ? "text-destructive" : "text-amber-700"}`}
      >
        {title}
      </p>
      <p className="text-xs text-muted-foreground">
        الحد {money(credit.limit)} · المستخدم {money(credit.used)} · المتوقع بعد
        الفاتورة {money(credit.projected)} ({credit.percent}%) · الزيادة{" "}
        {money(credit.excess)}
      </p>
      {blocked ? (
        <div className="space-y-1">
          <Label htmlFor="credit_override_reason" className="text-xs">
            سبب التجاوز أو رقم الموافقة *
          </Label>
          <Textarea
            id="credit_override_reason"
            rows={2}
            placeholder="مثال: موافقة المدير رقم ١٢٣ — أو سبب تجاري مكتوب"
            {...register("credit_override_reason")}
          />
          {errors.credit_override_reason && (
            <p className="text-xs text-destructive">
              {errors.credit_override_reason.message}
            </p>
          )}
        </div>
      ) : (
        <p className="text-xs text-muted-foreground">
          الفاتورة مش آجلة ولا تقسيط، فمش بتتضاف على مديونية العميل — التحذير
          للمعلومة فقط.
        </p>
      )}
    </div>
  );
}

function InvoiceFormHeader({
  customers,
  registers = [],
  isEditing = false,
  total = 0,
  watch,
  setValue,
  register,
  errors,
}: InvoiceFormHeaderProps) {
  const activeRegisters = registers.filter((r) => r.is_active);
  const showRegister = !isEditing && watch("payment_method") === "cash";

  // v5 item 9: the customer card carries the credit state (ok / warn / block)
  const selectedCustomer = customers.find((c) => c.id === watch("customer_id"));
  const credit = evaluateCreditLimit({
    creditLimit: selectedCustomer?.credit_limit ?? null,
    used: selectedCustomer?.current_balance ?? 0,
    newAmount: total,
    paymentMethod: watch("payment_method"),
  });

  return (
    <div className="space-y-4">
      <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
        <div>
          <Label htmlFor="invoice-customer">العميل *</Label>
          <Select
            value={watch("customer_id")}
            onValueChange={(value) => setValue("customer_id", value)}
          >
            <SelectTrigger
              id="invoice-customer"
              aria-required="true"
              aria-invalid={errors.customer_id ? true : undefined}
              aria-describedby={
                errors.customer_id ? "invoice-customer-error" : undefined
              }
            >
              <SelectValue placeholder="اختر العميل" />
            </SelectTrigger>
            <SelectContent>
              {customers.map((customer) => (
                <SelectItem key={customer.id} value={customer.id}>
                  {customer.name}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
          {errors.customer_id && (
            <p
              id="invoice-customer-error"
              role="alert"
              className="text-sm text-destructive mt-1"
            >
              {errors.customer_id.message}
            </p>
          )}
        </div>

        <div>
          <Label>طريقة الدفع</Label>
          <Select
            value={watch("payment_method")}
            onValueChange={(
              value:
                | "cash"
                | "bank_transfer"
                | "credit"
                | "advance_payment"
                | "installment",
            ) => setValue("payment_method", value)}
          >
            <SelectTrigger>
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              {paymentMethods.map((method) => (
                <SelectItem key={method.value} value={method.value}>
                  {method.label}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        </div>

        {showRegister && (
          <div>
            <Label>الخزينة</Label>
            <Select
              value={watch("cash_register_id") || ""}
              onValueChange={(value) => setValue("cash_register_id", value)}
            >
              <SelectTrigger>
                <SelectValue
                  placeholder={
                    activeRegisters.length === 1 ? "تلقائي" : "اختر الخزنة"
                  }
                />
              </SelectTrigger>
              <SelectContent>
                {activeRegisters.map((r) => (
                  <SelectItem key={r.id} value={r.id}>
                    {r.name}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
            <p className="text-xs text-muted-foreground mt-1">
              {activeRegisters.length === 1
                ? "خزنة واحدة نشطة، التحصيل هيتسجل عليها تلقائي"
                : activeRegisters.length === 0
                  ? "مفيش خزنة نشطة، لازم تضيف خزنة قبل الفاتورة النقدية"
                  : "اختر الخزنة اللي استلمت الفلوس"}
            </p>
          </div>
        )}

        <div>
          <Label htmlFor="due_date">تاريخ الاستحقاق</Label>
          <Input id="due_date" type="date" {...register("due_date")} />
        </div>
      </div>

      <CreditLimitCard credit={credit} register={register} errors={errors} />
    </div>
  );
}

export default memo(InvoiceFormHeader);
