import { describe, it, expect, beforeEach, vi } from "vitest";
import {
  STORAGE_VERSION,
  storageKeyFor,
  type WorkspaceTab,
} from "./workspaceTabs";

const SCOPE = { userId: "user-1", tenantId: "tenant-1" };

function tab(path: string, label: string, openedAt: number): WorkspaceTab {
  return {
    path,
    label,
    recordId: null,
    pinned: false,
    openedAt,
    verified: true,
    dirty: false,
  };
}

function seed(tabs: WorkspaceTab[], active: string | null) {
  window.localStorage.setItem(
    storageKeyFor(SCOPE),
    JSON.stringify({ v: STORAGE_VERSION, savedAt: Date.now(), tabs, active }),
  );
}

async function freshStore() {
  vi.resetModules();
  const store = await import("./workspaceTabsStore");
  store.setTabsScope(SCOPE);
  return store;
}

describe("restoring the last session", () => {
  beforeEach(() => {
    window.localStorage.clear();
  });

  it("brings the tabs back and remembers the one the user was on", async () => {
    seed(
      [tab("/invoices", "الفواتير", 1), tab("/customers", "العملاء", 2)],
      "/customers",
    );
    const store = await freshStore();
    store.hydrateTabs();

    const snapshot = store.getTabsSnapshot();
    expect(snapshot.tabs.map((item) => item.label)).toEqual([
      "الفواتير",
      "العملاء",
    ]);
    expect(snapshot.restoredCount).toBe(2);
    expect(snapshot.restoredActive).toBe("/customers");
  });

  it("hands the active tab over once, then stays quiet", async () => {
    seed([tab("/invoices", "الفواتير", 1)], "/invoices");
    const store = await freshStore();
    store.hydrateTabs();

    expect(store.consumeRestoredActive()).toBe("/invoices");
    expect(store.consumeRestoredActive()).toBeNull();
  });

  it("drops an active tab that no longer exists", async () => {
    seed([tab("/invoices", "الفواتير", 1)], "/gone");
    const store = await freshStore();
    store.hydrateTabs();

    expect(store.getTabsSnapshot().restoredActive).toBeNull();
  });

  it("stops offering the session once the user answers the strip", async () => {
    seed([tab("/invoices", "الفواتير", 1)], "/invoices");
    const store = await freshStore();
    store.hydrateTabs();
    store.dismissRestore();

    expect(store.getTabsSnapshot().restoredCount).toBe(0);
    expect(store.getTabsSnapshot().restoredActive).toBeNull();
  });

  it("starts fresh: no tabs and nothing left in storage", async () => {
    seed([tab("/invoices", "الفواتير", 1)], "/invoices");
    const store = await freshStore();
    store.hydrateTabs();
    store.startFresh();

    expect(store.getTabsSnapshot().tabs).toEqual([]);
    expect(window.localStorage.getItem(storageKeyFor(SCOPE))).toBeNull();
  });

  it("writes the active tab along with the list", async () => {
    const store = await freshStore();
    store.registerScreen("/invoices", "", "الفواتير");
    store.flushTabs();

    const raw = JSON.parse(
      window.localStorage.getItem(storageKeyFor(SCOPE)) ?? "{}",
    ) as { active?: string; tabs?: WorkspaceTab[] };
    expect(raw.active).toBe("/invoices");
    expect(raw.tabs?.map((item) => item.path)).toEqual(["/invoices"]);
  });
});
