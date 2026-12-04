/**
 * Permission catalogue for the v21 permissions screen.
 *
 * Basic actions (view / create / edit / delete) live in user_permission_matrix and are
 * enforced by public.check_section_permission() inside RLS policies.
 * Extra features (print, export, discount ...) are stored in user_section_feature_overrides.
 * Nothing in the database reads those yet, so they are marked ui_only and never counted
 * as "granted" in the enforcement-aware counters.
 */
import {
  SECTIONS,
  SECTION_LABEL,
  toggleLabel,
  type ActionKey,
  type SectionKey,
} from "./sections";

export type Enforcement = "enforced_in_db" | "ui_only";
export type ItemGroup = "basic" | "extra" | "sensitive";
export type FeatureKey =
  | "print"
  | "export"
  | "cancel"
  | "edit_after_approval"
  | "discount"
  | "change_price"
  | "cost_price"
  | "margin"
  | "purchase_price";

export type DocType =
  "invoice" | "sales_order" | "purchase_order" | "expense" | "journal";

export const DOC_TYPES: Array<{
  key: DocType;
  name: string;
  desc: string;
  section: SectionKey;
}> = [
  {
    key: "invoice",
    name: "فواتير",
    desc: "يعتمد الفاتورة وينقلها من مسودة لمعتمدة",
    section: "invoices",
  },
  {
    key: "sales_order",
    name: "أوامر بيع",
    desc: "يعتمد أمر البيع قبل ما يتحول لفاتورة",
    section: "sales_orders",
  },
  {
    key: "purchase_order",
    name: "أوامر شراء",
    desc: "يعتمد أمر الشراء قبل الإرسال للمورد",
    section: "purchase_orders",
  },
  {
    key: "expense",
    name: "مصروفات",
    desc: "يعتمد المصروف قبل ترحيله",
    section: "expenses",
  },
  {
    key: "journal",
    name: "قيود يومية",
    desc: "يعتمد القيد المحاسبي قبل ترحيله",
    section: "accounting",
  },
];

export const DOC_BY_SECTION: Partial<Record<SectionKey, DocType>> =
  Object.fromEntries(DOC_TYPES.map((d) => [d.section, d.key]));

/** sections whose basic actions are checked by RLS policies (see docs/permissions-v21-enforcement-map.md) */
export const MATRIX_ENFORCED: Record<SectionKey, boolean> = {
  dashboard: false,
  customers: true,
  quotations: true,
  sales_orders: true,
  invoices: true,
  products: true,
  inventory: true,
  purchase_orders: true,
  suppliers: true,
  payments: true,
  accounting: true,
  expenses: true,
  treasury: true,
  employees: true,
  attendance: true,
  tasks: false,
  reports: true,
  settings: true,
};

interface FeatureDef {
  key: FeatureKey;
  group: ItemGroup;
  label: (s: SectionKey) => string;
  desc: (s: SectionKey) => string;
  sections: SectionKey[];
  danger?: boolean;
  /** shown locked with the amber "locked here" tag, as in the approved design */
  lockedHere?: boolean;
}

const SALES: SectionKey[] = ["quotations", "sales_orders", "invoices"];

const FEATURES: FeatureDef[] = [
  {
    key: "print",
    group: "basic",
    label: () => "طباعة",
    desc: (s) => `يطبع ${SECTION_LABEL[s]} بالشكل الرسمي`,
    sections: [
      "quotations",
      "sales_orders",
      "invoices",
      "purchase_orders",
      "payments",
      "reports",
    ],
  },
  {
    key: "export",
    group: "extra",
    label: () => "التصدير",
    desc: (s) => `يصدّر ${SECTION_LABEL[s]} Excel أو PDF`,
    sections: [
      "customers",
      "quotations",
      "sales_orders",
      "invoices",
      "products",
      "inventory",
      "purchase_orders",
      "suppliers",
      "payments",
      "accounting",
      "expenses",
      "treasury",
      "employees",
      "reports",
    ],
  },
  {
    key: "cancel",
    group: "sensitive",
    label: () => "إلغاء الفاتورة",
    desc: () => "يلغي المستند ويفضل في السجل",
    sections: ["invoices"],
    danger: true,
  },
  {
    key: "edit_after_approval",
    group: "sensitive",
    label: () => "تعديل بعد الاعتماد",
    desc: () => "يعدّل مستند معتمد والأرقام المحاسبية بتتغير",
    sections: ["invoices", "sales_orders", "purchase_orders", "expenses"],
    danger: true,
  },
  {
    key: "cost_price",
    group: "sensitive",
    label: () => "سعر التكلفة",
    desc: () => "يشوف تكلفة الصنف",
    sections: ["products", ...SALES],
    lockedHere: true,
  },
  {
    key: "margin",
    group: "sensitive",
    label: () => "هامش الربح",
    desc: () => "يشوف هامش الربح",
    sections: ["products", ...SALES],
    lockedHere: true,
  },
  {
    key: "discount",
    group: "sensitive",
    label: () => "تطبيق خصم",
    desc: () => "يضيف خصم على البند",
    sections: SALES,
  },
  {
    key: "change_price",
    group: "sensitive",
    label: () => "تغيير السعر",
    desc: () => "يعدّل سعر البيع في المستند",
    sections: [...SALES, "purchase_orders"],
  },
  {
    key: "purchase_price",
    group: "sensitive",
    label: () => "سعر الشراء",
    desc: () => "يشوف سعر شراء الصنف",
    sections: ["products", "purchase_orders"],
    lockedHere: true,
  },
];

