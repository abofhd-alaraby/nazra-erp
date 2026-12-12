import { useCallback, useRef } from "react";
import { ChevronLeft, ChevronRight, Pin, X } from "lucide-react";
import { cn } from "@/lib/utils";
import { tabIdentity, type WorkspaceTab } from "@/lib/workspace/workspaceTabs";
import { iconForPath } from "@/lib/workspace/screenIcons";
import { SHORTCUT_HINTS } from "@/lib/workspace/tabShortcuts";

export interface WorkspaceTabsPanelProps {
  tabs: WorkspaceTab[];
  activeIdentity: string | null;
  maxTabs: number;
  onOpen: (tab: WorkspaceTab) => void;
  onClose: (tab: WorkspaceTab) => void;
  onCloseOthers: (tab: WorkspaceTab) => void;
  onCloseAll: () => void;
  onTogglePin?: (tab: WorkspaceTab) => void;
  /** Reorder inside the tab's own group: -1 moves it forward, 1 moves it back. */
  onMove?: (tab: WorkspaceTab, direction: -1 | 1) => void;
  overCeiling?: boolean;
  className?: string;
}

/**
 * The open-screens list behind «كل التابات» (unified tabs plan, phase 2).
 *
 * The same component serves the desktop dropdown and the mobile sheet, so the
 * two can never drift apart: pinned screens first, then the rest in the order
 * they were opened, and every action the bar offers lives here as well.
 */
