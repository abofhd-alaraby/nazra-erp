import { describe, it, expect, vi } from "vitest";
import { render, screen, fireEvent } from "@testing-library/react";
import { WorkspaceTabsPanel } from "./WorkspaceTabsPanel";
import { tabIdentity, type WorkspaceTab } from "@/lib/workspace/workspaceTabs";

function tab(
  path: string,
  label: string,
  extra: Partial<WorkspaceTab> = {},
): WorkspaceTab {
  return {
    path,
    label,
    recordId: null,
    pinned: false,
    openedAt: 0,
    verified: true,
    dirty: false,
    ...extra,
  };
}

const TABS: WorkspaceTab[] = [
  tab("/dashboard", "الرئيسية", { pinned: true }),
  tab("/invoices", "الفواتير"),
  tab("/invoices?id=9", "فواتير · تفاصيل", { recordId: "9", dirty: true }),
];

function setup(
  overrides: Partial<React.ComponentProps<typeof WorkspaceTabsPanel>> = {},
) {
  const props = {
    tabs: TABS,
    activeIdentity: tabIdentity("/invoices"),
    maxTabs: 8,
    onOpen: vi.fn(),
    onClose: vi.fn(),
    onCloseOthers: vi.fn(),
    onCloseAll: vi.fn(),
    ...overrides,
  };
  render(<WorkspaceTabsPanel {...props} />);
  return props;
}

describe("WorkspaceTabsPanel", () => {
  it("lists every open tab with the counter and both groups", () => {
    setup();
    expect(screen.getByRole("dialog", { name: "كل التابات" })).toBeTruthy();
    expect(screen.getByText("3/8")).toBeTruthy();
    expect(screen.getByText("مثبّت")).toBeTruthy();
    expect(screen.getByText("مفتوح")).toBeTruthy();
    expect(screen.getByText("الرئيسية")).toBeTruthy();
    expect(screen.getByText("الفواتير")).toBeTruthy();
    expect(screen.getByText("9")).toBeTruthy();
  });

  it("opens the tab the user picks", () => {
    const { onOpen } = setup();
    fireEvent.click(screen.getByText("الرئيسية"));
    expect(onOpen).toHaveBeenCalledWith(TABS[0]);
  });

  it("closes a single tab from its own button", () => {
    const { onClose } = setup();
    fireEvent.click(screen.getByLabelText("إغلاق الفواتير"));
    expect(onClose).toHaveBeenCalledWith(TABS[1]);
  });

  it("asks the bar to close the others, starting from the active tab", () => {
    const { onCloseOthers } = setup();
    fireEvent.click(screen.getByText("اقفل الباقي"));
    expect(onCloseOthers).toHaveBeenCalledWith(TABS[1]);
  });

  it("disables close-others when there is nothing else open", () => {
    setup({ tabs: [TABS[0]], activeIdentity: tabIdentity("/dashboard") });
    const button = screen.getByText("اقفل الباقي").closest("button");
    expect(button?.disabled).toBe(true);
  });

  it("asks the bar to close everything", () => {
    const { onCloseAll } = setup();
    fireEvent.click(screen.getByRole("button", { name: "اقفل الكل" }));
    expect(onCloseAll).toHaveBeenCalledTimes(1);
  });

  it("marks a tab that holds unsaved work", () => {
    setup();
    expect(screen.getAllByTitle("فيه تعديل غير محفوظ")).toHaveLength(1);
  });
});
