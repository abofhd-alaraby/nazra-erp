import { useCallback, useMemo, useState } from "react";
import { type ActionKey, type SectionKey } from "@/lib/permissions/sections";
import {
  buildDocs,
  buildItems,
  type CatalogItem,
  type CatalogRow,
  type DocType,
} from "@/lib/permissions/featureCatalog";

/** one row of the 4 section actions for the user's role + the user's stored override */
export interface SectionRow {
  section: string;
  action: ActionKey;
  /** what the role grants: role_section_baseline OR the custom role's section row */
  role: boolean;
  /** user_permission_overrides value, null = inherit */
  override: boolean | null;
}

/** one catalog item: role_permission_items of the user's custom role + user_permission_items */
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
  const built = useMemo(() => buildItems(raw.catalog), [raw.catalog]);
  // `.approve` stays out of the item lists (it is counted and edited through the approval table), but the
  // section view needs its position among the extras: the number of extras that come before it.
  const all = useMemo(() => {
    const o = {} as typeof built;
    (Object.keys(built) as SectionKey[]).forEach(
      (k) => (o[k] = built[k].filter((i) => !i.approve)),
    );
    return o;
  }, [built]);
  const approveIndex = useMemo(() => {
    const o: Partial<Record<SectionKey, number>> = {};
    (Object.keys(built) as SectionKey[]).forEach((k) => {
      const ex = built[k].filter((i) => i.group === "extra");
      const at = ex.findIndex((i) => i.approve);
      if (at >= 0) o[k] = at;
    });
    return o;
  }, [built]);
  const docs = useMemo<DocType[]>(() => buildDocs(raw.catalog), [raw.catalog]);
  const docBySection = useMemo(() => {
    const m: Partial<Record<SectionKey, string>> = {};
    docs.forEach((d) => (m[d.section] = d.key));
    return m;
  }, [docs]);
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
    docs.forEach((x) => (d[x.key] = null));
    raw.sectionRows.forEach((r) => {
      d[`${r.section}.${r.action}`] = r.override;
    });
    raw.itemRows.forEach((r) => {
      if (r.key in d) d[r.key] = r.override;
    });
    return d;
  }, [list, docs, raw.sectionRows, raw.itemRows]);

  const [draftState, setDraft] = useState<Draft | null>(null);
  const draft = draftState ?? stored;

  const role = useCallback(
    (it: CatalogItem) => Boolean(roleMap[it.id]),
    [roleMap],
  );
  const effective = useCallback(
    (it: CatalogItem) => {
      if (isAdminUser) return true;
      const o = draft[it.id];
      return o === null || o === undefined ? role(it) : o;
    },
    [draft, role, isAdminUser],
  );
  const differs = useCallback(
    (it: CatalogItem) => effective(it) !== role(it),
    [effective, role],
  );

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
  const toggle = useCallback(
    (it: CatalogItem) => setMany([it], () => !effective(it)),
    [setMany, effective],
  );

  // document approvals: an explicit grant is `true`; anything else is not granted (an approval never inherits)
  const approvals = useMemo(() => {
    const m: Record<string, boolean> = {};
    docs.forEach(
      (d) => (m[d.key] = Boolean(isAdminUser || draft[d.key] === true)),
    );
    return m;
  }, [docs, draft, isAdminUser]);
  const toggleDoc = useCallback(
    (key: string) =>
      setDraft((prev) => {
        const cur = prev ?? stored;
        return { ...cur, [key]: cur[key] === true ? null : true };
      }),
    [stored],
  );
  const setAllDocs = useCallback(
    (v: boolean) =>
      setDraft((prev) => {
        const next = { ...(prev ?? stored) };
        docs.forEach((d) => (next[d.key] = v ? true : null));
        return next;
      }),
    [docs, stored],
  );

  const loadTemplate = useCallback(
    (tpl: {
      sections: Record<string, Partial<Record<ActionKey, boolean | null>>>;
      items: Record<string, boolean>;
    }) => {
      const next: Draft = { ...stored };
      list.forEach((it) => {
        next[it.id] =
          it.kind === "action"
            ? (tpl.sections[it.section]?.[it.key as ActionKey] ?? null)
            : (tpl.items[it.key] ?? null);
      });
      setDraft(next); // approvals keep their stored value: a template never grants approval
    },
    [list, stored],
  );
  const reset = useCallback(() => setDraft(null), []);

  /** payload for save_user_permission_changes; approvals travel in `items` too, from their own button */
  const diff = useMemo(() => {
    const matrix: Bucket = {};
    const features: Record<string, boolean | null> = {};
    const approvalsChanged: Record<string, boolean | null> = {};
    let permissionChanges = 0;
    list.forEach((it) => {
      const a = draft[it.id] ?? null;
      const b = stored[it.id] ?? null;
      if (a === b) return;
      if (it.kind === "action") (matrix[it.section] ??= {})[it.key] = a;
      else features[it.key] = a;
      permissionChanges += 1;
    });
    docs.forEach((d) => {
      const a = draft[d.key] ?? null;
      if (a !== (stored[d.key] ?? null)) approvalsChanged[d.key] = a;
    });
    return {
      matrix,
      features,
      permissionChanges,
      approvalsChanged,
      approvalChanges: Object.keys(approvalsChanged).length,
    };
  }, [draft, stored, list, docs]);

  const sectionState = useCallback(
    (section: SectionKey) => {
      const items = all[section];
      const on = items.filter(effective).length;
      return on === 0 ? "off" : on === items.length ? "on" : "mix";
    },
    [all, effective],
  );

  return {
    all,
    approveIndex,
    docs,
    docBySection,
    draft,
    approvals,
    effective,
    differs,
    toggle,
    setMany,
    toggleDoc,
    setAllDocs,
    loadTemplate,
    reset,
    diff,
    sectionState,
    role,
    stored,
  };
}