export interface CatalogItem {
  id: string;
  section: SectionKey;
  kind: "action" | "feature";
  key: ActionKey | FeatureKey;
  group: ItemGroup;
  label: string;
  desc: string;
  danger?: boolean;
  lockedHere?: boolean;
  enforcement: Enforcement;
}

const ACTION_DESC: Record<ActionKey, (s: SectionKey) => string> = {
  view: (s) => toggleLabel(s, "view"),
  create: (s) => toggleLabel(s, "create"),
  edit: (s) => toggleLabel(s, "edit"),
  delete: (s) => `يحذف ${SECTION_LABEL[s]} نهائيًا`,
};

const ACTION_NAME: Record<ActionKey, string> = {
  view: "عرض",
  create: "إضافة",
  edit: "تعديل",
  delete: "حذف",
};

export const itemId = (s: string, k: string) => `${s}.${k}`;

export function itemsForSection(section: SectionKey): CatalogItem[] {
  const enforced: Enforcement = MATRIX_ENFORCED[section]
    ? "enforced_in_db"
    : "ui_only";
  const out: CatalogItem[] = [];
  (["view", "create", "edit"] as ActionKey[]).forEach((a) =>
    out.push({
      id: itemId(section, a),
      section,
      kind: "action",
      key: a,
      group: "basic",
      label: ACTION_NAME[a],
      desc: ACTION_DESC[a](section),
      enforcement: enforced,
    }),
  );
  const feats = FEATURES.filter((f) => f.sections.includes(section));
  feats
    .filter((f) => f.group === "basic")
    .forEach((f) =>
      out.push({
        id: itemId(section, f.key),
        section,
        kind: "feature",
        key: f.key,
        group: "basic",
        label: f.label(section),
        desc: f.desc(section),
        enforcement: "ui_only",
      }),
    );
  feats
    .filter((f) => f.group === "extra")
    .forEach((f) =>
      out.push({
        id: itemId(section, f.key),
        section,
        kind: "feature",
        key: f.key,
        group: "extra",
        label: f.label(section),
        desc: f.desc(section),
        enforcement: "ui_only",
      }),
    );
  // delete is the first sensitive row everywhere (invoice delete included)
  out.push({
    id: itemId(section, "delete"),
    section,
    kind: "action",
    key: "delete",
    group: "sensitive",
    label: `حذف ${SECTION_LABEL[section]}`,
    desc: ACTION_DESC.delete(section),
    danger: true,
    enforcement: enforced,
  });
  feats
    .filter((f) => f.group === "sensitive")
    .forEach((f) =>
      out.push({
        id: itemId(section, f.key),
        section,
        kind: "feature",
        key: f.key,
        group: "sensitive",
        label: f.label(section),
        desc: f.desc(section),
        danger: f.danger,
        lockedHere: f.lockedHere,
        enforcement: "ui_only",
      }),
    );
  return out;
}

export const ALL_ITEMS: Record<SectionKey, CatalogItem[]> = Object.fromEntries(
  SECTIONS.map((s) => [s.key, itemsForSection(s.key)]),
) as Record<SectionKey, CatalogItem[]>;

export const GROUP_ORDER: Array<{
  id: string;
  label: string;
  sections: SectionKey[];
}> = [
  {
    id: "sales",
    label: "المبيعات والعملاء",
    sections: SECTIONS.filter((s) => s.group === "sales").map((s) => s.key),
  },
  {
    id: "stock",
    label: "المخزون والمشتريات",
    sections: SECTIONS.filter((s) => s.group === "stock").map((s) => s.key),
  },
  {
    id: "finance",
    label: "المالية والموارد",
    sections: SECTIONS.filter((s) => s.group === "finance").map((s) => s.key),
  },
  {
    id: "admin",
    label: "الإدارة",
    sections: SECTIONS.filter((s) => s.group === "admin").map((s) => s.key),
  },
];
