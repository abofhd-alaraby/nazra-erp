import { useCallback, useMemo, useState } from "react";
import {
  SECTIONS,
  ACTIONS,
  type ActionKey,
  type SectionKey,
} from "@/lib/permissions/sections";
import {
  ALL_ITEMS,
  DOC_TYPES,
  itemId,
  type CatalogItem,
  type DocType,
} from "@/lib/permissions/featureCatalog";

export interface MatrixRow {
  section: string;
  action: ActionKey;
  role_baseline: boolean;
  section_permission: boolean;
  override_value: boolean | null;
}

export interface ApprovalGrant {
  by?: string;
  at?: string;
}

export interface V21Raw {
  matrixRows: MatrixRow[];
  /** itemId -> stored override. null = the feature table is not deployed yet (fail closed) */
  featureOverrides: Record<string, boolean> | null;
  /** granted doc types. null = the approval table is not deployed yet (fail closed, nothing granted) */
  approvals: Partial<Record<DocType, ApprovalGrant>> | null;
}

export type Draft = Record<string, boolean | null>;

export const isTogglable = (it: CatalogItem) => !it.lockedHere;

export function useV21Draft(raw: V21Raw, isAdminUser: boolean) {
  const roleValue = useMemo(() => {
    const m: Record<string, boolean> = {};
    raw.matrixRows.forEach((r) => {
      m[itemId(r.section, r.action)] = Boolean(
        r.role_baseline || r.section_permission,
      );
    });
    return m;
  }, [raw.matrixRows]);

  const stored = useMemo<Draft>(() => {
    const d: Draft = {};
    SECTIONS.forEach((s) =>
      ALL_ITEMS[s.key].forEach((it) => (d[it.id] = null)),
    );
    raw.matrixRows.forEach((r) => {
      d[itemId(r.section, r.action)] = r.override_value;
    });
    if (raw.featureOverrides) {
      Object.entries(raw.featureOverrides).forEach(([k, v]) => {
        if (k in d) d[k] = v;
      });
    }
    return d;
  }, [raw.matrixRows, raw.featureOverrides]);

  const storedApprovals = useMemo(() => {
    const m = {} as Record<DocType, boolean>;
    DOC_TYPES.forEach((d) => (m[d.key] = Boolean(raw.approvals?.[d.key])));
    return m;
  }, [raw.approvals]);

  const [draftState, setDraft] = useState<Draft | null>(null);
  const [apprState, setAppr] = useState<Record<DocType, boolean> | null>(null);
  const draft = draftState ?? stored;
  const approvals = apprState ?? storedApprovals;

  const role = useCallback(
    (it: CatalogItem) =>
      it.kind === "action" ? Boolean(roleValue[it.id]) : false,
    [roleValue],
  );
  const effective = useCallback(
    (it: CatalogItem) => {
      if (it.lockedHere) return false;
      if (isAdminUser && it.kind === "action") return true;
      const o = draft[it.id];
      return o === null || o === undefined ? role(it) : o;
    },
    [draft, role, isAdminUser],
  );
  const differs = useCallback(
    (it: CatalogItem) => !it.lockedHere && effective(it) !== role(it),
    [effective, role],
  );

  const setMany = useCallback(
    (items: CatalogItem[], fn: (it: CatalogItem) => boolean | null) => {
      setDraft((prev) => {
        const next = { ...(prev ?? stored) };
        items.filter(isTogglable).forEach((it) => (next[it.id] = fn(it)));
        return next;
      });
    },
    [stored],
  );
  const toggle = useCallback(
    (it: CatalogItem) => setMany([it], () => !effective(it)),
    [setMany, effective],
  );
  const toggleDoc = useCallback(
    (d: DocType) =>
      setAppr((p) => ({
        ...(p ?? storedApprovals),
        [d]: !(p ?? storedApprovals)[d],
      })),
    [storedApprovals],
  );
  const setAllDocs = useCallback(
    (v: boolean) =>
      setAppr(
        () =>
          Object.fromEntries(DOC_TYPES.map((d) => [d.key, v])) as Record<
            DocType,
            boolean
          >,
      ),
    [],
  );

  const loadTemplate = useCallback(
    (tpl: Record<string, Partial<Record<ActionKey, boolean | null>>>) => {
      const next: Draft = {};
      SECTIONS.forEach((s) =>
        ALL_ITEMS[s.key].forEach((it) => (next[it.id] = null)),
      );
      Object.entries(tpl).forEach(([sec, flags]) =>
        ACTIONS.forEach((a) => {
          const k = itemId(sec, a);
          if (k in next) next[k] = flags[a] ?? null;
        }),
      );
      setDraft(next);
    },
    [],
  );

  const reset = useCallback(() => {
    setDraft(null);
    setAppr(null);
  }, []);

  /** changes to send to save_user_permissions / save_user_feature_overrides */
  const diff = useMemo(() => {
    const matrix: Record<string, Record<string, boolean | null>> = {};
    const features: Record<string, Record<string, boolean | null>> = {};
    let matrixCount = 0;
    let featureCount = 0;
    SECTIONS.forEach((s) =>
      ALL_ITEMS[s.key].forEach((it) => {
        if (it.lockedHere) return;
        const a = draft[it.id] ?? null;
        const b = stored[it.id] ?? null;
        if (a === b) return;
        const bucket = it.kind === "action" ? matrix : features;
        // delete appears twice in the catalogue only as a sensitive row, never twice as a basic one
        (bucket[s.key] ??= {})[it.key] = a;
        if (it.kind === "action") matrixCount += 1;
        else featureCount += 1;
      }),
    );
    const approvalsChanged: Record<string, boolean> = {};
    DOC_TYPES.forEach((d) => {
      if (approvals[d.key] !== storedApprovals[d.key])
        approvalsChanged[d.key] = approvals[d.key];
    });
    return {
      matrix,
      features,
      matrixCount,
      featureCount,
      permissionChanges: matrixCount + featureCount,
      approvalsChanged,
      approvalChanges: Object.keys(approvalsChanged).length,
    };
  }, [draft, stored, approvals, storedApprovals]);

  const sectionState = useCallback(
    (section: SectionKey) => {
      const items = ALL_ITEMS[section].filter(isTogglable);
      const on = items.filter(effective).length;
      return on === 0 ? "off" : on === items.length ? "on" : "mix";
    },
    [effective],
  );

  return {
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
