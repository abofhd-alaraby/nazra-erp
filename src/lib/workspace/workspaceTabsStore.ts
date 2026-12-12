/**
 * Runtime store for workspace tabs (unified tabs plan, phase 1).
 *
 * One module-level store, one subscription, debounced writes. Only the tabs bar
 * subscribes, so opening or closing a tab never re-renders the screen behind it.
 *
 * The store never decides what the user may see: the bar passes an
 * `isAllowed(pathname)` predicate built from section permissions, and restored
 * tabs that fail it are dropped before they are shown or counted.
 */
import { useEffect, useId, useSyncExternalStore } from "react";
import {
  MAX_TABS,
  clearTabs,
  closeAllTabs,
  closeOtherTabs,
  closeTab,
  loadEnvelope,
  markVerified,
  moveTab,
  openTab,
  pathnameOf,
  saveTabs,
  orderTabs,
  setDirty,
  setPinned,
  tabIdentity,
  trimTabs,
  type TabsScope,
  type WorkspaceTab,
} from "./workspaceTabs";

export interface TabsSnapshot {
  tabs: WorkspaceTab[];
  activeIdentity: string | null;
  hydrated: boolean;
  /** True when the ceiling was reached but every candidate had unsaved work. */
  overCeiling: boolean;
  /** Tabs that came back from the last session, for the restore strip. */
  restoredCount: number;
  /** The tab the last session was on, until the bar acts on it once. */
  restoredActive: string | null;
}

const WRITE_DELAY_MS = 250;

const EMPTY: TabsSnapshot = {
  tabs: [],
  activeIdentity: null,
  hydrated: false,
  overCeiling: false,
  restoredCount: 0,
  restoredActive: null,
};

let snapshot: TabsSnapshot = EMPTY;
let scope: TabsScope = { userId: null, tenantId: null };
let scopeKnown = false;
let isAllowed: ((pathname: string) => boolean) | null = null;
const listeners = new Set<() => void>();
let writeTimer: ReturnType<typeof setTimeout> | null = null;

function emit(next: TabsSnapshot): void {
  snapshot = next;
  for (const listener of listeners) listener();
}

function scheduleSave(): void {
  if (typeof window === "undefined") return;
  if (writeTimer) clearTimeout(writeTimer);
  writeTimer = setTimeout(() => {
    writeTimer = null;
    saveTabs(snapshot.tabs, undefined, scope, snapshot.activeIdentity);
  }, WRITE_DELAY_MS);
}

/** Write immediately — used on pagehide so a closed browser never loses tabs. */
export function flushTabs(): void {
  if (writeTimer) {
    clearTimeout(writeTimer);
    writeTimer = null;
  }
  saveTabs(snapshot.tabs, undefined, scope, snapshot.activeIdentity);
}

export function subscribeTabs(listener: () => void): () => void {
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
  };
}

export function getTabsSnapshot(): TabsSnapshot {
  return snapshot;
}

/** Narrow subscription: re-renders only when the active tab changes. */
function getActiveIdentity(): string | null {
  return snapshot.activeIdentity;
}

function allowedTabs(tabs: WorkspaceTab[]): WorkspaceTab[] {
  if (!isAllowed) return tabs;
  return tabs.filter((tab) => isAllowed?.(pathnameOf(tab.path)) ?? true);
}

/**
 * Point the store at the signed-in user and company. Learning the scope for the
 * first time only re-reads storage; a real switch (another user or company)
 * starts from a clean slate so no tab crosses tenants.
 */
