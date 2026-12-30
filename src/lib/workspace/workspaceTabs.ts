/**
 * Multi-screen tabs store (decision 327; the unified bar was approved 13 Dec 2026).
 *
 * One fixed bar sits under the header on every screen. Its state lives in
 * `localStorage` — not `sessionStorage` as before — so the open tabs are still
 * there after the browser or the app is closed. The home screen is pinned:
 * always first, never closed. The cap is 8 tabs.
 */

export interface WorkspaceTab {
  path: string;
  label: string;
  /** Pinned tabs stay at the head of the bar and cannot be closed. */
  pinned?: boolean;
  /** Refreshed whenever the screen is shown; the cap drops the least recently used tab. */
  openedAt: number;
}

export const MAX_TABS = 8;
export const HOME_PATH = "/dashboard";
export const HOME_LABEL = "لوحة التحكم";
export const STORAGE_KEY = "nazra:workspace-tabs:v2";
/** The old sessionStorage key; read once so nobody loses their tabs on the upgrade. */
const LEGACY_KEY = "nazra:workspace-tabs";

const basePath = (p: string) => p.split("?")[0];

/** Two screens are the same tab when their path matches, whatever their query string. */
export function sameScreen(a: string, b: string): boolean {
  return basePath(a) === basePath(b);
}

function pinnedTab(now: number): WorkspaceTab {
  return { path: HOME_PATH, label: HOME_LABEL, pinned: true, openedAt: now };
}

/** Drops junk, removes duplicates, guarantees the pinned home tab and applies the cap. */
function normalize(input: unknown[], now = Date.now()): WorkspaceTab[] {
  const out: WorkspaceTab[] = [];
  const seen = new Set<string>();
  for (const raw of input) {
    if (!raw || typeof raw !== "object") continue;
    const candidate = raw as Partial<WorkspaceTab>;
    if (typeof candidate.path !== "string" || !candidate.path) continue;
    const key = basePath(candidate.path);
    if (seen.has(key)) continue;
    seen.add(key);
    out.push({
      path: candidate.path,
      label:
        typeof candidate.label === "string" && candidate.label
          ? candidate.label
          : key,
      pinned: key === HOME_PATH,
      openedAt: Number.isFinite(candidate.openedAt)
        ? Number(candidate.openedAt)
        : now,
    });
  }
  if (!seen.has(HOME_PATH)) out.unshift(pinnedTab(now));
  return cap(out);
}

/** Keeps the pinned tab plus the most recently used screens, in their current order. */
function cap(tabs: WorkspaceTab[]): WorkspaceTab[] {
  if (tabs.length <= MAX_TABS) return tabs;
  const pinned = tabs.filter((t) => t.pinned);
  const movable = tabs.filter((t) => !t.pinned);
  const keep = new Set(
    [...movable]
      .sort((a, b) => b.openedAt - a.openedAt)
      .slice(0, Math.max(0, MAX_TABS - pinned.length))
      .map((t) => t.path),
  );
  return tabs.filter((t) => t.pinned || keep.has(t.path));
}

/** Opens a screen, or refreshes it in place when it is already a tab. */
export function openTab(
  tabs: WorkspaceTab[],
  tab: { path: string; label: string },
  now = Date.now(),
): WorkspaceTab[] {
  const key = basePath(tab.path);
  const index = tabs.findIndex((t) => basePath(t.path) === key);
  if (index >= 0) {
    const existing = tabs[index];
    const next = tabs.slice();
    next[index] = {
      ...existing,
      path: tab.path,
      label: tab.label || existing.label,
      openedAt: now,
    };
    return next;
  }
  return cap([
    ...tabs,
    {
      path: tab.path,
      label: tab.label,
      pinned: key === HOME_PATH,
      openedAt: now,
    },
  ]);
}

/** Closes one screen. The pinned tab is never closed. */
export function closeTab(tabs: WorkspaceTab[], path: string): WorkspaceTab[] {
  return tabs.filter((t) => t.pinned || !sameScreen(t.path, path));
}

/** Closes everything except the given screen (and the pinned tab). */
export function closeOthers(
  tabs: WorkspaceTab[],
  path: string,
): WorkspaceTab[] {
  return tabs.filter((t) => t.pinned || sameScreen(t.path, path));
}