export function WorkspaceTabsPanel({
  tabs,
  activeIdentity,
  maxTabs,
  onOpen,
  onClose,
  onCloseOthers,
  onCloseAll,
  onTogglePin,
  onMove,
  overCeiling = false,
  className,
}: WorkspaceTabsPanelProps) {
  const listRef = useRef<HTMLDivElement | null>(null);

  const pinned = tabs.filter((tab) => tab.pinned);
  const rest = tabs.filter((tab) => !tab.pinned);
  const activeTab =
    tabs.find((tab) => tabIdentity(tab.path) === activeIdentity) ?? null;
  const canCloseOthers =
    tabs.filter((tab) => !tab.pinned).length > (activeTab ? 1 : 0);

  const onKeyDown = useCallback(
    (event: React.KeyboardEvent<HTMLDivElement>) => {
      const keys = ["ArrowDown", "ArrowUp", "Home", "End", "Delete"];
      if (!keys.includes(event.key)) return;
      const rows = Array.from(
        listRef.current?.querySelectorAll<HTMLButtonElement>(
          "[data-panel-row]",
        ) ?? [],
      );
      const index = rows.findIndex((row) => row === document.activeElement);
      if (index < 0) return;
      event.preventDefault();

      if (event.key === "Delete") {
        const identity = rows[index].dataset.panelRow ?? "";
        const tab = tabs.find((item) => tabIdentity(item.path) === identity);
        if (tab) onClose(tab);
        return;
      }

      let next = index;
      if (event.key === "ArrowDown") next = index + 1;
      if (event.key === "ArrowUp") next = index - 1;
      if (event.key === "Home") next = 0;
      if (event.key === "End") next = rows.length - 1;
      rows[Math.min(rows.length - 1, Math.max(0, next))]?.focus();
    },
    [onClose, tabs],
  );

  const row = (tab: WorkspaceTab) => {
    const identity = tabIdentity(tab.path);
    const active = identity === activeIdentity;
    const Icon = iconForPath(tab.path);
    return (
      <div
        key={identity}
        className={cn(
          "group flex h-11 items-center gap-2 rounded-lg px-1.5",
          active
            ? "bg-primary/10"
            : tab.pinned
              ? "border border-border/60 bg-muted/40"
              : "hover:bg-muted",
        )}
      >
        <button
          type="button"
          data-panel-row={identity}
          aria-current={active ? "page" : undefined}
          onClick={() => onOpen(tab)}
          className="flex min-w-0 flex-1 items-center gap-2 text-start"
        >
          <span
            className={cn(
              "grid h-6 w-6 shrink-0 place-items-center rounded-md",
              active
                ? "bg-background text-primary"
                : "bg-muted text-muted-foreground",
            )}
          >
            <Icon className="h-3.5 w-3.5" aria-hidden="true" />
          </span>
          <span
            className={cn(
              "min-w-0 flex-1 truncate text-xs",
              active
                ? "font-bold text-primary"
                : "font-semibold text-foreground",
            )}
          >
            {tab.label}
          </span>
          {tab.recordId ? (
            <span
              className="shrink-0 font-mono text-[10px] text-muted-foreground"
              dir="ltr"
            >
              {tab.recordId}
            </span>
          ) : null}
          {tab.pinned ? (
            <Pin className="h-3 w-3 shrink-0 text-primary" aria-label="مثبّت" />
          ) : null}
          {tab.dirty ? (
            <span
              className="h-1.5 w-1.5 shrink-0 rounded-full bg-warning"
              title="فيه تعديل غير محفوظ"
            />
          ) : null}
        </button>
        {onMove ? (
          <span className="flex shrink-0 items-center">
            <button
              type="button"
              aria-label={`حرّك ${tab.label} يمين`}
              onClick={() => onMove(tab, -1)}
              className="grid h-6 w-5 place-items-center rounded text-muted-foreground hover:bg-background hover:text-foreground"
            >
              <ChevronRight className="h-3 w-3" />
            </button>
            <button
              type="button"
              aria-label={`حرّك ${tab.label} شمال`}
              onClick={() => onMove(tab, 1)}
              className="grid h-6 w-5 place-items-center rounded text-muted-foreground hover:bg-background hover:text-foreground"
            >
              <ChevronLeft className="h-3 w-3" />
            </button>
          </span>
        ) : null}
        {onTogglePin ? (
          <button
            type="button"
            aria-label={
              tab.pinned ? `إلغاء تثبيت ${tab.label}` : `تثبيت ${tab.label}`
            }
            onClick={() => onTogglePin(tab)}
            className={cn(
              "grid h-6 w-6 shrink-0 place-items-center rounded-md border",
              tab.pinned
                ? "border-primary/30 bg-background text-primary"
                : "text-muted-foreground opacity-0 group-hover:opacity-100 hover:bg-background hover:text-foreground",
            )}
          >
            <Pin className="h-3 w-3" />
          </button>
        ) : null}
        {tab.pinned ? null : (
          <button
            type="button"
            aria-label={`إغلاق ${tab.label}`}
            onClick={() => onClose(tab)}
            className="grid h-6 w-6 shrink-0 place-items-center rounded-md border text-muted-foreground hover:bg-background hover:text-foreground"
          >
            <X className="h-3 w-3" />
          </button>
        )}
      </div>
    );
  };

  return (
    <div
      role="dialog"
      aria-label="كل التابات"
      className={cn(
        "w-[330px] rounded-xl border bg-popover p-2 shadow-lg",
        className,
      )}
    >
      <div className="flex items-center gap-2 border-b px-1 pb-2">
        <span className="text-sm font-bold">كل التابات</span>
        <span className="grid h-4 min-w-4 place-items-center rounded bg-primary/10 px-1 text-[10px] font-bold text-primary tabular-nums">
          {tabs.length}
        </span>
        <span className="ms-auto text-[10px] tabular-nums text-muted-foreground">
          {tabs.length}/{maxTabs}
        </span>
      </div>

      <div
        ref={listRef}
        onKeyDown={onKeyDown}
        className="max-h-[320px] overflow-y-auto py-1"
      >
        {pinned.length > 0 ? (
          <>
            <p className="px-1 pb-0.5 pt-1 text-[10px] font-bold text-muted-foreground">
              مثبّت
            </p>
            {pinned.map(row)}
          </>
        ) : null}
        <p className="px-1 pb-0.5 pt-1 text-[10px] font-bold text-muted-foreground">
          مفتوح
        </p>
        {rest.map(row)}
        {rest.length === 0 ? (
          <p className="px-1 py-2 text-[11px] text-muted-foreground">
            مفيش شاشات تانية مفتوحة.
          </p>
        ) : null}
      </div>

      {overCeiling ? (
        <p className="mx-1 mt-1.5 rounded-md border border-warning/40 bg-warning/10 px-2 py-1 text-[10px] font-semibold text-foreground">
          السقف اتملى: فيه تابات مثبتة أو فيها تعديل غير محفوظ. شيل تثبيت واحد
          أو اقفل تاب.
        </p>
      ) : null}

      <p className="flex flex-wrap items-center gap-x-2 gap-y-1 px-1 pt-1.5 text-[9.5px] text-muted-foreground">
        {SHORTCUT_HINTS.map((hint) => (
          <span key={hint.keys} className="flex items-center gap-1">
            <kbd
              dir="ltr"
              className="rounded border bg-muted px-1 font-mono text-[9px] text-foreground"
            >
              {hint.keys}
            </kbd>
            {hint.label}
          </span>
        ))}
      </p>

      <div className="flex gap-1.5 border-t pt-2">
        <button
          type="button"
          disabled={!activeTab || !canCloseOthers}
          onClick={() => activeTab && onCloseOthers(activeTab)}
          className="h-8 flex-1 rounded-md border bg-background text-[11px] font-bold text-foreground disabled:opacity-40"
        >
          اقفل الباقي
        </button>
        <button
          type="button"
          disabled={tabs.filter((tab) => !tab.pinned).length === 0}
          onClick={onCloseAll}
          className="h-8 flex-1 rounded-md border border-destructive/30 bg-destructive/5 text-[11px] font-bold text-destructive disabled:opacity-40"
        >
          اقفل الكل
        </button>
      </div>
    </div>
  );
}
