import { describe, it, expect } from "vitest";
import {
  LEGACY_STORAGE_KEY,
  MAX_TABS,
  STORAGE_VERSION,
  closeAllTabs,
  closeOtherTabs,
  closeTab,
  loadTabs,
  moveTab,
  openTab,
  orderTabs,
  sanitizeTabs,
  setPinned,
  saveTabs,
  storageKeyFor,
  tabIdentity,
  trimTabs,
  type TabsScope,
  type WorkspaceTab,
} from "./workspaceTabs";

const SCOPE: TabsScope = { userId: "user-1", tenantId: "tenant-1" };

function tab(
  path: string,
  openedAt = 0,
  extra: Partial<WorkspaceTab> = {},
): WorkspaceTab {
  return {
    path,
    label: "شاشة",
    recordId: path.includes("?id=") ? path.split("?id=")[1] : null,
    pinned: false,
    openedAt,
    verified: true,
    dirty: false,
    ...extra,
  };
}

function memoryStorage(initial: Record<string, string> = {}) {
  const data = new Map(Object.entries(initial));
  return {
    getItem: (key: string) => data.get(key) ?? null,
    setItem: (key: string, value: string) => {
      data.set(key, value);
    },
    removeItem: (key: string) => {
      data.delete(key);
    },
    dump: () => Object.fromEntries(data),
  };
}

describe("workspace tabs", () => {
  it("does not duplicate an already open screen", () => {
    const tabs = openTab([tab("/invoices")], {
      pathname: "/invoices",
      label: "الفواتير",
    });
    expect(tabs).toHaveLength(1);
  });

  it("keeps two records as two tabs", () => {
    const first = openTab([], {
      pathname: "/invoices",
      search: "?id=1",
      label: "الفواتير",
    });
    const second = openTab(first, {
      pathname: "/invoices",
      search: "?id=2",
      label: "الفواتير",
    });
    expect(second.map((t) => tabIdentity(t.path))).toEqual([
      "/invoices?id=1",
      "/invoices?id=2",
    ]);
  });

  it("keeps filters, sorting and paging inside the tab they belong to", () => {
    const opened = openTab([], { pathname: "/invoices", label: "الفواتير" });
    const filtered = openTab(opened, {
      pathname: "/invoices",
      search: "?status=late&page=2&sort=total",
      label: "الفواتير",
    });
    expect(filtered).toHaveLength(1);
    expect(filtered[0].path).toBe("/invoices?status=late&page=2&sort=total");
  });

  it("keeps at most MAX_TABS tabs, dropping the oldest", () => {
    let tabs: WorkspaceTab[] = [];
    for (let i = 0; i < MAX_TABS + 2; i += 1) {
      tabs = openTab(tabs, { pathname: `/p${i}`, label: `${i}` }, i + 1);
    }
    expect(tabs).toHaveLength(MAX_TABS);
    expect(tabs[0].path).toBe("/p2");
  });

  it("never drops a pinned tab when the ceiling is reached", () => {
    const tabs = trimTabs(
      [
        tab("/pinned", 1, { pinned: true }),
        tab("/a", 2),
        tab("/b", 3),
        tab("/c", 4),
      ],
      3,
    );
    expect(tabs.map((t) => t.path)).toEqual(["/pinned", "/b", "/c"]);
  });

  it("never drops a tab that holds an unsaved edit", () => {
    const tabs = trimTabs(
      [tab("/draft", 1, { dirty: true }), tab("/a", 2), tab("/b", 3)],
      2,
    );
    expect(tabs.map((t) => t.path)).toEqual(["/draft", "/b"]);
  });

  it("stays over the ceiling when every tab must be kept", () => {
    const tabs = trimTabs(
      [tab("/draft", 1, { dirty: true }), tab("/pinned", 2, { pinned: true })],
      1,
    );
    expect(tabs).toHaveLength(2);
  });

  it("closes a tab by identity", () => {
    expect(closeTab([tab("/a"), tab("/b")], "/a")).toEqual([tab("/b")]);
  });

  it("closes other tabs but keeps the current one and pinned ones", () => {
    const tabs = closeOtherTabs(
      [tab("/pinned", 1, { pinned: true }), tab("/a"), tab("/b")],
      "/b",
    );
    expect(tabs.map((t) => t.path)).toEqual(["/pinned", "/b"]);
  });

  it("drops malformed and duplicate entries and re-verifies what it restores", () => {
    const tabs = sanitizeTabs([
      { path: "/a", label: "أ", openedAt: 1, verified: true, dirty: true },
      { path: "/a?id=1", label: "مكرر", openedAt: 2 },
      { path: "/a?id=1", label: "مكرر", openedAt: 3 },
      { path: "not-a-path", label: "ب", openedAt: 4 },
      null,
      { label: "بدون مسار" },
    ]);
    expect(tabs.map((t) => t.path)).toEqual(["/a", "/a?id=1"]);
    expect(tabs.every((t) => t.verified === false && t.dirty === false)).toBe(
      true,
    );
  });

  it("scopes the storage key to the user and the company", () => {
    expect(storageKeyFor(SCOPE)).toContain("user-1");
    expect(storageKeyFor(SCOPE)).toContain("tenant-1");
    expect(storageKeyFor(SCOPE)).not.toBe(
      storageKeyFor({ userId: "user-1", tenantId: "tenant-2" }),
    );
  });

  it("restores what it saved for the same scope only", () => {
    const storage = memoryStorage();
    saveTabs([tab("/invoices?id=9", 1), tab("/customers", 2)], storage, SCOPE);
    expect(loadTabs(storage, SCOPE).map((t) => t.path)).toEqual([
      "/invoices?id=9",
      "/customers",
    ]);
    expect(
      loadTabs(storage, { userId: "user-1", tenantId: "tenant-2" }),
    ).toEqual([]);
    expect(
      loadTabs(storage, { userId: "user-2", tenantId: "tenant-1" }),
    ).toEqual([]);
  });

  it("ignores a payload from another storage version", () => {
    const storage = memoryStorage({
      [storageKeyFor(SCOPE)]: JSON.stringify({
        v: STORAGE_VERSION - 1,
        tabs: [tab("/a", 1)],
      }),
    });
    expect(loadTabs(storage, SCOPE)).toEqual([]);
  });

  it("clears the legacy session-era key on load", () => {
    const storage = memoryStorage({ [LEGACY_STORAGE_KEY]: "[]" });
    loadTabs(storage, SCOPE);
    expect(storage.dump()).not.toHaveProperty(LEGACY_STORAGE_KEY);
  });
});

