/**
 * Unified workspace tabs — model and persistence (unified tabs plan, phase 1).
 *
 * The previous store kept open screens in `sessionStorage`, so they died with
 * the browser. This module keeps the same pure-function shape but persists a
 * versioned envelope in `localStorage` (decision 327 → unified tabs).
 *
 * Identity is `pathname + record id`. Filters, sorting and paging stay inside
 * the tab they belong to; a different record opens its own tab.
 *
 * Safety rules encoded here:
 * - the storage key is scoped to user *and* company, so one company's tabs can
 *   never be restored inside another;
 * - a tab never carries a record-derived name — only the screen label and the
 *   record id — so nothing personal is written to disk;
 * - tabs restored from an earlier session start unverified and are filtered by
 *   section permission before they are shown or counted;
 * - a tab with an unsaved local edit is never dropped by the ceiling.
 *
 * Nothing here touches React — the runtime store is `workspaceTabsStore.ts`.
 */

/** Key stem; the stored key adds the user and company scope. */
export const STORAGE_KEY_BASE = "nazra:workspace-tabs:v2";
/** Pre-v2 key (sessionStorage). Never read; removed on load so nothing lingers. */
export const LEGACY_STORAGE_KEY = "nazra:workspace-tabs";
export const STORAGE_VERSION = 2;

/** Hard ceiling on open tabs. The oldest droppable tab makes room. */
export const MAX_TABS = 8;
/** Ceiling on tabs written to disk, so a corrupt payload can never grow unbounded. */
export const MAX_PERSISTED = 20;

export interface TabsScope {
  userId: string | null;
  tenantId: string | null;
}

export interface WorkspaceTab {
  /** Full URL as last visited (pathname + search). */
  path: string;
  /** Screen label from the route map — never derived from the record. */
  label: string;
  /** Record the tab points at (`?id=`), used for identity only. */
  recordId: string | null;
  /** Pinned tabs are never dropped by the ceiling nor by "close others". */
  pinned: boolean;
  /** Creation time; picks the oldest tab when the ceiling is reached. */
  openedAt: number;
  /** False while a tab restored from disk has not been opened in this session. */
  verified: boolean;
  /** Unsaved local edit on this screen. Runtime only, never persisted. */
  dirty: boolean;
}

export interface TabsEnvelope {
  v: number;
  savedAt: number;
  tabs: WorkspaceTab[];
  /** The tab the user was on, so the next session can open where they left. */
  active?: string | null;
}

type StorageLike = Pick<Storage, "getItem" | "setItem" | "removeItem">;

const noopStorage: StorageLike = {
  getItem: () => null,
  setItem: () => undefined,
  removeItem: () => undefined,
};

const UNSCOPED: TabsScope = { userId: null, tenantId: null };

/** localStorage, or a no-op stand-in during SSR / when storage is blocked. */
export function defaultStorage(): StorageLike {
  try {
    if (typeof window === "undefined" || !window.localStorage)
      return noopStorage;
    return window.localStorage;
  } catch {
    return noopStorage;
  }
}

/** One storage key per user *and* company. */
export function storageKeyFor(scope: TabsScope = UNSCOPED): string {
  return `${STORAGE_KEY_BASE}:${scope.userId ?? "anon"}:${scope.tenantId ?? "none"}`;
}

/** The record a URL points at, when it carries one. */
export function recordIdOf(search = ""): string | null {
  const params = new URLSearchParams(
    search.startsWith("?") ? search.slice(1) : search,
  );
  const id = params.get("id");
  return id && id.trim() ? id : null;
}

/** `/invoices` + `?id=42` → `/invoices?id=42`; a bare `?` is dropped. */
export function tabPath(pathname: string, search = ""): string {
  const query = search.startsWith("?") ? search.slice(1) : search;
  return query ? `${pathname}?${query}` : pathname;
}

/** Tab identity: the screen plus the record it shows. Filters never enter it. */
export function tabIdentity(pathname: string, search = ""): string {
  const recordId = recordIdOf(search);
  return recordId ? `${pathname}?id=${recordId}` : pathname;
}

export function pathnameOf(path: string): string {
  return path.split("?")[0];
}

function oldestIndex(
  tabs: WorkspaceTab[],
  skip: (tab: WorkspaceTab) => boolean,
): number {
  let index = -1;
  for (let i = 0; i < tabs.length; i += 1) {
    if (skip(tabs[i])) continue;
    if (index < 0 || tabs[i].openedAt < tabs[index].openedAt) index = i;
  }
  return index;
}

/**
 * Drop the oldest tab until the list fits. Tabs with an unsaved edit and pinned
 * tabs are never dropped; when nothing may be dropped the list stays over the
 * ceiling so the bar can ask instead of losing work.
 */
