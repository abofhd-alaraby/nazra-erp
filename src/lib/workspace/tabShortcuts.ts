/**
 * Keyboard shortcuts for the tabs bar (unified tabs plan, phase 2).
 *
 * The browser keeps the obvious combos for itself: Ctrl+W, Ctrl+Tab, Ctrl+Shift+Tab
 * and Ctrl+1..8 are reserved by Chrome, Edge and Safari and never reach the page.
 * So every action here hangs off Alt, and the resolver stays a pure function so
 * the mapping can be tested without a browser.
 */
export type TabShortcut =
  | { kind: "goto"; index: number }
  | { kind: "close" }
  | { kind: "closeAll" }
  | { kind: "panel" }
  | { kind: "next" }
  | { kind: "prev" };

export interface ShortcutEvent {
  code?: string;
  key: string;
  altKey: boolean;
  ctrlKey: boolean;
  metaKey: boolean;
  shiftKey: boolean;
}

/** Alt only: Ctrl/Cmd combos belong to the browser or the system. */
export function resolveTabShortcut(event: ShortcutEvent): TabShortcut | null {
  if (!event.altKey || event.ctrlKey || event.metaKey) return null;

  const digit = /^Digit([1-8])$/.exec(event.code ?? "");
  if (digit) return { kind: "goto", index: Number(digit[1]) - 1 };
  if (/^[1-8]$/.test(event.key))
    return { kind: "goto", index: Number(event.key) - 1 };

  const letter = (event.code ?? "").replace(/^Key/, "").toLowerCase();
  const key = event.key.toLowerCase();
  if (letter === "w" || key === "w") {
    return event.shiftKey ? { kind: "closeAll" } : { kind: "close" };
  }
  if (letter === "q" || key === "q") return { kind: "panel" };
  if (event.key === "PageDown") return { kind: "next" };
  if (event.key === "PageUp") return { kind: "prev" };
  return null;
}

/** A shortcut never fires while the user is typing in a field. */
export function isEditableTarget(target: EventTarget | null): boolean {
  const element = target as HTMLElement | null;
  if (!element || typeof element.tagName !== "string") return false;
  const tag = element.tagName.toLowerCase();
  if (tag === "input" || tag === "textarea" || tag === "select") return true;
  return element.isContentEditable === true;
}

/**
 * The lines the panel shows so the keys are discoverable, not folklore.
 * Keys stay separate from their labels: mixing Latin and Arabic in one string
 * scrambles the order on an RTL line.
 */
export const SHORTCUT_HINTS: ReadonlyArray<{ keys: string; label: string }> = [
  { keys: "Alt+1..8", label: "تنقّل" },
  { keys: "Alt+W", label: "اقفل" },
  { keys: "Alt+⇧W", label: "اقفل الكل" },
  { keys: "Alt+Q", label: "القائمة" },
];
