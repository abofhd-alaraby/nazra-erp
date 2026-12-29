import { Loader2 } from "@/ui/icons";
import { Button } from "@/components/ui/button";

import { formatNumber } from "@/lib/format";
interface Props {
  shown: number;
  total?: number;
  hasMore: boolean;
  loading?: boolean;
  onLoadMore: () => void;
}

/** Shared "load more" footer (decision 336: continuous loading instead of page numbers). */
export function LoadMoreFooter({
  shown,
  total,
  hasMore,
  loading,
  onLoadMore,
}: Props) {
  return (
    <div className="flex flex-col items-center gap-2 py-4 text-sm text-muted-foreground">
      <span className="tabular-nums">
        {total !== undefined
          ? `عرض ${formatNumber(shown)} من ${formatNumber(total)}`
          : `عرض ${formatNumber(shown)}`}
      </span>
      {hasMore && (
        <Button
          type="button"
          variant="outline"
          className="min-h-11"
          disabled={loading}
          onClick={onLoadMore}
        >
          {loading && <Loader2 className="ms-2 h-4 w-4 animate-spin" />}
          تحميل المزيد
        </Button>
      )}
    </div>
  );
}
