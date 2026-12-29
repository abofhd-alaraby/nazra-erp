import { resolveUnit } from "./settings";

import { formatNumber } from "@/lib/format";
export interface InvoiceV23Item {
  name: string;
  unit: string;
  quantity: number;
  price: number;
  total: number;
}

export interface InvoiceV23Data {
  company: {
    name: string;
    activity?: string;
    address?: string;
    phone?: string;
    logoUrl?: string;
  };
  invoiceNumber: string;
  date: string;
  customer: { name: string; phone?: string };
  paymentMethod?: string;
  dueDate?: string;
  items: InvoiceV23Item[];
  subtotal: number;
  discount: number;
  /** مبلغ الضريبة المخزّن على الفاتورة. صفر = مفيش سطر ضريبة. */
  tax: number;
  /** المعدل اللي اتطبق وقت الإصدار (لقطة)، بالنسبة المئوية. */
  taxRate: number;
  total: number;
  paid: number;
  remaining: number;
  notes?: string;
}

const round2 = (v: number) => Math.round(v * 100) / 100;
const num = (v: unknown) => {
  const n = Number(v);
  return Number.isFinite(n) ? n : 0;
};

export function formatDate(value?: string | null): string {
  if (!value) return "";
  const d = new Date(value);
  if (Number.isNaN(d.getTime())) return "";
  const dd = String(d.getDate()).padStart(2, "0");
  const mm = String(d.getMonth() + 1).padStart(2, "0");
  return `${dd}/${mm}/${d.getFullYear()}`;
}

/** 14 → "14" · 13.5 → "13.5" · 0 → "0" (معدل الفاتورة، مش مبلغ) */
export function formatRate(v: number): string {
  return formatNumber(round2(v), { maximumFractionDigits: 2 });
}

export function formatMoney(v: number): string {
  return formatNumber(round2(v), {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  });
}

const PAYMENT_LABELS: Record<string, string> = {
  cash: "نقداً",
  bank_transfer: "تحويل بنكي",
  credit: "آجل",
  installment: "تقسيط",
  advance_payment: "دفعة مقدمة",
};

interface RawInvoice {
  invoice_number: string;
  created_at: string;
  due_date?: string | null;
  payment_method?: string | null;
  subtotal?: number | string | null;
  discount_amount?: number | string | null;
  tax_amount?: number | string | null;
  tax_rate?: number | string | null;
  total_amount?: number | string | null;
  paid_amount?: number | string | null;
  notes?: string | null;
  customers?: { name?: string | null; phone?: string | null } | null;
}
interface RawItem {
  quantity: number | string;
  unit_price: number | string;
  total_price: number | string;
  unit?: string | null;
  products?: { name?: string | null; unit?: string | null } | null;
}
interface RawCompany {
  company_name?: string | null;
  address?: string | null;
  phone?: string | null;
}

/** Map stored rows to the plain print model. Totals come from stored values. */
export function toInvoiceV23Data(
  invoice: RawInvoice,
  items: RawItem[],
  company: RawCompany | null | undefined,
  logoUrl?: string | null,
): InvoiceV23Data {
  const total = round2(num(invoice.total_amount));
  const paid = round2(num(invoice.paid_amount));
  const data: InvoiceV23Data = {
    company: { name: company?.company_name?.trim() || "شركتي" },
    invoiceNumber: invoice.invoice_number,
    date: formatDate(invoice.created_at),
    customer: { name: invoice.customers?.name?.trim() || "—" },
    items: items.map((it) => ({
      name: it.products?.name?.trim() || "منتج",
      unit: resolveUnit(it.unit ?? it.products?.unit),
      quantity: num(it.quantity),
      price: round2(num(it.unit_price)),
      total: round2(num(it.total_price)),
    })),
    subtotal: round2(num(invoice.subtotal)),
    discount: round2(num(invoice.discount_amount)),
    tax: round2(num(invoice.tax_amount)),
    taxRate: round2(num(invoice.tax_rate)),
    total,
    paid,
    remaining: round2(total - paid),
  };
  if (company?.address) data.company.address = company.address;
  if (company?.phone) data.company.phone = company.phone;
  if (logoUrl) data.company.logoUrl = logoUrl;
  if (invoice.customers?.phone) data.customer.phone = invoice.customers.phone;
  const pm = invoice.payment_method
    ? PAYMENT_LABELS[invoice.payment_method]
    : undefined;
  if (pm) data.paymentMethod = pm;
  const due = formatDate(invoice.due_date);
  if (due) data.dueDate = due;
  if (invoice.notes?.trim()) data.notes = invoice.notes.trim();
  return data;
}
