import {
  Fragment,
  useCallback,
  useEffect,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
} from "react";
import { Layers, Pin, X } from "lucide-react";
import {
  DndContext,
  DragOverlay,
  KeyboardSensor,
  PointerSensor,
  closestCenter,
  useSensor,
  useSensors,
  type DragEndEvent,
  type DragStartEvent,
} from "@dnd-kit/core";
import {
  SortableContext,
  horizontalListSortingStrategy,
  sortableKeyboardCoordinates,
  useSortable,
} from "@dnd-kit/sortable";
import { CSS as DndCss } from "@dnd-kit/utilities";
import { useLocation, useNavigate } from "@/lib/router-compat";
import { useAuth } from "@/hooks/useAuth";
import { useTenant } from "@/hooks/useTenant";
import { useSectionAccess } from "@/hooks/useSectionAccess";
import { sectionForPath } from "@/lib/navSectionMap";
import { cn } from "@/lib/utils";
import {
  MAX_TABS,
  tabIdentity,
  type WorkspaceTab,
} from "@/lib/workspace/workspaceTabs";
import { screenLabel } from "@/lib/workspace/screenLabels";
import { revealChip } from "@/lib/workspace/tabScroll";
import { iconForPath } from "@/lib/workspace/screenIcons";
import {
  isEditableTarget,
  resolveTabShortcut,
} from "@/lib/workspace/tabShortcuts";
import {
  closeAllScreens,
  closeOtherScreens,
  closeScreen,
  consumeRestoredActive,
  dismissRestore,
  startFresh,
  hydrateTabs,
  moveScreen,
  registerScreen,
  setScreenPinned,
  setTabPermissionCheck,
  setTabsScope,
  useWorkspaceTabs,
} from "@/lib/workspace/workspaceTabsStore";
import { WorkspaceTabsPanel } from "./WorkspaceTabsPanel";
import { Sheet, SheetContent, SheetTitle } from "@/components/ui/sheet";
import { WorkspaceRestoreStrip } from "./WorkspaceRestoreStrip";
import {
  Popover,
  PopoverContent,
  PopoverTrigger,
} from "@/components/ui/popover";
import {
  ContextMenu,
  ContextMenuContent,
  ContextMenuItem,
  ContextMenuSeparator,
  ContextMenuTrigger,
} from "@/components/ui/context-menu";
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@/components/ui/alert-dialog";

/** A close action waiting for the user's answer about unsaved work. */
type PendingClose =
  | { kind: "one"; tab: WorkspaceTab }
  | { kind: "others"; tab: WorkspaceTab }
  | { kind: "all" };

/** Gives one chip the drag handle it needs without owning the chip's markup. */
interface SortableChipProps {
  id: string;
  children: (sortable: {
    ref: (node: HTMLElement | null) => void;
    style: React.CSSProperties;
    attributes: Record<string, unknown>;
    listeners: Record<string, unknown> | undefined;
  }) => React.ReactNode;
}

function SortableChip({ id, children }: SortableChipProps) {
  const {
    attributes,
    listeners,
    setNodeRef,
    transform,
    transition,
    isDragging,
  } = useSortable({ id });
  const style: React.CSSProperties = {
    transform: DndCss.Transform.toString(transform),
    transition,
    opacity: isDragging ? 0.4 : 1,
  };
  return (
    <>
      {children({
        ref: setNodeRef,
        style,
        attributes: attributes as unknown as Record<string, unknown>,
        listeners: listeners as Record<string, unknown> | undefined,
      })}
    </>
  );
}

/**
 * Top bar of open screens (decision 327 → unified tabs).
 *
 * Phase 1 built the bar, the store and the ceiling. Phase 2 adds the full list
 * behind «كل التابات», the per-tab right-click menu, close-all / close-others,
 * and the one question that protects unsaved work.
 */
