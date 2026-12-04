/**
 * Permission catalogue for the v21 screen, built from the live table public.permission_catalog
 * (key, section, label_ar, group_key, sensitive, enforcement, sort_order). Nothing here lists permissions
 * by hand except the four section actions (view / create / edit / delete), which are the columns of
 * user_permission_overrides.
 *
 * enforcement: 'rls' | 'trigger' = the database enforces it. 'app' = UI only, NOT enforced.
 * Counters that mean "granted" count enforced rows only.
 */
import { SECTIONS, SECTION_LABEL, toggleLabel, type ActionKey, type SectionKey } from './sections';

export type Enforcement = 'rls' | 'trigger' | 'app';
export type ItemGroup = 'basic' | 'extra' | 'sensitive';

export interface CatalogRow {
  key: string;
  section: string;
  label_ar: string;
  group_key: 'view' | 'write' | 'delete' | 'sensitive' | 'extra';
  sensitive: boolean;
  enforcement: Enforcement;
  sort_order: number;
}

export interface CatalogItem {
  id: string;
  section: SectionKey;
  kind: 'action' | 'item';
  /** action name for kind 'action', permission_catalog.key for kind 'item' */
  key: string;
  group: ItemGroup;
  label: string;
  desc: string;
  danger?: boolean;
  /** `<section>.approve`: edited from the document-approval table, shown locked inside the section */
  approve?: boolean;
  enforcement: Enforcement;
}

export const isEnforced = (e: Enforcement) => e === 'rls' || e === 'trigger';

/**
 * Sections whose four actions have no RLS policy in the live database (measured 2026-12-04, see
 * docs/permissions-v21-enforcement-map.md). Their rows get the "UI only" badge. Phase 2 should replace
 * this constant with data.
 */
export const SECTION_ACTIONS_UNENFORCED: ReadonlySet<string> = new Set(['dashboard', 'suppliers', 'treasury', 'tasks']);

export const itemId = (section: string, key: string) => `${section}.${key}`;
/** id of a section action; catalog items use their own key as id */
export const actionId = (section: string, action: ActionKey) => itemId(section, action);

const ACTION_NAME: Record<ActionKey, string> = { view: 'عرض', create: 'إضافة', edit: 'تعديل', delete: 'حذف' };

export function buildItems(catalog: CatalogRow[]): Record<SectionKey, CatalogItem[]> {
  const out = {} as Record<SectionKey, CatalogItem[]>;
  SECTIONS.forEach((s) => {
    const section = s.key;
    const actionEnf: Enforcement = SECTION_ACTIONS_UNENFORCED.has(section) ? 'app' : 'rls';
    const mk = (a: ActionKey, group: ItemGroup, label: string, danger?: boolean): CatalogItem => ({
      id: actionId(section, a), section, kind: 'action', key: a, group, label,
      desc: a === 'delete' ? `يحذف ${SECTION_LABEL[section]} نهائيًا` : toggleLabel(section, a),
      danger, enforcement: actionEnf,
    });
    const basic: CatalogItem[] = (['view', 'create', 'edit'] as ActionKey[]).map((a) => mk(a, 'basic', ACTION_NAME[a]));
    const extra: CatalogItem[] = [];
    const sens: CatalogItem[] = [mk('delete', 'sensitive', `حذف ${SECTION_LABEL[section]}`, true)];
    catalog
      .filter((r) => r.section === section)
      .sort((a, b) => a.sort_order - b.sort_order || a.key.localeCompare(b.key))
      .forEach((r) => {
        const item: CatalogItem = {
          id: r.key, section, kind: 'item', key: r.key, group: 'extra', label: r.label_ar,
          desc: `${r.label_ar} · ${SECTION_LABEL[section]}`, enforcement: r.enforcement,
        };
        if (r.key.endsWith('.approve')) extra.push({ ...item, approve: true });
        else if (r.key.endsWith('.print')) basic.push({ ...item, group: 'basic' });
        else if (r.sensitive || r.group_key === 'sensitive') sens.push({ ...item, group: 'sensitive' });
        else if (r.group_key === 'delete') sens.push({ ...item, group: 'sensitive', danger: true });
        else extra.push(item);
      });
    out[section] = [...basic, ...extra, ...sens];
  });
  return out;
}

export const GROUP_ORDER: Array<{ id: string; label: string; sections: SectionKey[] }> = [
  { id: 'sales', label: 'المبيعات والعملاء', sections: ['customers', 'quotations', 'sales_orders', 'invoices', 'payments'] },
  { id: 'stock', label: 'المخزون والمشتريات', sections: ['products', 'inventory', 'suppliers', 'purchase_orders'] },
  { id: 'finance', label: 'المالية والموارد', sections: ['treasury', 'expenses', 'accounting', 'reports', 'employees'] },
  { id: 'admin', label: 'الإدارة', sections: ['dashboard', 'attendance', 'tasks', 'settings'] },
];