export function setTabsScope(next: TabsScope): void {
  const changed =
    next.userId !== scope.userId || next.tenantId !== scope.tenantId;
  if (!changed) return;
  const previous = scope;
  // Only a real change counts: the first time the user or the company arrives
  // (null → value) is the same session, not a switch. Treating it as a switch
  // wiped the tab the current screen had just registered.
  const switchedUser =
    previous.userId !== null &&
    next.userId !== null &&
    previous.userId !== next.userId;
  const switchedTenant =
    previous.tenantId !== null &&
    next.tenantId !== null &&
    previous.tenantId !== next.tenantId;
  const switching = scopeKnown && (switchedUser || switchedTenant);
  scope = next;
  scopeKnown = true;
  if (switching) {
    // The previous company's tabs are discarded; the new company's saved tabs
    // load on the next hydrate, and the screen on show registers again.
    clearTabs(undefined, previous);
    emit({ ...EMPTY, hydrated: false });
  }
}

/** Read persisted tabs once, after mount and once permissions are known. */
export function hydrateTabs(): void {
  if (snapshot.hydrated) return;
  if (!scopeKnown) return;
  // Tabs opened in this session are already verified and win over a stored copy.
  const envelope = loadEnvelope(undefined, scope);
  const session = new Set(snapshot.tabs.map((tab) => tabIdentity(tab.path)));
  const stored = allowedTabs(envelope.tabs).filter(
    (tab) => !session.has(tabIdentity(tab.path)),
  );
  const merged = orderTabs(
    trimTabs(
      [...stored, ...snapshot.tabs].sort((a, b) => a.openedAt - b.openedAt),
    ),
  );
  const restoredActive =
    envelope.active &&
    merged.some((tab) => tabIdentity(tab.path) === envelope.active)
      ? envelope.active
      : null;
  emit({
    ...snapshot,
    tabs: merged,
    hydrated: true,
    restoredCount: stored.length,
    restoredActive,
  });
}

/** The bar tells the store how to check a pathname before showing it. */
export function setTabPermissionCheck(
  check: ((pathname: string) => boolean) | null,
): void {
  isAllowed = check;
}

/** Register the screen the user is on: focus its tab or open a new one. */
export function registerScreen(
  pathname: string,
  search: string,
  label: string,
): void {
  const identity = tabIdentity(pathname, search);
  const tabs = openTab(snapshot.tabs, { pathname, search, label });
  const overCeiling = tabs.length > MAX_TABS;
  if (
    tabs === snapshot.tabs &&
    snapshot.activeIdentity === identity &&
    snapshot.overCeiling === overCeiling
  ) {
    return;
  }
  emit({ ...snapshot, tabs, activeIdentity: identity, overCeiling });
  scheduleSave();
}

/** Close a tab; returns the tabs that remain so the caller can navigate. */
export function closeScreen(identity: string): WorkspaceTab[] {
  const tabs = closeTab(snapshot.tabs, identity);
  if (tabs.length === snapshot.tabs.length) return snapshot.tabs;
  const activeIdentity =
    snapshot.activeIdentity === tabIdentity(identity)
      ? null
      : snapshot.activeIdentity;
  emit({ ...snapshot, tabs, activeIdentity });
  scheduleSave();
  return tabs;
}

/** Close every tab except `identity` and the pinned ones — one confirmation, not one per tab. */
export function closeOtherScreens(identity: string): WorkspaceTab[] {
  const tabs = closeOtherTabs(snapshot.tabs, identity);
  emit({ ...snapshot, tabs, activeIdentity: tabIdentity(identity) });
  scheduleSave();
  return tabs;
}

/** Close everything except pinned tabs; returns what stayed open. */
export function closeAllScreens(): WorkspaceTab[] {
  const tabs = closeAllTabs(snapshot.tabs);
  if (tabs === snapshot.tabs) return tabs;
  emit({ ...snapshot, tabs, activeIdentity: null });
  scheduleSave();
  return tabs;
}

/** Drag-and-drop reorder: within the pinned group or within the open group. */
export function moveScreen(fromIdentity: string, toIdentity: string): void {
  const tabs = moveTab(snapshot.tabs, fromIdentity, toIdentity);
  if (tabs === snapshot.tabs) return;
  emit({ ...snapshot, tabs });
  scheduleSave();
}

