/**
 * ViewTablePanel (v5) — the approved «عرض الجدول» panel.
 *
 * Two sections (ظاهرة / مخفية) with a counter each, a column dragged from one
 * section to the other in the same gesture with an insertion line, the core
 * columns pinned to the visible section with a lock and a short reason, hide
 * all / show all, a dashed preview in the table itself while dragging, Esc and
 * keyboard navigation, per-user autosave and a reset that says whose setting
 * it is.
 *
 * Presentation only: it reads and writes the table layout the screen already
 * keeps per user, and never touches data, permissions or queries.
 */
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  Eye,
  EyeOff,
  GripVertical,
  Lock,
  RotateCcw,
  Search,
  X,
} from "@/ui/icons";
import { cn } from "@/lib/utils";

export interface ViewTableColumn {
  key: string;
  label: string;
  /** A column the screen cannot hide (an identifier, or one export needs). */
  locked?: boolean;
  /** Short caption beside the name, e.g. «أساسي». */
  reason?: string;
  /** Longer explanation, shown on hover. */
  hint?: string;
}

/** Where the dragged column would land, for the dashed preview in the table. */
export interface ViewTableDropPreview {
  key: string;
  beforeKey: string | null;
}

interface ViewTablePanelProps {
  columns: ViewTableColumn[];
  orderedKeys: string[];
  hiddenKeys: string[];
  onToggle: (key: string) => void;
  onReorder: (nextOrder: string[]) => void;
  onSetHidden: (nextHidden: string[]) => void;
  onReset: () => void;
  onPreviewChange: (preview: ViewTableDropPreview | null) => void;
  onClose: () => void;
}

type Section = "shown" | "hidden";

interface DropTarget {
  section: Section;
  index: number;
}

