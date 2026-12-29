/**
 * Section catalogue for the Users & Permissions screen.
 * Keys match public.role_section_permissions.section and
 * public.user_permission_overrides.section (18 sections, all present in the DB).
 */

export type SectionKey =
  | "dashboard"
  | "customers"
  | "quotations"
  | "sales_orders"
  | "invoices"
  | "products"
  | "inventory"
  | "purchase_orders"
  | "suppliers"
  | "payments"
  | "accounting"
  | "expenses"
  | "treasury"
  | "employees"
  | "attendance"
  | "tasks"
  | "reports"
  | "settings";

export type SectionGroup = "sales" | "stock" | "finance" | "admin";

export interface SectionDef {
  key: SectionKey;
  label: string;
  group: SectionGroup;
  /** financial / sensitive data: highlighted in the UI and counted in the security banner */
  sensitive: boolean;
  /** settings is admin-only by design */
  adminOnly?: boolean;
}

export const SECTION_GROUPS: Record<SectionGroup, string> = {
  sales: "المبيعات والعملاء",
  stock: "المخزون والمشتريات",
  finance: "المالية",
  admin: "الإدارة",
};

export const SECTIONS: SectionDef[] = [
  { key: "dashboard", label: "لوحة التحكم", group: "sales", sensitive: false },
  { key: "customers", label: "العملاء", group: "sales", sensitive: false },
  {
    key: "quotations",
    label: "عروض الأسعار",
    group: "sales",
    sensitive: false,
  },
  {
    key: "sales_orders",
    label: "أوامر البيع",
    group: "sales",
    sensitive: false,
  },
  { key: "invoices", label: "الفواتير", group: "sales", sensitive: false },
  { key: "products", label: "المنتجات", group: "stock", sensitive: false },
  { key: "inventory", label: "المخزون", group: "stock", sensitive: false },
  {
    key: "purchase_orders",
    label: "أوامر الشراء",
    group: "stock",
    sensitive: false,
  },
  { key: "suppliers", label: "الموردون", group: "stock", sensitive: false },
  { key: "payments", label: "المدفوعات", group: "finance", sensitive: true },
  {
    key: "accounting",
    label: "المحاسبة والقيود",
    group: "finance",
    sensitive: true,
  },
  { key: "expenses", label: "المصروفات", group: "finance", sensitive: true },
  { key: "treasury", label: "الخزينة", group: "finance", sensitive: true },
  { key: "employees", label: "الموظفون", group: "admin", sensitive: false },
  { key: "attendance", label: "الحضور", group: "admin", sensitive: false },
  { key: "tasks", label: "المهام", group: "admin", sensitive: false },
  { key: "reports", label: "التقارير", group: "admin", sensitive: false },
  {
    key: "settings",
    label: "الإعدادات",
    group: "admin",
    sensitive: false,
    adminOnly: true,
  },
];

export const SECTION_LABEL: Record<string, string> = Object.fromEntries(
  SECTIONS.map((s) => [s.key, s.label]),
);

export type ActionKey = "view" | "create" | "edit" | "delete";

export const ACTION_LABEL: Record<ActionKey, string> = {
  view: "يشوف",
  create: "يضيف",
  edit: "يعدّل",
  delete: "يحذف",
};

export const ACTIONS: ActionKey[] = ["view", "create", "edit", "delete"];

/** one section's four flags; null = inherit from the role */
export type SectionFlags = Record<ActionKey, boolean | null>;

export const emptyFlags = (): SectionFlags => ({
  view: null,
  create: null,
  edit: null,
  delete: null,
});

export const isAllNull = (f: SectionFlags): boolean =>
  ACTIONS.every((a) => f[a] === null);

export const effectiveFlag = (
  override: boolean | null,
  roleValue: boolean | undefined,
): boolean => (override === null ? Boolean(roleValue) : override);

/** Arabic label for the exact toggle, e.g. «يشوف الفواتير» */
export const toggleLabel = (section: SectionKey, action: ActionKey): string => {
  const label = SECTION_LABEL[section] ?? section;
  switch (action) {
    case "view":
      return `يشوف ${label}`;
    case "create":
      return `يضيف ${label}`;
    case "edit":
      return `يعدّل ${label}`;
    case "delete":
      return `يحذف ${label}`;
  }
};

/** groups of toggles inside one section, mirroring the approved design */
export interface ToggleGroupDef {
  id: "view" | "write" | "delete";
  title: string;
  actions: ActionKey[];
}

export const TOGGLE_GROUPS: ToggleGroupDef[] = [
  { id: "view", title: "عرض", actions: ["view"] },
  { id: "write", title: "إضافة وتعديل", actions: ["create", "edit"] },
  { id: "delete", title: "حذف", actions: ["delete"] },
];