/** Pin or unpin one tab. A pinned tab survives close-all, close-others and the ceiling. */
export function setScreenPinned(identity: string, pinned: boolean): void {
  const tabs = setPinned(snapshot.tabs, identity, pinned);
  if (tabs === snapshot.tabs) return;
  emit({ ...snapshot, tabs });
  scheduleSave();
}

/** Company switch (and sign-out) start from a clean slate. */
export function resetTabs(): void {
  clearTabs(undefined, scope);
  emit({ ...EMPTY, hydrated: true });
}

/** The user answered the restore strip: stop offering the last session. */
export function dismissRestore(): void {
  if (snapshot.restoredCount === 0 && snapshot.restoredActive === null) return;
  emit({ ...snapshot, restoredCount: 0, restoredActive: null });
}

/** The bar takes the restored tab once, so it only navigates one time. */
export function consumeRestoredActive(): string | null {
  const identity = snapshot.restoredActive;
  if (identity) emit({ ...snapshot, restoredActive: null });
  return identity;
}

/** "Start fresh": the last session is dropped, storage included. */
export function startFresh(): void {
  clearTabs(undefined, scope);
  emit({ ...EMPTY, hydrated: true });
}

/** A screen reports whether it holds an unsaved edit. */
export function markTabDirty(identity: string, dirty: boolean): void {
  const tabs = setDirty(snapshot.tabs, identity, dirty);
  if (tabs === snapshot.tabs) return;
  emit({ ...snapshot, tabs });
}

/** Dirty sources per tab: one screen can host more than one form. */
const dirtySources = new Map<string, Set<string>>();

function setDirtySource(
  identity: string,
  sourceId: string,
  dirty: boolean,
): void {
  const sources = dirtySources.get(identity) ?? new Set<string>();
  if (dirty) sources.add(sourceId);
  else sources.delete(sourceId);
  if (sources.size > 0) dirtySources.set(identity, sources);
  else dirtySources.delete(identity);
  markTabDirty(identity, sources.size > 0);
}

/** A restored tab stops being unverified once the user opens it. */
export function markScreenVerified(identity: string): void {
  const tabs = markVerified(snapshot.tabs, identity);
  if (tabs === snapshot.tabs) return;
  emit({ ...snapshot, tabs });
}

export function useWorkspaceTabs(): TabsSnapshot {
  const snap = useSyncExternalStore(
    subscribeTabs,
    getTabsSnapshot,
    getTabsSnapshot,
  );

  useEffect(() => {
    hydrateTabs();
    const onHide = () => flushTabs();
    window.addEventListener("pagehide", onHide);
    return () => window.removeEventListener("pagehide", onHide);
  }, []);

  return snap;
}

/**
 * Screen contract for unsaved work — two lines in any screen that holds a draft:
 *
 *   const dirty = formState.isDirty;
 *   useTabDirty(dirty);
 *
 * Several forms may live on one screen, so each hook instance is its own source
 * and the tab stays dirty while any of them reports unsaved work. The tab then
 * never disappears with the edit inside it.
 */
export function useTabDirty(isDirty: boolean): void {
  const sourceId = useId();
  // The store's active tab changes on every navigation the bar records, so it
  // re-runs the effect below without importing a router hook: a screen must
  // render outside RouterProvider too (unit tests, storybook-style previews).
  const activeIdentity = useSyncExternalStore(
    subscribeTabs,
    getActiveIdentity,
    getActiveIdentity,
  );

  useEffect(() => {
    if (typeof window === "undefined") return;
    // The address bar is the truth about which screen rendered.
    const identity = tabIdentity(
      window.location.pathname,
      window.location.search,
    );
    setDirtySource(identity, sourceId, isDirty);
    return () => setDirtySource(identity, sourceId, false);
  }, [activeIdentity, sourceId, isDirty]);
}
