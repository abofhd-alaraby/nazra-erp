import { describe, it, expect, vi, beforeEach } from "vitest";

/**
 * The bar's store is module-level state, so each test starts from a fresh
 * instance — the point of these tests is the very first session.
 */
async function freshStore() {
  vi.resetModules();
  return import("./workspaceTabsStore");
}

describe("tabs scope", () => {
  beforeEach(() => {
    window.localStorage.clear();
  });

  it("keeps the registered tab when the company arrives after the user", async () => {
    const store = await freshStore();
    store.setTabsScope({ userId: "user-1", tenantId: null });
    store.registerScreen("/invoices", "", "الفواتير");
    // The company resolves a moment later: the same session, not a switch.
    store.setTabsScope({ userId: "user-1", tenantId: "tenant-1" });

    expect(store.getTabsSnapshot().tabs.map((tab) => tab.path)).toEqual([
      "/invoices",
    ]);
  });

  it("keeps the registered tab when the user arrives after the company", async () => {
    const store = await freshStore();
    store.setTabsScope({ userId: null, tenantId: "tenant-1" });
    store.registerScreen("/invoices", "", "الفواتير");
    store.setTabsScope({ userId: "user-1", tenantId: "tenant-1" });

    expect(store.getTabsSnapshot().tabs).toHaveLength(1);
  });

  it("starts clean when the user really switches company", async () => {
    const store = await freshStore();
    store.setTabsScope({ userId: "user-1", tenantId: "tenant-1" });
    store.registerScreen("/invoices", "", "الفواتير");
    store.setTabsScope({ userId: "user-1", tenantId: "tenant-2" });

    expect(store.getTabsSnapshot().tabs).toEqual([]);
  });
});