export function WorkspaceTabsBar() {
  const location = useLocation();
  const navigate = useNavigate();
  const { user, loading: authLoading } = useAuth();
  const { tenantId } = useTenant();
  const { can, loading: permissionsLoading } = useSectionAccess();
  const { tabs, overCeiling, restoredCount, restoredActive } =
    useWorkspaceTabs();

  const trackRef = useRef<HTMLDivElement | null>(null);
  const focusTarget = useRef<string | null>(null);
  const [panelOpen, setPanelOpen] = useState(false);
  const [sheetOpen, setSheetOpen] = useState(false);
  const mobileTrackRef = useRef<HTMLDivElement | null>(null);
  const [pending, setPending] = useState<PendingClose | null>(null);

  const pathname = location.pathname;
  const search = location.search ?? "";
  const currentIdentity = tabIdentity(pathname, search);

  // Storage is scoped to user + company; a switch starts from a clean slate.
  useEffect(() => {
    setTabsScope({ userId: user?.id ?? null, tenantId: tenantId ?? null });
  }, [user?.id, tenantId]);

  // Restored tabs are checked against section permissions before they are shown.
  useEffect(() => {
    setTabPermissionCheck((path) => {
      const section = sectionForPath(path);
      return section ? can(section, "view") : true;
    });
  }, [can]);

  useLayoutEffect(() => {
    if (authLoading || permissionsLoading) return;
    hydrateTabs();
  }, [authLoading, permissionsLoading, tenantId, user?.id]);

  // Registered before the first paint: the bar is there on load, not after the
  // user's first click.
  useLayoutEffect(() => {
    registerScreen(pathname, search, screenLabel(pathname));
  }, [pathname, search, tenantId, user?.id]);

  // Focus follows the tab after it closes, so keyboard use never gets stranded.
  useEffect(() => {
    const identity = focusTarget.current;
    if (!identity || typeof CSS === "undefined") return;
    const button = trackRef.current?.querySelector<HTMLButtonElement>(
      `[data-tab="${CSS.escape(identity)}"]`,
    );
    if (!button) return;
    button.focus();
    focusTarget.current = null;
  }, [tabs]);

  const doClose = useCallback(
    (tab: WorkspaceTab) => {
      const identity = tabIdentity(tab.path);
      const remaining = closeScreen(identity);
      if (identity !== currentIdentity) return;
      const fallback = remaining[remaining.length - 1];
      focusTarget.current = fallback ? tabIdentity(fallback.path) : null;
      navigate(fallback ? fallback.path : "/dashboard");
    },
    [currentIdentity, navigate],
  );

  const doCloseOthers = useCallback(
    (tab: WorkspaceTab) => {
      closeOtherScreens(tabIdentity(tab.path));
      navigate(tab.path);
    },
    [navigate],
  );

  const doCloseAll = useCallback(() => {
    const remaining = closeAllScreens();
    const next = remaining[remaining.length - 1];
    navigate(next ? next.path : "/dashboard");
  }, [navigate]);

  /** Dirty tabs never disappear without the user saying so. */
  const requestClose = useCallback(
    (tab: WorkspaceTab) => {
      setPanelOpen(false);
      if (tab.dirty) setPending({ kind: "one", tab });
      else doClose(tab);
    },
    [doClose],
  );

  const requestCloseOthers = useCallback(
    (tab: WorkspaceTab) => {
      setPanelOpen(false);
      const identity = tabIdentity(tab.path);
      const dirtyOthers = tabs.filter(
        (item) => item.dirty && tabIdentity(item.path) !== identity,
      );
      if (dirtyOthers.length > 0) setPending({ kind: "others", tab });
      else doCloseOthers(tab);
    },
    [doCloseOthers, tabs],
  );

  const requestCloseAll = useCallback(() => {
    setPanelOpen(false);
    if (tabs.some((tab) => tab.dirty)) setPending({ kind: "all" });
    else doCloseAll();
  }, [doCloseAll, tabs]);

  const confirmPending = useCallback(() => {
    const action = pending;
    setPending(null);
    if (!action) return;
    if (action.kind === "one") doClose(action.tab);
    if (action.kind === "others") doCloseOthers(action.tab);
    if (action.kind === "all") doCloseAll();
  }, [doClose, doCloseAll, doCloseOthers, pending]);

  const onKeyDown = useCallback(
    (event: React.KeyboardEvent<HTMLDivElement>) => {
      const handled = [
        "ArrowLeft",
        "ArrowRight",
        "Home",
        "End",
        "Delete",
        "Backspace",
      ];
      if (!handled.includes(event.key)) return;
      const buttons = Array.from(
        trackRef.current?.querySelectorAll<HTMLButtonElement>("[data-tab]") ??
          [],
      );
      const index = buttons.findIndex(
        (button) => button === document.activeElement,
      );
      if (index < 0) return;
      event.preventDefault();

      if (event.key === "Delete" || event.key === "Backspace") {
        const tab = tabs.find(
          (item) => tabIdentity(item.path) === buttons[index].dataset.tab,
        );
        if (tab) requestClose(tab);
        return;
      }

      const last = buttons.length - 1;
      // RTL: the visual "next" tab is to the left.
      let next = index;
      if (event.key === "ArrowLeft") next = index + 1;
      if (event.key === "ArrowRight") next = index - 1;
      if (event.key === "Home") next = 0;
      if (event.key === "End") next = last;
      buttons[Math.min(last, Math.max(0, next))]?.focus();
    },
    [requestClose, tabs],
  );

  // Keyboard shortcuts: Alt-based, because the browser keeps Ctrl+W / Ctrl+Tab.
  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent) => {
      const action = resolveTabShortcut(event);
      if (!action) return;
      if (isEditableTarget(event.target)) return;
      event.preventDefault();

      if (action.kind === "goto") {
        const tab = tabs[action.index];
        if (tab) navigate(tab.path);
        return;
      }
      if (action.kind === "panel") {
        setPanelOpen((open) => !open);
        return;
      }
      if (action.kind === "closeAll") {
        requestCloseAll();
        return;
      }
      if (action.kind === "close") {
        const tab = tabs.find(
          (item) => tabIdentity(item.path) === currentIdentity,
        );
        if (tab) requestClose(tab);
        return;
      }
      const index = tabs.findIndex(
        (item) => tabIdentity(item.path) === currentIdentity,
      );
      const step = action.kind === "next" ? 1 : -1;
      const next = tabs[(index + step + tabs.length) % tabs.length];
      if (next) navigate(next.path);
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [currentIdentity, navigate, requestClose, requestCloseAll, tabs]);

  // A new session opens the tab it left, unless the user came in on a deep link.
  useEffect(() => {
    if (!restoredActive) return;
    const identity = consumeRestoredActive();
    const home = pathname === "/" || pathname === "/dashboard";
    if (!identity || !home) return;
    const tab = tabs.find((item) => tabIdentity(item.path) === identity);
    if (tab) navigate(tab.path);
  }, [navigate, pathname, restoredActive, tabs]);

  const sensors = useSensors(
    useSensor(PointerSensor, { activationConstraint: { distance: 6 } }),
    useSensor(KeyboardSensor, {
      coordinateGetter: sortableKeyboardCoordinates,
    }),
  );
  const identities = useMemo(
    () => tabs.map((tab) => tabIdentity(tab.path)),
    [tabs],
  );
  const [draggingId, setDraggingId] = useState<string | null>(null);

  const onDragStart = useCallback((event: DragStartEvent) => {
    setDraggingId(String(event.active.id));
  }, []);

  const onDragEnd = useCallback((event: DragEndEvent) => {
    setDraggingId(null);
    const { active, over } = event;
    if (over && active.id !== over.id) {
      moveScreen(String(active.id), String(over.id));
    }
  }, []);

  /** Move a tab one step inside its group (the sheet has no drag on touch). */
  const moveByStep = useCallback(
    (tab: WorkspaceTab, direction: -1 | 1) => {
      const identity = tabIdentity(tab.path);
      const index = tabs.findIndex(
        (item) => tabIdentity(item.path) === identity,
      );
      const neighbour = tabs[index + direction];
      if (!neighbour || neighbour.pinned !== tab.pinned) return;
      moveScreen(identity, tabIdentity(neighbour.path));
    },
    [tabs],
  );

  const copyLink = useCallback((path: string) => {
    if (typeof window === "undefined") return;
    void navigator.clipboard?.writeText(
      new URL(path, window.location.origin).toString(),
    );
  }, []);

  const draggingTab =
    tabs.find((tab) => tabIdentity(tab.path) === draggingId) ?? null;

  /** One menu for the desktop right-click and the phone's long-press. */
  const renderTabMenu = (tab: WorkspaceTab, index: number, active: boolean) => {
    const identity = tabIdentity(tab.path);
    return (
      <>
        {!active ? (
          <ContextMenuItem onSelect={() => navigate(tab.path)}>
            افتح التاب
          </ContextMenuItem>
        ) : null}
        {tab.pinned ? null : (
          <ContextMenuItem onSelect={() => requestClose(tab)}>
            اقفل التاب
          </ContextMenuItem>
        )}
        <ContextMenuItem
          onSelect={() => setScreenPinned(identity, !tab.pinned)}
        >
          {tab.pinned ? "شيل التثبيت" : "ثبّت التاب"}
        </ContextMenuItem>
        <ContextMenuItem onSelect={() => copyLink(tab.path)}>
          نسخ رابط الشاشة
        </ContextMenuItem>
        <ContextMenuSeparator />
        <ContextMenuItem
          disabled={index === 0}
          onSelect={() =>
            moveScreen(identity, tabIdentity(tabs[index - 1].path))
          }
        >
          حرّك يمين
        </ContextMenuItem>
        <ContextMenuItem
          disabled={
            index === tabs.length - 1 || tabs[index + 1].pinned !== tab.pinned
          }
          onSelect={() =>
            moveScreen(identity, tabIdentity(tabs[index + 1].path))
          }
        >
          حرّك شمال
        </ContextMenuItem>
        <ContextMenuItem
          onSelect={() => requestCloseOthers(tab)}
          disabled={tabs.length < 2}
        >
          اقفل الباقي
        </ContextMenuItem>
        <ContextMenuSeparator />
        <ContextMenuItem
          onSelect={requestCloseAll}
          className="text-destructive focus:text-destructive"
        >
          اقفل الكل
        </ContextMenuItem>
      </>
    );
  };

  /**
   * Keep the active chip in view. Only one of the two tracks is on screen at a
   * time (the other is `display:none`, so every box reads zero and a chip looks
   * "visible" there), so the effect picks the track that has a real width.
   * It runs after layout, and again once the restored tabs arrive.
   */
  const revealActiveChip = useCallback(() => {
    if (typeof CSS === "undefined") return;
    const tracks = [mobileTrackRef.current, trackRef.current].filter(
      (track): track is HTMLDivElement =>
        Boolean(track) && (track?.clientWidth ?? 0) > 0,
    );
    for (const track of tracks) {
      const chip = track.querySelector<HTMLElement>(
        `[data-tab-chip="${CSS.escape(currentIdentity)}"]`,
      );
      if (chip) revealChip(track, chip);
    }
  }, [currentIdentity]);

  useLayoutEffect(() => {
    // The restored tabs land after the first paint, so one run is not enough:
    // watch the row for inserted chips, retry over the next frames, and re-run
    // when the row itself resizes (rotation, keyboard, split view).
    const track =
      (mobileTrackRef.current?.clientWidth ?? 0) > 0
        ? mobileTrackRef.current
        : trackRef.current;
    if (!track) return;

    revealActiveChip();
    const frames = [
      requestAnimationFrame(revealActiveChip),
      requestAnimationFrame(() => requestAnimationFrame(revealActiveChip)),
    ];

    const observer = new MutationObserver(() => revealActiveChip());
    observer.observe(track, { childList: true });

    const resize =
      typeof ResizeObserver === "undefined"
        ? null
        : new ResizeObserver(() => revealActiveChip());
    resize?.observe(track);

    return () => {
      frames.forEach((frame) => cancelAnimationFrame(frame));
      observer.disconnect();
      resize?.disconnect();
    };
  }, [revealActiveChip, tabs]);

  const dirtyCount = tabs.filter((tab) => tab.dirty).length;
  const pendingTitle =
    pending?.kind === "one" && pending.tab
      ? `«${pending.tab.label}» فيه تعديل غير محفوظ`
      : "فيه تابات فيها تعديل غير محفوظ";
  const pendingBody =
    pending?.kind === "one" && pending.tab
      ? "لو قفلت التاب هتخسر التعديل اللي فيه."
      : `${dirtyCount} تاب فيهم تعديل غير محفوظ. الأمر ده هيقفلهم ويضيّع التعديل.`;

  if (tabs.length === 0) return null;

  return (
    <>
      <WorkspaceRestoreStrip
        count={restoredCount}
        onDismiss={dismissRestore}
        onStartFresh={() => {
          startFresh();
          navigate("/dashboard");
        }}
      />
      <nav
        aria-label="الشاشات المفتوحة"
        className="hidden h-[42px] items-center border-b bg-background pe-2 ps-3 lg:flex"
      >
        <div
          ref={trackRef}
          role="tablist"
          aria-orientation="horizontal"
          onKeyDown={onKeyDown}
          className="flex min-w-0 flex-1 items-center gap-1 overflow-x-auto py-1"
        >
          <DndContext
            sensors={sensors}
            collisionDetection={closestCenter}
            onDragStart={onDragStart}
            onDragEnd={onDragEnd}
            onDragCancel={() => setDraggingId(null)}
          >
            <SortableContext
              items={identities}
              strategy={horizontalListSortingStrategy}
            >
              {tabs.map((tab, index) => {
                const identity = tabIdentity(tab.path);
                const active = identity === currentIdentity;
                return (
                  <Fragment key={identity}>
                    <SortableChip id={identity}>
                      {(sortable) => (
                        <ContextMenu>
                          <ContextMenuTrigger asChild>
                            <div
                              ref={sortable.ref}
                              data-tab-chip={identity}
                              style={sortable.style}
                              {...sortable.attributes}
                              {...sortable.listeners}
                              className={cn(
                                "group flex h-[30px] max-w-[230px] shrink-0 items-center gap-1.5 rounded-md border px-2.5 text-xs",
                                active
                                  ? "border-primary/30 bg-primary/10 font-semibold text-primary"
                                  : tab.pinned
                                    ? "border-border bg-muted text-foreground"
                                    : "border-transparent text-muted-foreground hover:bg-muted hover:text-foreground",
                              )}
                            >
                              {tab.pinned ? (
                                <button
                                  type="button"
                                  aria-label={`إلغاء تثبيت ${tab.label}`}
                                  onClick={() =>
                                    setScreenPinned(identity, false)
                                  }
                                  className="shrink-0 rounded p-0.5 text-primary hover:bg-primary/15"
                                >
                                  <Pin className="h-3 w-3" />
                                </button>
                              ) : null}
                              <button
                                type="button"
                                role="tab"
                                data-tab={identity}
                                aria-selected={active}
                                aria-current={active ? "page" : undefined}
                                tabIndex={active ? 0 : -1}
                                onClick={() => navigate(tab.path)}
                                className="flex min-w-0 items-center gap-1.5"
                              >
                                <span className="min-w-0 truncate">
                                  {tab.label}
                                </span>
                                {tab.recordId ? (
                                  <span
                                    className="shrink-0 font-mono text-[10px] opacity-70"
                                    dir="ltr"
                                  >
                                    {tab.recordId}
                                  </span>
                                ) : null}
                              </button>
                              {tab.dirty ? (
                                <span
                                  className="h-1.5 w-1.5 shrink-0 rounded-full bg-warning"
                                  title="فيه تعديل غير محفوظ"
                                />
                              ) : null}
                              {tab.pinned ? null : (
                                <button
                                  type="button"
                                  aria-label={`إغلاق ${tab.label}`}
                                  onClick={() => requestClose(tab)}
                                  className={cn(
                                    "shrink-0 rounded p-0.5 transition-opacity",
                                    active
                                      ? "opacity-60 hover:bg-primary/15 hover:opacity-100"
                                      : "opacity-0 group-hover:opacity-70 hover:!opacity-100",
                                  )}
                                >
                                  <X className="h-3 w-3" />
                                </button>
                              )}
                            </div>
                          </ContextMenuTrigger>
                          <ContextMenuContent className="w-44">
                            {renderTabMenu(tab, index, active)}
                          </ContextMenuContent>
                        </ContextMenu>
                      )}
                    </SortableChip>
                    {tab.pinned && !tabs[index + 1]?.pinned ? (
                      <span
                        aria-hidden="true"
                        className="mx-1 h-4 w-px shrink-0 bg-border"
                      />
                    ) : null}
                  </Fragment>
                );
              })}
            </SortableContext>
            <DragOverlay dropAnimation={null}>
              {draggingTab ? (
                <div className="flex h-[30px] max-w-[230px] items-center gap-1.5 rounded-md border border-primary/30 bg-primary/10 px-2.5 text-xs font-semibold text-primary shadow-lg">
                  <span className="min-w-0 truncate">{draggingTab.label}</span>
                </div>
              ) : null}
            </DragOverlay>
          </DndContext>
        </div>

        <span
          className="shrink-0 border-s ps-2 text-[10px] tabular-nums text-muted-foreground"
          title={
            overCeiling
              ? "فيه تابات فيها تعديل غير محفوظ منعتها من القفل"
              : undefined
          }
        >
          {tabs.length}/{MAX_TABS}
        </span>

        <Popover open={panelOpen} onOpenChange={setPanelOpen}>
          <PopoverTrigger asChild>
            <button
              type="button"
              aria-label="كل التابات"
              aria-expanded={panelOpen}
              className={cn(
                "ms-2 flex h-[28px] shrink-0 items-center gap-1.5 rounded-md border px-2 text-[11px] font-bold",
                panelOpen
                  ? "border-primary/30 bg-primary/10 text-primary"
                  : "bg-background text-muted-foreground hover:bg-muted hover:text-foreground",
              )}
            >
              <Layers className="h-3.5 w-3.5" />
              كل التابات
              <span className="grid h-4 min-w-4 place-items-center rounded bg-primary/10 px-1 text-[10px] font-bold text-primary tabular-nums">
                {tabs.length}
              </span>
            </button>
          </PopoverTrigger>
          <PopoverContent
            align="end"
            sideOffset={6}
            className="w-auto border-0 bg-transparent p-0 shadow-none"
          >
            <WorkspaceTabsPanel
              tabs={tabs}
              activeIdentity={currentIdentity}
              maxTabs={MAX_TABS}
              onOpen={(tab) => {
                setPanelOpen(false);
                navigate(tab.path);
              }}
              onClose={requestClose}
              onCloseOthers={requestCloseOthers}
              onCloseAll={requestCloseAll}
              onTogglePin={(tab) =>
                setScreenPinned(tabIdentity(tab.path), !tab.pinned)
              }
              onMove={moveByStep}
              overCeiling={overCeiling}
            />
          </PopoverContent>
        </Popover>

        <AlertDialog
          open={pending !== null}
          onOpenChange={(open) => {
            if (!open) setPending(null);
          }}
        >
          <AlertDialogContent>
            <AlertDialogHeader>
              <AlertDialogTitle>{pendingTitle}</AlertDialogTitle>
              <AlertDialogDescription>{pendingBody}</AlertDialogDescription>
            </AlertDialogHeader>
            <AlertDialogFooter>
              <AlertDialogCancel>سيبها مفتوحة</AlertDialogCancel>
              <AlertDialogAction
                onClick={confirmPending}
                className="bg-destructive text-destructive-foreground hover:bg-destructive/90"
              >
                اقفل وخسّر التعديل
              </AlertDialogAction>
            </AlertDialogFooter>
          </AlertDialogContent>
        </AlertDialog>
      </nav>

      {/* Compact row for phones: same tabs, one line, the sheet has the rest. */}
      <div className="flex h-[34px] items-center gap-1 border-b bg-background px-2 lg:hidden">
        <div
          ref={mobileTrackRef}
          className="flex min-w-0 flex-1 items-center gap-1 overflow-x-auto"
        >
          {tabs.map((tab, index) => {
            const identity = tabIdentity(tab.path);
            const active = identity === currentIdentity;
            const Icon = iconForPath(tab.path);
            return (
              <ContextMenu key={identity}>
                <ContextMenuTrigger asChild>
                  <button
                    type="button"
                    data-tab-chip={identity}
                    onClick={() => navigate(tab.path)}
                    aria-current={active ? "page" : undefined}
                    className={cn(
                      "flex h-[24px] shrink-0 items-center gap-1 rounded-md border px-1.5 text-[10.5px]",
                      active
                        ? "border-primary/30 bg-primary/10 font-bold text-primary"
                        : tab.pinned
                          ? "border-border bg-muted font-semibold text-foreground"
                          : "border-transparent font-semibold text-muted-foreground",
                    )}
                  >
                    {tab.pinned ? (
                      <Pin className="h-2.5 w-2.5 shrink-0 text-primary" />
                    ) : (
                      <Icon
                        className="h-2.5 w-2.5 shrink-0 opacity-70"
                        aria-hidden="true"
                      />
                    )}
                    <span className="max-w-[110px] truncate">{tab.label}</span>
                    {tab.dirty ? (
                      <span
                        className="h-1 w-1 shrink-0 rounded-full bg-warning"
                        title="فيه تعديل غير محفوظ"
                      />
                    ) : null}
                  </button>
                </ContextMenuTrigger>
                <ContextMenuContent className="w-44">
                  {renderTabMenu(tab, index, active)}
                </ContextMenuContent>
              </ContextMenu>
            );
          })}
        </div>
        <button
          type="button"
          aria-label="كل التابات"
          aria-expanded={sheetOpen}
          onClick={() => setSheetOpen(true)}
          className="flex h-[24px] shrink-0 items-center gap-1 rounded-md border border-primary/30 bg-primary/10 px-1.5 text-[10.5px] font-bold text-primary"
        >
          <Layers className="h-3 w-3" />
          <span className="tabular-nums">{tabs.length}</span>
        </button>
      </div>

      <Sheet open={sheetOpen} onOpenChange={setSheetOpen}>
        <SheetContent side="bottom" className="p-0 pb-3">
          <SheetTitle className="sr-only">كل التابات</SheetTitle>
          <WorkspaceTabsPanel
            tabs={tabs}
            activeIdentity={currentIdentity}
            maxTabs={MAX_TABS}
            className="w-full rounded-none border-0 shadow-none"
            onOpen={(tab) => {
              setSheetOpen(false);
              navigate(tab.path);
            }}
            onClose={requestClose}
            onCloseOthers={requestCloseOthers}
            onCloseAll={requestCloseAll}
            onTogglePin={(tab) =>
              setScreenPinned(tabIdentity(tab.path), !tab.pinned)
            }
            onMove={moveByStep}
            overCeiling={overCeiling}
          />
        </SheetContent>
      </Sheet>
    </>
  );
}
