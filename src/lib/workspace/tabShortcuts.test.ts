import { describe, it, expect } from "vitest";
import {
  SHORTCUT_HINTS,
  isEditableTarget,
  resolveTabShortcut,
  type ShortcutEvent,
} from "./tabShortcuts";

function key(partial: Partial<ShortcutEvent>): ShortcutEvent {
  return {
    key: "",
    altKey: true,
    ctrlKey: false,
    metaKey: false,
    shiftKey: false,
    ...partial,
  };
}

describe("resolveTabShortcut", () => {
  it("jumps to a tab by its position", () => {
    expect(resolveTabShortcut(key({ code: "Digit3", key: "3" }))).toEqual({
      kind: "goto",
      index: 2,
    });
    expect(resolveTabShortcut(key({ code: "Digit1", key: "1" }))).toEqual({
      kind: "goto",
      index: 0,
    });
  });

  it("works from the key alone when the code is missing", () => {
    expect(resolveTabShortcut(key({ key: "5" }))).toEqual({
      kind: "goto",
      index: 4,
    });
  });

  it("closes the current tab, and everything with shift", () => {
    expect(resolveTabShortcut(key({ code: "KeyW", key: "w" }))).toEqual({
      kind: "close",
    });
    expect(
      resolveTabShortcut(key({ code: "KeyW", key: "W", shiftKey: true })),
    ).toEqual({ kind: "closeAll" });
  });

  it("opens the list and steps between tabs", () => {
    expect(resolveTabShortcut(key({ code: "KeyQ", key: "q" }))).toEqual({
      kind: "panel",
    });
    expect(resolveTabShortcut(key({ key: "PageDown" }))).toEqual({
      kind: "next",
    });
    expect(resolveTabShortcut(key({ key: "PageUp" }))).toEqual({
      kind: "prev",
    });
  });

  it("ignores the combos the browser keeps for itself", () => {
    expect(
      resolveTabShortcut(
        key({ code: "KeyW", key: "w", altKey: false, ctrlKey: true }),
      ),
    ).toBeNull();
    expect(
      resolveTabShortcut(
        key({ code: "KeyW", key: "w", altKey: false, metaKey: true }),
      ),
    ).toBeNull();
    expect(
      resolveTabShortcut(key({ code: "KeyW", key: "w", altKey: false })),
    ).toBeNull();
  });

  it("ignores keys it does not own", () => {
    expect(resolveTabShortcut(key({ code: "KeyZ", key: "z" }))).toBeNull();
    expect(resolveTabShortcut(key({ code: "Digit9", key: "9" }))).toBeNull();
  });
});

describe("isEditableTarget", () => {
  it("stops the shortcut while the user is typing", () => {
    expect(
      isEditableTarget({ tagName: "INPUT" } as unknown as EventTarget),
    ).toBe(true);
    expect(
      isEditableTarget({ tagName: "TEXTAREA" } as unknown as EventTarget),
    ).toBe(true);
    expect(
      isEditableTarget({
        tagName: "DIV",
        isContentEditable: true,
      } as unknown as EventTarget),
    ).toBe(true);
  });

  it("lets the shortcut through on normal elements", () => {
    expect(
      isEditableTarget({ tagName: "BUTTON" } as unknown as EventTarget),
    ).toBe(false);
    expect(isEditableTarget(null)).toBe(false);
  });
});

describe("SHORTCUT_HINTS", () => {
  it("names every shortcut the resolver answers", () => {
    const keys = SHORTCUT_HINTS.map((hint) => hint.keys);
    expect(keys).toContain("Alt+1..8");
    expect(keys).toContain("Alt+W");
    expect(keys).toContain("Alt+Q");
    expect(SHORTCUT_HINTS.every((hint) => hint.label.trim() !== "")).toBe(true);
  });
});
