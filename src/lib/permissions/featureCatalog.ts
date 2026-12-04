/**
 * Permission catalogue for the v21 screen, built from the live table public.permission_catalog
 * (key, section, label_ar, group_key, sensitive, enforcement, sort_order). Nothing here lists permissions
 * by hand except the four section actions (view / create / edit / delete), which are the columns of
 * user_permission_overrides.
 *
 * enforcement: 'rls' | 'trigger' = the database enforces it. 'app' = UI only, NOT enforced.
 * Counters that mean "granted" count enforced rows only.
 */
import {
  sectionActionEnf,
  APPROVAL_UNPROTECTED_TABLES,
  type EnfLevel,
} from "./enforcementMap";
import {
  SECTIONS,
  SECTION_LABEL,
  toggleLabel,
  type ActionKey,
  type SectionKey,
} from "./sections";

export type Enforcement = "rls" | "trigger" | "app";
export type ItemGroup = "basic" | "extra" | "sensitive";

export interface CatalogRow {
  key: string;
  section: string;
  label_ar: string;
  group_key: "view" | "write" | "delete" | "sensitive" | "extra";
  sensitive: boolean;
  enforcement: Enforcement;
  sort_order: number;
  /** optional description (a future column of permission_catalog); derived from the label when absent */
  desc_ar?: string | null;
}

export interface CatalogItem {
  id: string;
  section: SectionKey;
  kind: "action" | "item";
  /** action name for kind 'action', permission_catalog.key for kind 'item' */
  key: string;
  group: ItemGroup;
  label: string;
  desc: string;
  danger?: boolean;
  /** `<section>.approve`: edited from the document-approval table, shown locked inside the section */
  approve?: boolean;
  /** badge: on = enforced, partial = some tables still open by role, off = screen only */
  level: EnfLevel;
  /** tables that a denial does not stop (for level partial) */
  tables: string[];
}

/** counts as "granted" only when the database enforces it at least partly */
export const isEnforced = (l: EnfLevel) => l !== "off";

/**
 * The one counter of the screen. Every "X من Y" for a section, a group or the whole user comes from here:
 * Y = the rows the screen shows for that section (its items + its one approval row when the catalog has
 * `<section>.approve`), X = how many of those rows are granted in the current draft.
 * No second formula: the sidebar row, the group row, the card header, the filters, the row under the
 * table and the user card all read this pair, so they cannot disagree.
 */
export function countRows(
  items: CatalogItem[],
  docKey: string | undefined,
  isOn: (id: string) => boolean,
): { on: number; total: number } {
  const total = items.length + (docKey ? 1 : 0);
  let on = 0;
  items.forEach((it) => {
    if (isOn(it.id)) on += 1;
  });
  if (docKey && isOn(docKey)) on += 1;
  return { on, total };
}
const itemLevel = (e: Enforcement): EnfLevel => (e === "app" ? "off" : "on");

export const itemId = (section: string, key: string) => `${section}.${key}`;
/** id of a section action; catalog items use their own key as id */
export const actionId = (section: string, action: ActionKey) =>
  itemId(section, action);

const ACTION_NAME: Record<ActionKey, string> = {
  view: "عرض",
  create: "إضافة",
  edit: "تعديل",
  delete: "حذف",
};

export function buildItems(
  catalog: CatalogRow[],
): Record<SectionKey, CatalogItem[]> {
  const out = {} as Record<SectionKey, CatalogItem[]>;
  SECTIONS.forEach((s) => {
    const section = s.key;
    const mk = (
      a: ActionKey,
      group: ItemGroup,
      label: string,
      danger?: boolean,
    ): CatalogItem => ({
      id: actionId(section, a),
      section,
      kind: "action",
      key: a,
      group,
      label,
      desc:
        a === "delete"
          ? `يحذف ${SECTION_LABEL[section]} نهائيًا`
          : toggleLabel(section, a),
      danger,
      ...sectionActionEnf(section, a),
    });
    const basic: CatalogItem[] = (
      ["view", "create", "edit"] as ActionKey[]
    ).map((a) => mk(a, "basic", ACTION_NAME[a]));
    const extra: CatalogItem[] = [];
    const sens: CatalogItem[] = [
      mk("delete", "sensitive", `حذف ${SECTION_LABEL[section]}`, true),
    ];
    catalog
      .filter((r) => r.section === section)
      .sort((a, b) => a.sort_order - b.sort_order || a.key.localeCompare(b.key))
      .forEach((r) => {
        const item: CatalogItem = {
          id: r.key,
          section,
          kind: "item",
          key: r.key,
          group: "extra",
          label: r.label_ar,
          desc: r.desc_ar || `${r.label_ar} · ${SECTION_LABEL[section]}`,
          level: itemLevel(r.enforcement),
          tables: [],
        };
        if (r.key.endsWith(".approve")) return; // shown in the document-approval table, see buildDocs
        if (r.key.endsWith(".print")) basic.push({ ...item, group: "basic" });
        else if (r.sensitive || r.group_key === "sensitive")
          sens.push({ ...item, group: "sensitive" });
        else if (r.group_key === "delete")
          sens.push({ ...item, group: "sensitive", danger: true });
        else extra.push(item);
      });
    out[section] = [...basic, ...extra, ...sens];
  });
  return out;
}

export const GROUP_ORDER: Array<{
  id: string;
  label: string;
  sections: SectionKey[];
}> = [
  {
    id: "sales",
    label: "المبيعات والعملاء",
    sections: [
      "customers",
      "quotations",
      "sales_orders",
      "invoices",
      "payments",
    ],
  },
  {
    id: "stock",
    label: "المخزون والمشتريات",
    sections: ["products", "inventory", "suppliers", "purchase_orders"],
  },
  {
    id: "finance",
    label: "المالية والموارد",
    sections: ["treasury", "expenses", "accounting", "reports", "employees"],
  },
  {
    id: "admin",
    label: "الإدارة",
    sections: ["dashboard", "attendance", "tasks", "settings"],
  },
];

export interface DocType {
  /** permission_catalog key, e.g. invoices.approve */
  key: string;
  section: SectionKey;
  name: string;
  desc: string;
  level: EnfLevel;
  tables: string[];
}

/** The document-approval table: one row per `<section>.approve` key of the catalog. */
export function buildDocs(catalog: CatalogRow[]): DocType[] {
  return catalog
    .filter(
      (r) =>
        r.key.endsWith(".approve") && SECTIONS.some((s) => s.key === r.section),
    )
    .sort((a, b) => a.sort_order - b.sort_order || a.key.localeCompare(b.key))
    .map((r) => ({
      key: r.key,
      section: r.section as SectionKey,
      name: r.label_ar.includes(SECTION_LABEL[r.section as SectionKey])
        ? r.label_ar
        : `${r.label_ar} ${SECTION_LABEL[r.section as SectionKey]}`,
      desc: `اعتماد ${SECTION_LABEL[r.section as SectionKey]}`,
      // approval requests and records are open to every user of the company (measured), whatever the grant
      level: "partial" as EnfLevel,
      tables: APPROVAL_UNPROTECTED_TABLES,
    }));
}