export function trimTabs(
  tabs: WorkspaceTab[],
  max: number = MAX_TABS,
): WorkspaceTab[] {
  if (tabs.length <= max) return tabs;
  const next = [...tabs];
  while (next.length > max) {
    const droppable = oldestIndex(next, (tab) => tab.dirty || tab.pinned);
    if (droppable < 0) break;
    next.splice(droppable, 1);
  }
  return next;
}

/** Focus the tab for this screen, or open it; returns the same list when unchanged. */
export function openTab(
  tabs: WorkspaceTab[],
  incoming: { pathname: string; search?: string; label: string },
  now: number = Date.now(),
): WorkspaceTab[] {
  const search = incoming.search ?? "";
  const identity = tabIdentity(incoming.pathname, search);
  const path = tabPath(incoming.pathname, search);
  const index = tabs.findIndex((tab) => tabIdentity(tab.path) === identity);

  if (index >= 0) {
    const current = tabs[index];
    // The user is on it now: verified, filters refreshed, name refreshed.
    if (
      current.path === path &&
      current.label === incoming.label &&
      current.verified
    )
      return tabs;
    const next = [...tabs];
    next[index] = { ...current, path, label: incoming.label, verified: true };
    return next;
  }

  return trimTabs([
    ...tabs,
    {
      path,
      label: incoming.label,
      recordId: recordIdOf(search),
      pinned: false,
      openedAt: now,
      verified: true,
      dirty: false,
    },
  ]);
}

/** Pinned screens always sit at the front, in the order the user arranged them. */
export function orderTabs(tabs: WorkspaceTab[]): WorkspaceTab[] {
  const pinned = tabs.filter((tab) => tab.pinned);
  const rest = tabs.filter((tab) => !tab.pinned);
  if (pinned.length === 0 || rest.length === 0) return tabs;
  const ordered = [...pinned, ...rest];
  return ordered.every((tab, index) => tab === tabs[index]) ? tabs : ordered;
}

/**
 * Move one tab where the user dropped it. The pinned group and the open group
 * keep their own order: a drag across the separator is refused rather than
 * silently pinning or unpinning a screen.
 */
export function moveTab(
  tabs: WorkspaceTab[],
  fromIdentity: string,
  toIdentity: string,
): WorkspaceTab[] {
  const fromKey = tabIdentity(fromIdentity);
  const toKey = tabIdentity(toIdentity);
  const fromIndex = tabs.findIndex((tab) => tabIdentity(tab.path) === fromKey);
  const toIndex = tabs.findIndex((tab) => tabIdentity(tab.path) === toKey);
  if (fromIndex < 0 || toIndex < 0 || fromIndex === toIndex) return tabs;
  if (tabs[fromIndex].pinned !== tabs[toIndex].pinned) return tabs;
  const next = [...tabs];
  const [moved] = next.splice(fromIndex, 1);
  next.splice(toIndex, 0, moved);
  return next;
}

/** A pinned tab never closes; it leaves only after the user unpins it. */
export function closeTab(
  tabs: WorkspaceTab[],
  identity: string,
): WorkspaceTab[] {
  const keep = tabIdentity(identity);
  const next = tabs.filter(
    (tab) => tab.pinned || tabIdentity(tab.path) !== keep,
  );
  return next.length === tabs.length ? tabs : next;
}

/** "Close all" spares pinned tabs — a pin that close-all removes is not a pin. */
export function closeAllTabs(tabs: WorkspaceTab[]): WorkspaceTab[] {
  const kept = tabs.filter((tab) => tab.pinned);
  return kept.length === tabs.length ? tabs : kept;
}

/** Pin or unpin a tab. Pinning keeps the tab where it is; the bar groups pinned first. */
export function setPinned(
  tabs: WorkspaceTab[],
  identity: string,
  pinned: boolean,
): WorkspaceTab[] {
  const key = tabIdentity(identity);
  if (
    !tabs.some((tab) => tabIdentity(tab.path) === key && tab.pinned !== pinned)
  )
    return tabs;
  return orderTabs(
    tabs.map((tab) =>
      tabIdentity(tab.path) === key ? { ...tab, pinned } : tab,
    ),
  );
}

/** "Close others" always spares pinned tabs and the tab the user is on. */
export function closeOtherTabs(
  tabs: WorkspaceTab[],
  identity: string,
): WorkspaceTab[] {
  const keep = tabIdentity(identity);
  return tabs.filter((tab) => tab.pinned || tabIdentity(tab.path) === keep);
}

