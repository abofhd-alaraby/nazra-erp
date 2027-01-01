import { useEffect, useMemo, useState } from "react";
import { useSyncExternalStore } from "react";
import {
  DndContext,
  KeyboardSensor,
  PointerSensor,
  closestCenter,
  useSensor,
  useSensors,
  type DragEndEvent,
} from "@dnd-kit/core";
import {
  SortableContext,
  horizontalListSortingStrategy,
  sortableKeyboardCoordinates,
  useSortable,
} from "@dnd-kit/sortable";
import { CSS } from "@dnd-kit/utilities";
import {
  BarChart3,
  Boxes,
  ChevronDown,
  FileText,
  GripVertical,
  LayoutDashboard,
  LayoutGrid,
  Package,
  Pin,
  Receipt,
  Settings,
  Store,
  Truck,
  Users,
  Wallet,
  X,
} from "@/ui/icons";
import { useLocation, useNavigate } from "@/lib/router-compat";
import {
  Popover,
  PopoverContent,
  PopoverTrigger,
} from "@/components/ui/popover";
import { cn } from "@/lib/utils";
import { routeLabels } from "./SmartBreadcrumbs";
import {
  MAX_TABS,
  STORAGE_KEY,
  closeAll,
  closeOthers,
  closeTab,
  commitTabs,
  compactVisible,
  getServerTabsSnapshot,
  getTabsSnapshot,
  refreshTabsFromStorage,
  reorderTabs,
  routeAfterClose,
  subscribeTabs,
  trackScreen,
  type WorkspaceTab,
} from "@/lib/workspace/workspaceTabs";

/**
 * Screens that keep their own chrome for now. The permissions screens are on a
 * separate review path, so the bar is not mounted on them (17 Dec 2026).
 */
const HIDDEN_PREFIXES = ["/admin/permissions", "/admin/user-permissions"];

export function labelFor(pathname: string): string {
  const segs = pathname.split("/").filter(Boolean);
  if (segs.length === 0) return "الرئيسية";
  const base = routeLabels[segs[0]] || segs[0];
  if (segs.length === 1) return base;
  const last = segs[segs.length - 1];
  return `${base} · ${routeLabels[last] || last}`;
}

/** A compact chip carries an icon and the shortest label that still names the screen. */
function shortLabel(label: string): string {
  const [head] = label.split("·");
  return head.trim() || label;
}

const TAB_ICONS: { match: RegExp; Icon: typeof FileText }[] = [
  { match: /^\/(dashboard)?$/, Icon: LayoutDashboard },
  { match: /^\/invoices/, Icon: Receipt },
  { match: /^\/(customers|collections)/, Icon: Users },
  { match: /^\/(products|inventory|categories|price-lists)/, Icon: Package },
  { match: /^\/(quotations|quotes|sales-orders|sales-pipeline)/, Icon: Store },
  {
    match:
      /^\/(purchase-orders|purchase-invoices|goods-receipts|delivery-notes|suppliers)/,
    Icon: Truck,
  },
  { match: /^\/(payments|supplier-payments|treasury|expenses)/, Icon: Wallet },
  { match: /^\/(reports|kpis)/, Icon: BarChart3 },
  { match: /^\/settings/, Icon: Settings },
];

function iconFor(pathname: string) {
  const path = pathname.split("?")[0];
  return TAB_ICONS.find(({ match }) => match.test(path))?.Icon ?? FileText;
}

/**
 * Records the screen on display as a tab. The shell calls this once, so the
 * desktop bar and the compact bar never disagree about what is open.
 */
export function useWorkspaceTabTracking(): void {
  const location = useLocation();

  useEffect(() => {
    const full = location.pathname + (location.search ?? "");
    trackScreen(full, labelFor(location.pathname));
  }, [location.pathname, location.search]);

  useEffect(() => {
    const onStorage = (event: StorageEvent) => {
      if (!event.key || event.key === STORAGE_KEY) refreshTabsFromStorage();
    };
    window.addEventListener("storage", onStorage);
    return () => window.removeEventListener("storage", onStorage);
  }, []);
}

interface WorkspaceTabsBarProps {
  /** `compact` is the phone bar: icon + short name, three chips and a "+N". */
  variant?: "desktop" | "compact";
}

