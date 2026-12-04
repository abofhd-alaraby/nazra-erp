/**
 * Measured enforcement map (Nazra build mx8tpxum-aoo3, 2026-12-04 ~18:22 EET), derived from section A of
 * enforcement-map-66f04701.txt (pg_policies). It is the source of the row badges, NOT a guess from names.
 * BYPASS_TABLES[section][action] = tables whose permissive policy for that action does not require the
 * section permission (a role check opens it), so denying the action does not stop it there.
 * Regenerate when the policies change. Phase 2 should replace this file with a DB view.
 */
import type { ActionKey } from "./sections";

export type EnfLevel = "on" | "partial" | "off";

/** Sections with no section-permission policy at all: the toggle only changes the screen. */
export const NOT_ENFORCED_SECTIONS: ReadonlySet<string> = new Set([
  "dashboard",
  "treasury",
  "attendance",
  "reports",
  "tasks",
]);

export const TABLE_LABEL_AR: Record<string, string> = {
  customer_addresses: "عناوين العملاء",
  customer_contacts: "جهات اتصال العملاء",
  customer_communications: "مراسلات العملاء",
  customer_reminders: "تذكيرات العملاء",
  employees: "الموظفون",
  product_stock: "أرصدة المخزون",
  stock_movements: "حركات المخزون",
  invoice_items: "بنود الفواتير",
  invoices: "الفواتير",
  payments: "المدفوعات",
  payment_promises: "وعود السداد",
  products: "المنتجات",
  price_lists: "قوائم الأسعار",
  price_list_items: "بنود قوائم الأسعار",
  purchase_orders: "أوامر الشراء",
  purchase_order_items: "بنود أوامر الشراء",
  quotation_items: "بنود عروض الأسعار",
  quotations: "عروض الأسعار",
  sales_order_items: "بنود أوامر البيع",
  sales_orders: "أوامر البيع",
  suppliers: "الموردون",
  approval_requests: "طلبات الاعتماد",
  approval_records: "سجلات الاعتماد",
  attendance_records: "سجلات الحضور",
  leave_requests: "طلبات الإجازة",
  bank_accounts: "الحسابات البنكية",
  cash_registers: "الخزائن",
  cash_transactions: "حركات الخزينة",
  company_settings: "إعدادات الشركة",
  report_templates: "قوالب التقارير",
};

export const BYPASS_TABLES: Record<
  string,
  Partial<Record<ActionKey, string[]>>
> = {
  attendance: {
    delete: ["attendance_records", "leave_requests"],
    create: ["attendance_records", "leave_requests"],
    view: ["attendance_records", "leave_requests"],
    edit: ["attendance_records", "leave_requests"],
  },
  treasury: {
    delete: ["bank_accounts", "cash_registers", "cash_transactions"],
    create: ["bank_accounts", "cash_registers", "cash_transactions"],
    view: ["bank_accounts", "cash_registers", "cash_transactions"],
    edit: ["bank_accounts", "cash_registers", "cash_transactions"],
  },
  settings: {
    view: ["company_settings"],
  },
  invoices: {
    view: ["credit_note_items", "credit_notes", "invoice_items", "invoices"],
    delete: ["invoice_items"],
    create: ["invoice_items"],
    edit: ["invoice_items", "invoices"],
  },
  customers: {
    delete: [
      "customer_addresses",
      "customer_communications",
      "customer_reminders",
    ],
    create: [
      "customer_addresses",
      "customer_communications",
      "customer_contacts",
      "customer_reminders",
    ],
    view: [
      "customer_addresses",
      "customer_communications",
      "customer_contacts",
      "customer_reminders",
      "customers",
    ],
    edit: [
      "customer_addresses",
      "customer_communications",
      "customer_contacts",
      "customer_reminders",
    ],
  },
  sales_orders: {
    view: [
      "delivery_note_items",
      "delivery_notes",
      "quote_items",
      "quotes",
      "sales_order_items",
      "sales_orders",
    ],
    delete: ["sales_order_items"],
    create: ["sales_order_items", "sales_orders"],
    edit: ["sales_order_items"],
  },
  employees: {
    create: ["employees"],
    view: ["employees"],
  },
  inventory: {
    view: [
      "goods_receipt_items",
      "goods_receipts",
      "product_stock",
      "stock_movements",
      "warehouses",
    ],
    create: ["product_stock", "stock_movements"],
    edit: ["product_stock", "stock_movements"],
  },
  payments: {
    create: ["payment_promises", "payments"],
    view: ["payment_promises", "payments", "supplier_payments"],
    edit: ["payment_promises", "payments"],
  },
  products: {
    delete: ["price_list_items", "price_lists"],
    create: ["price_list_items", "price_lists", "products"],
    view: ["price_list_items", "price_lists", "products"],
    edit: ["price_list_items", "price_lists", "products"],
  },
  purchase_orders: {
    view: [
      "purchase_invoice_items",
      "purchase_invoices",
      "purchase_order_items",
      "purchase_orders",
    ],
    create: ["purchase_order_items", "purchase_orders"],
    edit: ["purchase_order_items", "purchase_orders"],
    delete: ["purchase_order_items"],
  },
  quotations: {
    delete: ["quotation_items"],
    create: ["quotation_items", "quotations"],
    view: ["quotation_items", "quotations"],
    edit: ["quotation_items"],
  },
  reports: {
    delete: ["report_templates"],
    create: ["report_templates"],
    view: ["report_templates"],
    edit: ["report_templates"],
  },
  suppliers: {
    create: ["suppliers"],
    view: ["suppliers"],
  },
  accounting: {
    view: ["tenant_cost_centers", "tenant_departments", "tenant_projects"],
  },
};

/** Approval requests/records can be created, edited and deleted by any user of the company. */
export const APPROVAL_UNPROTECTED_TABLES = [
  "approval_requests",
  "approval_records",
];

/**
 * Evidence for catalog keys whose `enforcement = 'rls'` is carried by a named policy, so the badge can be
 * traced to a measurement instead of the column alone. Live measurement 2026-12-04: `invoices_hide_drafts`
 * is a RESTRICTIVE SELECT policy on public.invoices. A restrictive policy is ANDed with the permissive
 * ones, so it closes reads rather than opening anything: it is not a bypass, it adds no entry to
 * BYPASS_TABLES, and it changes no badge. Keys not listed here keep their value from
 * permission_catalog.enforcement only.
 */
export const KEY_POLICY_EVIDENCE: Record<string, string[]> = {
  "invoices.view_drafts": [
    "invoices_hide_drafts (RESTRICTIVE SELECT on public.invoices)",
  ],
};

export function sectionActionEnf(
  section: string,
  action: ActionKey,
): { level: EnfLevel; tables: string[] } {
  if (NOT_ENFORCED_SECTIONS.has(section)) return { level: "off", tables: [] };
  const tables = BYPASS_TABLES[section]?.[action] ?? [];
  return { level: tables.length ? "partial" : "on", tables };
}

export const tablesAr = (t: string[]) =>
  t.map((x) => TABLE_LABEL_AR[x] ?? x).join("، ");
