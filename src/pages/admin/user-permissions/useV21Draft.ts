import { useCallback, useMemo, useState } from 'react';
import { type ActionKey, type SectionKey } from '@/lib/permissions/sections';
import { buildItems, type CatalogItem, type CatalogRow } from '@/lib/permissions/featureCatalog';

export interface SectionRow {
  section: string;
  action: ActionKey;
  /** what the role grants: baseline OR custom-role section row */
  role: boolean;
  /** stored per-user override, null = inherit */
  override: boolean | null;
}

export interface ItemRow {
  key: string;
  role: boolean;
  override: boolean | null;
  by?: string;
  at?: string;
}

export interface V21Raw {
  catalog: CatalogRow[];
  sectionRows: SectionRow[];
  itemRows: ItemRow[];
}

export type Draft = Record<string, boolean | null>;
type Bucket = Record<string, Record<string, boolean | null>>;

export function useV21Draft(raw: V21Raw, isAdminUser: boolean) {
  const all = useMemo(() => buildItems(raw.catalog), [raw.catalog]);
  const list = useMemo(() => Object.values(all).flat(), [all]);

  const roleMap = useMemo(() => {
    const m: Record<string, boolean> = {};
    raw.sectionRows.forEach((r) => (m[`${r.section}.${r.action}`] = r.role));
    raw.itemRows.forEach((r) => (m[r.key] = r.role));
    return m;
  }, [raw.sectionRows, raw.itemRows]);

  const stored = useMemo<Draft>(() => {
    const d: Draft = {};
    list.forEach((it) => (d[it.id] = null));
    raw.sectionRows.forEach((r) => {
      d[`${r.section}.${r.action}`] = r.override;
    });
    raw.itemRows.forEach((r) => {
      if (r.key in d) d[r.key] = r.override;
    });
    return d;
  }, [list, raw.sectionRows, raw.itemRows]);

  const meta = useMemo(() => {
    const m: Record<string, { by?: string; at?: string }> = {};
    raw.itemRows.forEach((r) => (m[r.key] = { by: r.by, at: r.at }));
    return m;
  }, [raw.itemRows]);

  const [draftState, setDraft] = useState<Draft | null>(null);
  const draft = draftState ?? stored;

  const role = useCallback((it: CatalogItem) => Boolean(roleMap[it.id]), [roleMap]);
  const effective = useCallback(
    (it: CatalogItem) => {
      if (isAdminUser) return true;
      const o = draft[it.id];
      return o === null || o === undefined ? role(it) : o;
    },
    [draft, role, isAdminUser],
  );
  const differs = useCallback((it: CatalogItem) => effective(it) !== role(it), [effective, role]);

  const setMany = useCallback(
    (items: CatalogItem[], fn: (it: CatalogItem) => boolean | null) => {
      setDraft((prev) => {
        const next = { ...(prev ?? stored) };
        items.forEach((it) => (next[it.id] = fn(it)));
        return next;
      });
    },
    [stored],
  );
  const toggle = useCallback((it: CatalogItem) => setMany([it], () => !effective(it)), [setMany, effective]);

  const loadTemplate = useCallback(
    (tpl: { sections: Record<string, Partial<Record<ActionKey, boolean | null>>>; items: Record<string, boolean> }) => {
      const next: Draft = {};
      list.forEach((it) => {
        if (it.kind === 'action') next[it.id] = tpl.sections[it.section]?.[it.key as ActionKey] ?? null;
        else next[it.id] = it.approve ? (stored[it.id] ?? null) : (tpl.items[it.key] ?? null);
      });
      setDraft(next);
    },
    [list, stored],
  );
  const reset = useCallback(() => setDraft(null), []);

  /** changes for save_user_permission_changes; approvals are saved by their own button */
  const diff = useMemo(() => {
    const sections: Bucket = {};
    const items: Record<string, boolean | null> = {};
    const approvals: Record<string, boolean | null> = {};
    let permissionChanges = 0;
    let approvalChanges = 0;
    list.forEach((it) => {
      const a = draft[it.id] ?? null;
      const b = stored[it.id] ?? null;
      if (a === b) return;
      if (it.kind === 'action') {
        (sections[it.section] ??= {})[it.key] = a;
        permissionChanges += 1;
      } else if (it.approve) {
        approvals[it.key] = a;
        approvalChanges += 1;
      } else {
        items[it.key] = a;
        permissionChanges += 1;
      }
    });
    return { sections, items, approvals, permissionChanges, approvalChanges };
  }, [draft, stored, list]);

  return { all, list, draft, effective, differs, toggle, setMany, loadTemplate, reset, diff, role, stored, meta };
}

export type { SectionKey };