/**
 * One fixed bar of open screens under the header, on every screen (decision 327;
 * unified bar approved 13 Dec 2026). It takes its own height from the page
 * instead of overlaying content, keeps the pinned home tab, and persists the
 * rest across browser and app restarts.
 */
export function WorkspaceTabsBar({
  variant = "desktop",
}: WorkspaceTabsBarProps) {
  const location = useLocation();
  const navigate = useNavigate();
  const tabs = useSyncExternalStore(
    subscribeTabs,
    getTabsSnapshot,
    getServerTabsSnapshot,
  );
  const [menuOpen, setMenuOpen] = useState(false);

  const current = location.pathname;
  const compact = variant === "compact";

  const pinned = useMemo(() => tabs.filter((t) => t.pinned), [tabs]);
  const movable = useMemo(() => tabs.filter((t) => !t.pinned), [tabs]);
  const compactTabs = useMemo(
    () =>
      compact ? compactVisible(tabs, current, 3) : { visible: [], hidden: 0 },
    [compact, tabs, current],
  );

  const sensors = useSensors(
    useSensor(PointerSensor, { activationConstraint: { distance: 6 } }),
    useSensor(KeyboardSensor, {
      coordinateGetter: sortableKeyboardCoordinates,
    }),
  );

  if (
    HIDDEN_PREFIXES.some(
      (prefix) => current === prefix || current.startsWith(`${prefix}/`),
    )
  ) {
    return null;
  }

  const isActive = (tab: WorkspaceTab) => tab.path.split("?")[0] === current;

  const go = (path: string) => {
    setMenuOpen(false);
    navigate(path);
  };

  const close = (path: string) => {
    const target = routeAfterClose(tabs, path, current);
    commitTabs(closeTab(tabs, path));
    if (target) navigate(target);
  };

  const closeOthersHere = () => {
    const keep = tabs.find((t) => isActive(t)) ?? tabs[tabs.length - 1];
    if (!keep) return;
    commitTabs(closeOthers(tabs, keep.path));
    setMenuOpen(false);
  };

  const closeEverything = () => {
    const wasHome = current === "/" || current === "/dashboard";
    commitTabs(closeAll(tabs));
    setMenuOpen(false);
    if (!wasHome) navigate("/dashboard");
  };

  const onDragEnd = (event: DragEndEvent) => {
    const { active, over } = event;
    if (!over || active.id === over.id) return;
    commitTabs(reorderTabs(tabs, String(active.id), String(over.id)));
  };

  const closableCount = tabs.filter((t) => !t.pinned).length;
  const allTabsButton = (
    <Popover open={menuOpen} onOpenChange={setMenuOpen}>
      <PopoverTrigger asChild>
        {compact ? (
          <button
            type="button"
            aria-label={`كل التابات، ${tabs.length} من ${MAX_TABS}`}
            title="كل التابات"
            className="relative grid h-6 w-6 flex-none place-items-center rounded-md border border-border bg-card text-primary shadow-xs"
          >
            <LayoutGrid className="h-3 w-3" aria-hidden />
            <span className="absolute -top-1 -end-1 grid h-3.5 min-w-3.5 place-items-center rounded-full border-[1.5px] border-surface-sunken bg-primary px-0.5 text-3xs font-bold leading-none text-primary-foreground">
              {tabs.length}
            </span>
          </button>
        ) : (
          <button
            type="button"
            className="flex h-[26px] flex-none items-center gap-1.5 rounded-lg px-2 text-xs font-semibold text-foreground transition-colors hover:bg-card/70"
          >
            <LayoutGrid className="h-3 w-3 text-primary" aria-hidden />
            <span>كل التابات</span>
            <span className="rounded-full bg-primary/12 px-1.5 text-2xs font-bold tabular-nums text-primary-text">
              {tabs.length}/{MAX_TABS}
            </span>
            <ChevronDown
              className="h-3 w-3 text-muted-foreground"
              aria-hidden
            />
          </button>
        )}
      </PopoverTrigger>
      <PopoverContent
        align="start"
        side="bottom"
        sideOffset={6}
        className="w-72 p-0"
      >
        <div className="flex items-center justify-between border-b px-3 py-2">
          <span className="text-xs font-semibold text-foreground">
            التابات المفتوحة
          </span>
          <span className="text-2xs text-muted-foreground">
            {tabs.length} من {MAX_TABS}
          </span>
        </div>
        <ul className="max-h-72 overflow-y-auto p-1">
          {tabs.map((tab) => {
            const active = isActive(tab);
            return (
              <li key={tab.path}>
                <div
                  className={cn(
                    "flex items-center gap-1 rounded-md px-1.5 py-1",
                    active ? "bg-primary-soft" : "hover:bg-muted",
                  )}
                >
                  <button
                    type="button"
                    onClick={() => go(tab.path)}
                    aria-current={active ? "page" : undefined}
                    className={cn(
                      "flex min-w-0 flex-1 items-center gap-1.5 rounded px-1 py-0.5 text-start text-xs",
                      active
                        ? "font-bold text-primary-text"
                        : "text-foreground",
                    )}
                  >
                    {tab.pinned ? (
                      <Pin
                        className="h-3 w-3 flex-none text-primary"
                        aria-hidden
                      />
                    ) : (
                      <FileText
                        className="h-3 w-3 flex-none text-muted-foreground"
                        aria-hidden
                      />
                    )}
                    <span className="truncate">{tab.label}</span>
                    {active && (
                      <span className="ms-auto flex-none text-3xs text-primary-text">
                        الحالية
                      </span>
                    )}
                  </button>
                  {!tab.pinned && (
                    <button
                      type="button"
                      onClick={() => close(tab.path)}
                      aria-label={`إغلاق ${tab.label}`}
                      className="grid h-5 w-5 flex-none place-items-center rounded text-muted-foreground hover:bg-card hover:text-foreground"
                    >
                      <X className="h-3 w-3" aria-hidden />
                    </button>
                  )}
                </div>
              </li>
            );
          })}
        </ul>
        <div className="flex items-center justify-end gap-1 border-t p-1.5">
          <button
            type="button"
            onClick={closeOthersHere}
            disabled={closableCount <= 1}
            className="rounded-md px-2 py-1 text-2xs font-semibold text-foreground hover:bg-muted disabled:opacity-40"
          >
            اقفل الباقي
          </button>
          <button
            type="button"
            onClick={closeEverything}
            disabled={closableCount === 0}
            className="rounded-md px-2 py-1 text-2xs font-semibold text-destructive-text hover:bg-destructive/10 disabled:opacity-40"
          >
            اقفل الكل
          </button>
        </div>
      </PopoverContent>
    </Popover>
  );

  if (compact) {
    return (
      <nav
        aria-label="الشاشات المفتوحة"
        className="sticky top-12 z-30 flex h-9 items-center gap-1.5 border-b border-border bg-surface-sunken px-2 lg:hidden"
      >
        <div className="flex min-w-0 flex-1 items-center gap-1 overflow-x-auto">
          {compactTabs.visible.map((tab) => {
            const active = isActive(tab);
            const Icon = iconFor(tab.path);
            return (
              <div
                key={tab.path}
                className={cn(
                  "flex h-6 flex-none items-center gap-1 rounded-md border px-1.5 text-2xs",
                  active
                    ? "border-primary/35 bg-primary-soft font-bold text-primary-text"
                    : "border-transparent text-muted-foreground",
                )}
              >
                {tab.pinned && (
                  <Pin
                    className="h-2.5 w-2.5 flex-none text-primary"
                    aria-hidden
                  />
                )}
                <button
                  type="button"
                  onClick={() => go(tab.path)}
                  aria-current={active ? "page" : undefined}
                  className="flex min-w-0 items-center gap-1"
                >
                  {!tab.pinned && (
                    <Icon className="h-3 w-3 flex-none" aria-hidden />
                  )}
                  <span className="max-w-[92px] truncate font-semibold">
                    {shortLabel(tab.label)}
                  </span>
                </button>
                {!tab.pinned && active && (
                  <button
                    type="button"
                    onClick={() => close(tab.path)}
                    aria-label={`إغلاق ${tab.label}`}
                    className="grid h-4 w-4 flex-none place-items-center rounded opacity-70"
                  >
                    <X className="h-2.5 w-2.5" aria-hidden />
                  </button>
                )}
              </div>
            );
          })}
          {compactTabs.hidden > 0 && (
            <button
              type="button"
              onClick={() => setMenuOpen(true)}
              aria-label={`${compactTabs.hidden} تابات أخرى`}
              className="flex h-5.5 flex-none items-center rounded-md border border-primary/20 bg-primary/10 px-1.5 text-2xs font-bold text-primary-text"
            >
              +{compactTabs.hidden}
            </button>
          )}
        </div>
        {allTabsButton}
      </nav>
    );
  }

  return (
    <nav
      aria-label="الشاشات المفتوحة"
      className="sticky top-16 z-20 flex h-[38px] items-center gap-2 border-b border-border-strong bg-surface-sunken px-3"
    >
      <DndContext
        sensors={sensors}
        collisionDetection={closestCenter}
        onDragEnd={onDragEnd}
      >
        <div className="flex min-w-0 flex-1 items-center gap-1 overflow-hidden">
          {pinned.map((tab) => {
            const active = isActive(tab);
            return (
              <div
                key={tab.path}
                className={cn(
                  "flex h-[26px] flex-none items-center gap-1.5 rounded-lg border px-2 text-xs",
                  active
                    ? "border-primary/35 bg-primary-soft font-bold text-primary-text shadow-xs"
                    : "border-border bg-card font-semibold text-foreground shadow-xs",
                )}
              >
                <Pin className="h-3 w-3 flex-none text-primary" aria-hidden />
                <button
                  type="button"
                  onClick={() => go(tab.path)}
                  aria-current={active ? "page" : undefined}
                  className="max-w-[160px] truncate"
                >
                  {tab.label}
                </button>
              </div>
            );
          })}
          <SortableContext
            items={movable.map((t) => t.path)}
            strategy={horizontalListSortingStrategy}
          >
            {movable.map((tab) => (
              <SortableTab
                key={tab.path}
                tab={tab}
                active={isActive(tab)}
                onOpen={() => go(tab.path)}
                onClose={() => close(tab.path)}
              />
            ))}
          </SortableContext>
        </div>
      </DndContext>
      <div className="flex flex-none items-center gap-2">
        <span className="h-4 w-px bg-border-strong" aria-hidden />
        {allTabsButton}
      </div>
    </nav>
  );
}