/** A restored tab is verified once the user opens it in this session. */
export function markVerified(
  tabs: WorkspaceTab[],
  identity: string,
): WorkspaceTab[] {
  const key = tabIdentity(identity);
  if (!tabs.some((tab) => tabIdentity(tab.path) === key && !tab.verified))
    return tabs;
  return tabs.map((tab) =>
    tabIdentity(tab.path) === key ? { ...tab, verified: true } : tab,
  );
}

export function setDirty(
  tabs: WorkspaceTab[],
  identity: string,
  dirty: boolean,
): WorkspaceTab[] {
  const key = tabIdentity(identity);
  if (!tabs.some((tab) => tabIdentity(tab.path) === key && tab.dirty !== dirty))
    return tabs;
  return tabs.map((tab) =>
    tabIdentity(tab.path) === key ? { ...tab, dirty } : tab,
  );
}

/** Shape guard for anything read from storage. Junk is dropped, never thrown. */
export function sanitizeTabs(value: unknown): WorkspaceTab[] {
  if (!Array.isArray(value)) return [];
  const seen = new Set<string>();
  const tabs: WorkspaceTab[] = [];
  for (const entry of value) {
    if (!entry || typeof entry !== "object") continue;
    const tab = entry as Partial<WorkspaceTab>;
    if (typeof tab.path !== "string" || !tab.path.startsWith("/")) continue;
    const path = tabPath(tab.path);
    const identity = tabIdentity(path);
    if (seen.has(identity)) continue;
    seen.add(identity);
    tabs.push({
      path,
      // Record-derived names are never stored; anything else is a screen label.
      label:
        typeof tab.label === "string" && tab.label.trim()
          ? tab.label
          : pathnameOf(path),
      recordId: recordIdOf(path),
      pinned: tab.pinned === true,
      openedAt:
        typeof tab.openedAt === "number" && Number.isFinite(tab.openedAt)
          ? tab.openedAt
          : 0,
      // A tab coming back from disk must be re-checked before it counts.
      verified: false,
      dirty: false,
    });
  }
  tabs.sort((a, b) => a.openedAt - b.openedAt);
  return tabs.slice(Math.max(0, tabs.length - MAX_PERSISTED));
}

/** Any other shape (older version, garbage, null) restores nothing. */
export interface TabsSnapshot {
  tabs: WorkspaceTab[];
  active: string | null;
}

/** Everything a saved session carries; junk is dropped, never thrown. */
export function parseEnvelope(raw: string | null): TabsSnapshot {
  if (!raw) return { tabs: [], active: null };
  try {
    const parsed = JSON.parse(raw) as Partial<TabsEnvelope> | null;
    if (!parsed || typeof parsed !== "object" || parsed.v !== STORAGE_VERSION)
      return { tabs: [], active: null };
    const tabs = sanitizeTabs(parsed.tabs);
    const active = typeof parsed.active === "string" ? parsed.active : null;
    return {
      tabs,
      active:
        active && tabs.some((tab) => tabIdentity(tab.path) === active)
          ? active
          : null,
    };
  } catch {
    return { tabs: [], active: null };
  }
}

export function parseTabsEnvelope(raw: string | null): WorkspaceTab[] {
  return parseEnvelope(raw).tabs;
}

export function serializeTabs(
  tabs: WorkspaceTab[],
  now: number = Date.now(),
  active: string | null = null,
): string {
  const payload: TabsEnvelope = {
    v: STORAGE_VERSION,
    savedAt: now,
    tabs: sanitizeTabs(tabs),
    active,
  };
  return JSON.stringify(payload);
}

export function loadEnvelope(
  storage: StorageLike = defaultStorage(),
  scope: TabsScope = UNSCOPED,
): TabsSnapshot {
  try {
    storage.removeItem(LEGACY_STORAGE_KEY);
  } catch {
    /* ignore */
  }
  try {
    return parseEnvelope(storage.getItem(storageKeyFor(scope)));
  } catch {
    return { tabs: [], active: null };
  }
}

export function loadTabs(
  storage: StorageLike = defaultStorage(),
  scope: TabsScope = UNSCOPED,
): WorkspaceTab[] {
  return loadEnvelope(storage, scope).tabs;
}

export function saveTabs(
  tabs: WorkspaceTab[],
  storage: StorageLike = defaultStorage(),
  scope: TabsScope = UNSCOPED,
  active: string | null = null,
): void {
  try {
    storage.setItem(
      storageKeyFor(scope),
      serializeTabs(tabs, Date.now(), active),
    );
  } catch {
    /* quota or private mode — tabs keep working for this session */
  }
}

export function clearTabs(
  storage: StorageLike = defaultStorage(),
  scope: TabsScope = UNSCOPED,
): void {
  try {
    storage.removeItem(storageKeyFor(scope));
  } catch {
    /* ignore */
  }
}
