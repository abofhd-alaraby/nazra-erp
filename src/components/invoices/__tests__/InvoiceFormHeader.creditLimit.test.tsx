import { describe, it, expect } from "vitest";
import { render, screen } from "@testing-library/react";
import { useForm } from "react-hook-form";
import InvoiceFormHeader from "../InvoiceFormHeader";
import type { InvoiceFormData } from "@/lib/validations";

type Customer = Parameters<typeof InvoiceFormHeader>[0]["customers"][number];

const customer = (over: Partial<Customer>): Customer =>
  ({
    id: "00000000-0000-0000-0000-0000000000c1",
    name: "عميل اختبار",
    credit_limit: 1000,
    current_balance: 0,
    is_active: true,
    ...over,
  }) as Customer;

function Harness({
  customers,
  paymentMethod,
  total,
}: {
  customers: Customer[];
  paymentMethod: InvoiceFormData["payment_method"];
  total: number;
}) {
  const { register, setValue, watch, formState } = useForm<InvoiceFormData>({
    defaultValues: {
      customer_id: customers[0]?.id ?? "",
      payment_method: paymentMethod,
      cash_register_id: "",
      due_date: "",
      notes: "",
      internal_notes: "",
      discount_amount: 0,
      tax_amount: 0,
      credit_override_reason: "",
    },
  });
  return (
    <InvoiceFormHeader
      customers={customers}
      registers={[]}
      total={total}
      watch={watch}
      setValue={setValue}
      register={register}
      errors={formState.errors}
    />
  );
}

describe("InvoiceFormHeader credit-limit card (item 9)", () => {
  it("blocks a credit invoice that goes over the limit and asks for a reason", () => {
    render(
      <Harness
        customers={[customer({ current_balance: 900 })]}
        paymentMethod="credit"
        total={300}
      />,
    );
    expect(
      screen.getByText("الفاتورة تتجاوز حد الائتمان — الإصدار موقوف"),
    ).toBeInTheDocument();
    expect(
      screen.getByLabelText(/سبب التجاوز أو رقم الموافقة/),
    ).toBeInTheDocument();
  });

  it("only warns on a cash invoice that goes over the limit", () => {
    render(
      <Harness
        customers={[customer({ current_balance: 1200 })]}
        paymentMethod="cash"
        total={300}
      />,
    );
    expect(
      screen.getByText("تجاوز حد الائتمان — تنبيه فقط"),
    ).toBeInTheDocument();
    expect(
      screen.queryByLabelText(/سبب التجاوز أو رقم الموافقة/),
    ).not.toBeInTheDocument();
  });

  it("shows nothing when the customer is inside the limit", () => {
    render(
      <Harness
        customers={[customer({ current_balance: 100 })]}
        paymentMethod="credit"
        total={300}
      />,
    );
    expect(screen.queryByText(/حد الائتمان/)).not.toBeInTheDocument();
  });

  it("shows nothing when the customer has no limit set", () => {
    render(
      <Harness
        customers={[customer({ credit_limit: null, current_balance: 5000 })]}
        paymentMethod="credit"
        total={300}
      />,
    );
    expect(screen.queryByText(/حد الائتمان/)).not.toBeInTheDocument();
  });
});