interface SortableTabProps {
  tab: WorkspaceTab;
  active: boolean;
  onOpen: () => void;
  onClose: () => void;
}

function SortableTab({ tab, active, onOpen, onClose }: SortableTabProps) {
  const {
    attributes,
    listeners,
    setNodeRef,
    transform,
    transition,
    isDragging,
  } = useSortable({ id: tab.path });

  return (
    <div
      ref={setNodeRef}
      style={{ transform: CSS.Transform.toString(transform), transition }}
      className={cn(
        "group/tab flex h-[26px] flex-none items-center gap-1 rounded-lg border ps-1 pe-2 text-xs",
        active
          ? "border-primary/35 bg-primary-soft font-bold text-primary-text shadow-xs"
          : "border-transparent font-medium text-muted-foreground hover:bg-card/70 hover:text-foreground",
        isDragging && "z-10 opacity-80 shadow-md",
      )}
    >
      <button
        type="button"
        {...attributes}
        {...listeners}
        aria-label={`اسحب ${tab.label} لترتيب التابات`}
        className="grid h-4 w-3.5 flex-none cursor-grab place-items-center rounded text-muted-foreground opacity-0 transition-opacity focus-visible:opacity-100 group-hover/tab:opacity-60 active:cursor-grabbing"
      >
        <GripVertical className="h-3 w-3" aria-hidden />
      </button>
      <button
        type="button"
        onClick={onOpen}
        aria-current={active ? "page" : undefined}
        className="max-w-[170px] truncate"
      >
        {tab.label}
      </button>
      <button
        type="button"
        onClick={onClose}
        aria-label={`إغلاق ${tab.label}`}
        className={cn(
          "grid h-3.5 w-3.5 flex-none place-items-center rounded transition-opacity hover:bg-muted",
          active
            ? "opacity-70 hover:opacity-100"
            : "opacity-0 group-hover/tab:opacity-100 focus-visible:opacity-100",
        )}
      >
        <X className="h-2.5 w-2.5" aria-hidden />
      </button>
    </div>
  );
}