/** Closes everything that can be closed; the pinned tab stays. */
export function closeAll(tabs: WorkspaceTab[]): WorkspaceTab[] {
  return tabs.filter((t) => t.pinned);
}

/** Moves a tab to another tab's position. Pinned tabs keep the head of the bar. */
export function reorderTabs(
  tabs: WorkspaceTab[],
  activePath: string,
  overPath: string,
): WorkspaceTab[] {
  const from = tabs.findIndex((t) => t.path === activePath);
  const to = tabs.findIndex((t) => t.path === overPath);
  if (from < 0 || to < 0 || from === to) return tabs;
  if (tabs[from].pinned || tabs[to].pinned) return tabs;
  const next = tabs.slice();
  const [moved] = next.splice(from, 1);
  next.splice(to, 0, moved);
  return next;
}

/**
 * Where to go after closing a tab: the neighbouring tab when the closed screen
 * was the one on display, otherwise nowhere.
 */
export function routeAfterClose(
  tabs: WorkspaceTab[],
  closedPath: string,
  currentPath: string,
): string | null {
  if (!sameScreen(currentPath, closedPath)) return null;
  const rest = closeTab(tabs, closedPath);
  const fallback = rest[rest.length - 1];
  return fallback ? fallback.path : HOME_PATH;
}

/**
 * The compact bar shows a few chips plus a "+N" for the rest. The screen on
 * display always stays visible, so the bar never hides where you are.
 */
export function compactVisible(
  tabs: WorkspaceTab[],
  currentPath: string,
  limit = 3,
): { visible: WorkspaceTab[]; hidden: number } {
  if (tabs.length <= limit) return { visible: tabs, hidden: 0 };
  const visible = tabs.slice(0, limit);
  if (!visible.some((t) => sameScreen(t.path, currentPath))) {
    const active = tabs.find((t) => sameScreen(t.path, currentPath));
    if (active) visible[limit - 1] = active;
  }
  return { visible, hidden: tabs.length - visible.length };
}

export function loadTabs(): WorkspaceTab[] {
  if (typeof window === "undefined") return normalize([]);
  try {
    const raw = window.localStorage.getItem(STORAGE_KEY);
    if (raw) return normalize(JSON.parse(raw));
    const legacy = window.sessionStorage.getItem(LEGACY_KEY);
    if (legacy) {
      const parsed = JSON.parse(legacy);
      if (Array.isArray(parsed)) return normalize(parsed);
    }
  } catch {
    /* storage blocked or corrupt: start from the pinned home tab */
  }
  return normalize([]);
}

export function saveTabs(tabs: WorkspaceTab[]): void {
  if (typeof window === "undefined") return;
  try {
    window.localStorage.setItem(STORAGE_KEY, JSON.stringify(tabs));
    window.sessionStorage.removeItem(LEGACY_KEY);
  } catch {
    /* storage full or blocked: the bar still works for this session */
  }
}

/* ---------------------------------------------------------------- *
 * Store the bars read from. Both bars (desktop + compact) are mounted
 * at once, so one shared snapshot keeps them in step.
 * ---------------------------------------------------------------- */

const EMPTY: WorkspaceTab[] = [];
let snapshot: WorkspaceTab[] | null = null;
const listeners = new Set<() => void>();

function emit(): void {
  listeners.forEach((listener) => listener());
}

export function getTabsSnapshot(): WorkspaceTab[] {
  if (snapshot === null) snapshot = loadTabs();
  return snapshot;
}

export function getServerTabsSnapshot(): WorkspaceTab[] {
  return EMPTY;
}

export function subscribeTabs(listener: () => void): () => void {
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
  };
}

export function commitTabs(next: WorkspaceTab[]): void {
  snapshot = next;
  saveTabs(next);
  emit();
}

/** Another window changed the tabs; re-read them. */
export function refreshTabsFromStorage(): void {
  snapshot = loadTabs();
  emit();
}

/** Opens the given screen if it is not a tab yet, and makes it the most recent. */
export function trackScreen(path: string, label: string): void {
  const current = getTabsSnapshot();
  const next = openTab(current, { path, label });
  const unchanged =
    next.length === current.length &&
    next.every(
      (tab, i) =>
        tab.path === current[i].path && tab.label === current[i].label,
    );
  if (unchanged) return;
  commitTabs(next);
}