describe("pin order and drag reorder", () => {
  it("keeps pinned screens at the front without touching their order", () => {
    const tabs = [
      tab("/a", 1),
      tab("/b", 2, { pinned: true }),
      tab("/c", 3),
      tab("/d", 4, { pinned: true }),
    ];
    expect(orderTabs(tabs).map((item) => item.path)).toEqual([
      "/b",
      "/d",
      "/a",
      "/c",
    ]);
  });

  it("returns the same list when it is already ordered", () => {
    const tabs = [tab("/b", 1, { pinned: true }), tab("/a", 2)];
    expect(orderTabs(tabs)).toBe(tabs);
  });

  it("moves a tab inside its own group", () => {
    const tabs = [tab("/a", 1), tab("/b", 2), tab("/c", 3)];
    expect(moveTab(tabs, "/c", "/a").map((item) => item.path)).toEqual([
      "/c",
      "/a",
      "/b",
    ]);
  });

  it("refuses a drag across the pinned separator", () => {
    const tabs = [tab("/a", 1, { pinned: true }), tab("/b", 2)];
    expect(moveTab(tabs, "/b", "/a")).toBe(tabs);
  });

  it("pins a tab to the front and unpins it back to the open group", () => {
    const tabs = [tab("/a", 1), tab("/b", 2)];
    const pinned = setPinned(tabs, "/b", true);
    expect(pinned.map((item) => [item.path, item.pinned])).toEqual([
      ["/b", true],
      ["/a", false],
    ]);
    // Unpinning leaves the tab where it is; only the pin flag changes.
    const unpinned = setPinned(pinned, "/b", false);
    expect(unpinned.map((item) => [item.path, item.pinned])).toEqual([
      ["/b", false],
      ["/a", false],
    ]);
  });

  it("never closes a pinned tab, and close-all spares it", () => {
    const tabs = [tab("/a", 1, { pinned: true }), tab("/b", 2), tab("/c", 3)];
    expect(closeTab(tabs, "/a")).toBe(tabs);
    expect(closeAllTabs(tabs).map((item) => item.path)).toEqual(["/a"]);
  });
});