export function ViewTablePanel({
  columns,
  orderedKeys,
  hiddenKeys,
  onToggle,
  onReorder,
  onSetHidden,
  onReset,
  onPreviewChange,
  onClose,
}: ViewTablePanelProps) {
  const [query, setQuery] = useState("");
  const [dragging, setDragging] = useState<string | null>(null);
  const [drop, setDrop] = useState<DropTarget | null>(null);
  const [confirmHideAll, setConfirmHideAll] = useState(false);
  const rowRefs = useRef<(HTMLButtonElement | null)[]>([]);

  const byKey = useMemo(
    () => new Map(columns.map((c) => [c.key, c])),
    [columns],
  );
  const lockedKeys = useMemo(
    () => columns.filter((c) => c.locked).map((c) => c.key),
    [columns],
  );
  const matches = useCallback(
    (key: string) => {
      const label = byKey.get(key)?.label ?? key;
      return label.includes(query.trim());
    },
    [byKey, query],
  );

  const shown = useMemo(
    () =>
      orderedKeys.filter((key) => !hiddenKeys.includes(key) && matches(key)),
    [orderedKeys, hiddenKeys, matches],
  );
  const hidden = useMemo(
    () => orderedKeys.filter((key) => hiddenKeys.includes(key) && matches(key)),
    [orderedKeys, hiddenKeys, matches],
  );
  const shownCount = orderedKeys.filter(
    (key) => !hiddenKeys.includes(key),
  ).length;
  const hiddenCount = orderedKeys.filter((key) =>
    hiddenKeys.includes(key),
  ).length;

  // A drag that ends anywhere must clear the preview, even if it ends outside
  // the panel (the table's dashed band is the only thing the user sees then).
  useEffect(() => {
    if (!dragging) onPreviewChange(null);
  }, [dragging, onPreviewChange]);

  const previewFor = useCallback(
    (key: string, target: DropTarget): ViewTableDropPreview | null => {
      if (target.section === "hidden") return null;
      const list = shown.filter((k) => k !== key);
      return { key, beforeKey: list[target.index] ?? null };
    },
    [shown],
  );

  const setDropAt = useCallback(
    (key: string, target: DropTarget) => {
      setDrop(target);
      onPreviewChange(previewFor(key, target));
    },
    [onPreviewChange, previewFor],
  );

  const commitDrop = useCallback(
    (key: string, target: DropTarget) => {
      setDragging(null);
      setDrop(null);
      onPreviewChange(null);
      const column = byKey.get(key);
      if (!column || column.locked) return;
      if (target.section === "hidden") {
        if (!hiddenKeys.includes(key)) onSetHidden([...hiddenKeys, key]);
        return;
      }
      const nextOrder = orderedKeys.filter((k) => k !== key);
      const anchor = shown.filter((k) => k !== key)[target.index];
      const at = anchor ? nextOrder.indexOf(anchor) : nextOrder.length;
      nextOrder.splice(at < 0 ? nextOrder.length : at, 0, key);
      onReorder(nextOrder);
      if (hiddenKeys.includes(key))
        onSetHidden(hiddenKeys.filter((k) => k !== key));
    },
    [
      byKey,
      hiddenKeys,
      onPreviewChange,
      onReorder,
      onSetHidden,
      orderedKeys,
      shown,
    ],
  );

  const hideAll = useCallback(() => {
    const next = orderedKeys.filter((key) => !lockedKeys.includes(key));
    if (lockedKeys.length > 0 && !confirmHideAll) {
      setConfirmHideAll(true);
      return;
    }
    setConfirmHideAll(false);
    onSetHidden(next);
  }, [confirmHideAll, lockedKeys, onSetHidden, orderedKeys]);

  // Arrow keys walk the rows in reading order; Space flips the row's column.
  const focusRow = useCallback((index: number) => {
    const node = rowRefs.current[index];
    if (node) node.focus();
  }, []);

  const handleRowKeyDown = useCallback(
    (
      event: React.KeyboardEvent<HTMLButtonElement>,
      index: number,
      key: string,
    ) => {
      if (event.key === "ArrowDown") {
        event.preventDefault();
        focusRow(Math.min(index + 1, shown.length + hidden.length - 1));
      } else if (event.key === "ArrowUp") {
        event.preventDefault();
        focusRow(Math.max(index - 1, 0));
      } else if (event.key === " " || event.key === "Enter") {
        event.preventDefault();
        if (!byKey.get(key)?.locked) onToggle(key);
      } else if (event.key === "Escape") {
        event.preventDefault();
        onClose();
      }
    },
    [byKey, focusRow, hidden.length, onClose, onToggle, shown.length],
  );

  const row = (
    key: string,
    section: Section,
    index: number,
    flatIndex: number,
  ) => {
    const column = byKey.get(key);
    if (!column) return null;
    const isLocked = Boolean(column.locked);
    const visible = section === "shown";
    const isDragging = dragging === key;
    return (
      <div key={`${section}-${key}`} className="relative">
        {dragging &&
          drop &&
          drop.section === section &&
          drop.index === index && (
            <div className="relative my-0.5 h-5">
              <span className="absolute inset-x-0 top-1/2 h-0.5 -translate-y-1/2 rounded-full bg-primary" />
              <span className="absolute end-0 top-1/2 h-2 w-2 -translate-y-1/2 translate-x-1/2 rounded-full bg-primary" />
              {dragging !== key && (
                <span className="absolute start-8 top-1/2 z-10 inline-flex h-[18px] -translate-y-1/2 items-center gap-1 rounded-md border border-primary/40 bg-card px-1.5 text-2xs font-semibold text-foreground shadow-sm">
                  <GripVertical
                    className="h-2.5 w-2.5 text-muted-foreground"
                    aria-hidden
                  />
                  {byKey.get(dragging)?.label}
                </span>
              )}
            </div>
          )}
        <div
          className={cn(
            "group flex h-8 items-center gap-1.5 rounded-md px-1 text-sm transition-colors",
            isDragging && "opacity-40",
            isLocked ? "bg-muted/40" : "hover:bg-muted/60",
          )}
          draggable={!isLocked && !query}
          onDragStart={(event) => {
            setDragging(key);
            event.dataTransfer.effectAllowed = "move";
            event.dataTransfer.setData("text/plain", key);
          }}
          onDragEnd={() => {
            setDragging(null);
            setDrop(null);
            onPreviewChange(null);
          }}
          onDragOver={(event) => {
            if (!dragging) return;
            event.preventDefault();
            const box = event.currentTarget.getBoundingClientRect();
            const after = event.clientY > box.top + box.height / 2;
            setDropAt(dragging, { section, index: after ? index + 1 : index });
          }}
          onDrop={(event) => {
            event.preventDefault();
            if (dragging) commitDrop(dragging, { section, index });
          }}
        >
          <span
            className={cn(
              "flex h-3 w-3 shrink-0 items-center justify-center",
              isLocked
                ? "text-transparent"
                : "cursor-grab text-muted-foreground/50",
            )}
            aria-hidden
          >
            <GripVertical className="h-3 w-3" />
          </span>
          <button
            ref={(node) => {
              rowRefs.current[flatIndex] = node;
            }}
            type="button"
            className="flex min-w-0 flex-1 items-center gap-1.5 text-start outline-none focus-visible:ring-1 focus-visible:ring-ring"
            aria-pressed={visible}
            title={column.hint}
            onKeyDown={(event) => handleRowKeyDown(event, flatIndex, key)}
            onClick={() => {
              if (!isLocked) onToggle(key);
            }}
          >
            <span
              className={cn(
                "truncate text-sm",
                visible ? "text-foreground" : "text-muted-foreground",
              )}
            >
              {column.label}
            </span>
            {column.reason && (
              <span className="shrink-0 text-2xs text-muted-foreground">
                {column.reason}
              </span>
            )}
          </button>
          <span
            className={cn(
              "flex h-4 w-4 shrink-0 items-center justify-center",
              visible ? "text-muted-foreground" : "text-muted-foreground/70",
            )}
            aria-hidden
          >
            {isLocked ? (
              <Lock className="h-3.5 w-3.5" />
            ) : visible ? (
              <Eye className="h-3.5 w-3.5" />
            ) : (
              <EyeOff className="h-3.5 w-3.5" />
            )}
          </span>
        </div>
      </div>
    );
  };

  const flatIndexFor = (section: Section, index: number) =>
    section === "shown" ? index : shown.length + index;

  return (
    <div
      className="w-[330px] overflow-hidden rounded-xl border border-border bg-popover text-popover-foreground shadow-xl"
      onKeyDown={(event) => {
        if (event.key === "Escape") onClose();
      }}
    >
      <div className="flex h-9 items-center justify-between px-3">
        <span className="inline-flex items-center gap-1.5 text-2xs text-muted-foreground">
          <i
            className="block h-1.5 w-1.5 rounded-full bg-success"
            aria-hidden
          />
          محفوظ تلقائيًا
        </span>
        <button
          type="button"
          onClick={onClose}
          aria-label="إغلاق"
          className="flex h-5 w-5 items-center justify-center rounded-md text-muted-foreground hover:bg-muted"
        >
          <X className="h-3.5 w-3.5" />
        </button>
      </div>

      <div className="px-3 pb-1.5">
        <div className="flex h-7 items-center gap-1.5 rounded-md bg-muted/60 px-2 text-muted-foreground">
          <Search className="h-3 w-3 shrink-0" aria-hidden />
          <input
            value={query}
            onChange={(event) => setQuery(event.target.value)}
            placeholder="ابحث عن عمود…"
            aria-label="ابحث عن عمود"
            className="h-full w-full bg-transparent text-xs text-foreground outline-none placeholder:text-muted-foreground"
          />
        </div>
      </div>

      <div
        className="max-h-[420px] overflow-y-auto px-2 pb-1"
        onDragOver={(event) => {
          if (dragging) event.preventDefault();
        }}
      >
        <div className="flex h-6 items-center gap-2 px-1 text-2xs font-semibold text-muted-foreground">
          ظاهرة
          <span className="h-2.5 w-px bg-border" aria-hidden />
          <span>{shownCount}</span>
        </div>
        {shown.map((key, index) =>
          row(key, "shown", index, flatIndexFor("shown", index)),
        )}
        {dragging &&
          drop &&
          drop.section === "shown" &&
          drop.index >= shown.length && (
            <div className="relative my-0.5 h-5">
              <span className="absolute inset-x-0 top-1/2 h-0.5 -translate-y-1/2 rounded-full bg-primary" />
            </div>
          )}

        <div className="mt-4 flex h-6 items-center gap-2 px-1 text-2xs font-semibold text-muted-foreground">
          مخفية
          <span className="h-2.5 w-px bg-border" aria-hidden />
          <span>{hiddenCount}</span>
        </div>
        {hidden.map((key, index) =>
          row(key, "hidden", index, flatIndexFor("hidden", index)),
        )}
        {dragging &&
          drop &&
          drop.section === "hidden" &&
          drop.index >= hidden.length && (
            <div className="relative my-0.5 h-5">
              <span className="absolute inset-x-0 top-1/2 h-0.5 -translate-y-1/2 rounded-full bg-primary" />
            </div>
          )}
        {hidden.length === 0 && !dragging && (
          <p className="px-1 py-2 text-2xs text-muted-foreground">
            كل الأعمدة ظاهرة.
          </p>
        )}
      </div>

      {confirmHideAll && (
        <div className="mx-2 mb-1 rounded-lg border border-border bg-muted/40 px-2.5 py-2">
          <p className="text-2xs leading-relaxed text-foreground">
            هيتخفى {orderedKeys.length - lockedKeys.length} أعمدة.
            {lockedKeys.length > 0 &&
              ` ${columns
                .filter((c) => c.locked)
                .map((c) => c.label)
                .join(" و")} أساسيين وهيفضلوا ظاهرين.`}
          </p>
          <div className="mt-1.5 flex items-center gap-1.5">
            <button
              type="button"
              className="h-6 rounded-md bg-primary px-2.5 text-2xs font-semibold text-primary-foreground"
              onClick={hideAll}
            >
              تأكيد
            </button>
            <button
              type="button"
              className="h-6 rounded-md px-2 text-2xs text-muted-foreground hover:bg-muted"
              onClick={() => setConfirmHideAll(false)}
            >
              إلغاء
            </button>
          </div>
        </div>
      )}

      <div className="flex items-center justify-between gap-2 border-t border-border px-3 py-1.5">
        <button
          type="button"
          onClick={() => {
            setConfirmHideAll(false);
            onReset();
          }}
          className="flex flex-col items-start text-start"
        >
          <span className="inline-flex items-center gap-1 text-2xs font-semibold text-muted-foreground hover:text-foreground">
            <RotateCcw className="h-3 w-3" aria-hidden />
            استعادة الافتراضي
          </span>
          <span className="ps-4 text-3xs text-muted-foreground">
            إعدادك أنت، مش الشركة
          </span>
        </button>
        <div className="flex items-center gap-2 text-2xs">
          <button
            type="button"
            onClick={hideAll}
            className="text-primary underline underline-offset-2"
          >
            إخفاء الكل
          </button>
          <button
            type="button"
            onClick={() => {
              setConfirmHideAll(false);
              onSetHidden([]);
            }}
            className="text-primary underline underline-offset-2"
          >
            إظهار الكل
          </button>
        </div>
      </div>

      <div className="flex h-5 items-center justify-center gap-1.5 border-t border-border/60 bg-muted/30 text-3xs text-muted-foreground">
        <b className="font-semibold">Esc</b> يقفل
        <span aria-hidden>·</span>
        <b className="font-semibold">↑↓</b> تنقّل
        <span aria-hidden>·</span>
        <b className="font-semibold">Space</b> يخفي/يظهر
      </div>
    </div>
  );
}
