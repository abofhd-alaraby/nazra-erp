import { memo } from "react";
import { ChevronDown, Filter as FilterIcon } from "@/ui/icons";
import { cn } from "@/lib/utils";
import { tooltips } from "@/lib/uiCopy";

interface Props {
  filteredCount: number;
  /** undefined means the count could not be read — not zero. */
  totalCount?: number;
  hasActiveFilters?: boolean;
  sortLabel?: string;
  onExpand: () => void;
  className?: string;
}

/**
 * شريط رفيع يظهر عند تفعيل وضع التركيز (compact)، يلخّص الحالة ويسمح بإعادة الفتح بنقرة واحدة.
 */
export const CollapsedSummaryBar = memo(function CollapsedSummaryBar({
  filteredCount, totalCount, hasActiveFilters, sortLabel, onExpand, className,
}: Props) {
  // Zero is a number; a dash is an admission. When the stats read failed the
  // count is unknown, and saying "0 عميل" would be a lie the screen can't back.
  const showCount =
    totalCount === undefined
      ? "—"
      : filteredCount !== totalCount
        ? `${filteredCount} من ${totalCount}`
        : `${totalCount} عميل`;

  return (
    <button
      type="button"
      onClick={onExpand}
      className={cn(
        "w-full flex items-center justify-between gap-2 h-9 px-3 rounded-lg",
        "bg-muted/40 border border-border/60 text-xs text-muted-foreground",
        "hover:bg-muted/70 active:scale-[0.99] transition-all",
        className,
      )}
      aria-label={tooltips.showToolbar}
    >
      <div className="flex items-center gap-2 min-w-0">
        {hasActiveFilters && <FilterIcon className="h-3.5 w-3.5 text-primary shrink-0" />}
        <span className="tabular-nums font-medium text-foreground">{showCount}</span>
        {sortLabel && (
          <>
            <span className="opacity-50">•</span>
            <span className="truncate">{sortLabel}</span>
          </>
        )}
      </div>
      <span className="flex items-center gap-1 shrink-0">
        <span className="text-2xs">إظهار الأدوات</span>
        <ChevronDown className="h-3.5 w-3.5" />
      </span>
    </button>
  );
});
