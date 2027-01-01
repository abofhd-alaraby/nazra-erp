import { describe, it, expect } from "vitest";
import {
  HOME_PATH,
  MAX_TABS,
  closeAll,
  closeOthers,
  closeTab,
  compactVisible,
  openTab,
  reorderTabs,
  routeAfterClose,
  type WorkspaceTab,
} from "./workspaceTabs";

const home: WorkspaceTab = {
  path: HOME_PATH,
  label: "لوحة التحكم",
  pinned: true,
  openedAt: 0,
};
const tab = (path: string, openedAt = 1): WorkspaceTab => ({
  path,
  label: path,
  openedAt,
});

describe("workspace tabs", () => {
  it("does not duplicate an already open screen", () => {
    const t = openTab(
      [home, tab("/invoices")],
      { path: "/invoices", label: "الفواتير" },
      10,
    );
    expect(t).toHaveLength(2);
    expect(t[1].label).toBe("الفواتير");
  });

  it("treats a different query string as the same screen", () => {
    const t = openTab(
      [home, tab("/invoices")],
      { path: "/invoices?page=2", label: "الفواتير" },
      10,
    );
    expect(t).toHaveLength(2);
    expect(t[1].path).toBe("/invoices?page=2");
  });

  it("caps the bar at MAX_TABS and drops the least recently used tab", () => {
    let t: WorkspaceTab[] = [home];
    for (let i = 0; i < MAX_TABS + 2; i++)
      t = openTab(t, { path: `/p${i}`, label: `${i}` }, 1000 + i);
    expect(t).toHaveLength(MAX_TABS);
    expect(t[0].path).toBe(HOME_PATH);
    expect(t.some((x) => x.path === "/p0")).toBe(false);
    expect(t[t.length - 1].path).toBe(`/p${MAX_TABS + 1}`);
  });

  it("keeps a screen that was shown again out of the eviction order", () => {
    let t: WorkspaceTab[] = [home];
    for (let i = 0; i < MAX_TABS - 1; i++)
      t = openTab(t, { path: `/p${i}`, label: `${i}` }, 1000 + i);
    t = openTab(t, { path: "/p0", label: "p0" }, 9000);
    t = openTab(t, { path: "/fresh", label: "fresh" }, 9001);
    expect(t).toHaveLength(MAX_TABS);
    expect(t.some((x) => x.path === "/p0")).toBe(true);
    expect(t.some((x) => x.path === "/p1")).toBe(false);
  });

  it("closes a tab by path", () => {
    expect(closeTab([home, tab("/a"), tab("/b")], "/a")).toEqual([
      home,
      tab("/b"),
    ]);
  });

  it("never closes the pinned tab", () => {
    expect(closeTab([home, tab("/a")], HOME_PATH)).toEqual([home, tab("/a")]);
  });

  it("closes the other tabs but keeps the current one and the pinned tab", () => {
    const t = closeOthers([home, tab("/a"), tab("/b"), tab("/c")], "/b");
    expect(t.map((x) => x.path)).toEqual([HOME_PATH, "/b"]);
  });

  it("closes every closable tab and leaves the pinned one", () => {
    expect(closeAll([home, tab("/a"), tab("/b")])).toEqual([home]);
  });

  it("reorders tabs and keeps the pinned tab first", () => {
    const t = reorderTabs([home, tab("/a"), tab("/b"), tab("/c")], "/c", "/a");
    expect(t.map((x) => x.path)).toEqual([HOME_PATH, "/c", "/a", "/b"]);
    expect(reorderTabs([home, tab("/a")], "/a", HOME_PATH)).toEqual([
      home,
      tab("/a"),
    ]);
  });

  it("returns the neighbouring screen only when the closed tab was on display", () => {
    const tabs = [home, tab("/a"), tab("/b")];
    expect(routeAfterClose(tabs, "/b", "/b")).toBe("/a");
    expect(routeAfterClose(tabs, "/a", "/b")).toBeNull();
    expect(routeAfterClose([home, tab("/a")], "/a", "/a")).toBe(HOME_PATH);
  });

  it("shows three chips and counts the rest on the compact bar", () => {
    const tabs = [home, tab("/a"), tab("/b"), tab("/c"), tab("/d")];
    const { visible, hidden } = compactVisible(tabs, "/a", 3);
    expect(visible.map((x) => x.path)).toEqual([HOME_PATH, "/a", "/b"]);
    expect(hidden).toBe(2);
  });

  it("always keeps the screen on display visible on the compact bar", () => {
    const tabs = [home, tab("/a"), tab("/b"), tab("/c"), tab("/d")];
    const { visible, hidden } = compactVisible(tabs, "/d", 3);
    expect(visible.map((x) => x.path)).toContain("/d");
    expect(visible).toHaveLength(3);
    expect(hidden).toBe(2);
  });

  it("shows every chip when the bar is under the visible limit", () => {
    const { visible, hidden } = compactVisible([home, tab("/a")], "/a", 3);
    expect(visible).toHaveLength(2);
    expect(hidden).toBe(0);
  });
});
