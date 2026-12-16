/**
 * System density — one switch for the whole app (design-system plan, item 3).
 *
 * Two modes: `comfortable` (the default, and the numbers the invoices screen
 * was approved with) and `compact`. The setting lives in localStorage, is
 * applied to `<html data-density>` so every screen and every CSS token can
 * read it, and is shared by every component that asks for it — no screen owns
 * its own copy.
 *
 * Font size is never part of the mode: density moves spacing only.
 */
import { useCallback, useSyncExternalStore } from "react";

export type SystemDensity = "comfortable" | "compact";

export const DENSITY_STORAGE_KEY = "ui.density";
const DEFAULT_DENSITY: SystemDensity = "comfortable";

const listeners = new Set<() => void>();

function normalize(value: unknown): SystemDensity {
  return value === "compact" ? "compact" : DEFAULT_DENSITY;
}

function readStored(): SystemDensity {
  if (typeof window === "undefined") return DEFAULT_DENSITY;
  try {
    // `medium` was the third mode before item 3; it resolves to comfortable so
    // a saved preference never lands on a mode that no longer exists.
    const raw = window.localStorage.getItem(DENSITY_STORAGE_KEY);
    return raw === "medium" ? DEFAULT_DENSITY : normalize(raw);
  } catch {
    return DEFAULT_DENSITY;
  }
}

function applyToDocument(density: SystemDensity) {
  if (typeof document === "undefined") return;
  document.documentElement.setAttribute("data-density", density);
}

/** Write the attribute before React renders (called from the root bootstrap). */
export function initSystemDensity() {
  applyToDocument(readStored());
}

function subscribe(listener: () => void) {
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
  };
}

export function setSystemDensity(density: SystemDensity) {
  const next = normalize(density);
  if (typeof window !== "undefined") {
    try {
      window.localStorage.setItem(DENSITY_STORAGE_KEY, next);
    } catch {
      /* a full or blocked storage keeps the in-memory value */
    }
  }
  applyToDocument(next);
  listeners.forEach((listener) => listener());
}

export function useSystemDensity() {
  const density = useSyncExternalStore(
    subscribe,
    readStored,
    () => DEFAULT_DENSITY,
  );
  const setDensity = useCallback(
    (next: SystemDensity) => setSystemDensity(next),
    [],
  );
  return { density, setDensity } as const;
}
