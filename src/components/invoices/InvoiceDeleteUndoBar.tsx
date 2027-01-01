/**
 * Undo bar for the invoices list (suggestion 12).
 *
 * The row leaves the table the moment delete is asked for, but nothing is
 * written until the window runs out: this bar owns that window. Undo puts the
 * row back and cancels the write; the bar disappearing without a click means
 * the caller has committed the delete.
 *
 * The delete guard (an invoice with linked payments) runs before the window
 * opens, so an invoice that may not be deleted never gets here.
 */
import { Trash2, Undo2 } from "@/ui/icons";
import { Button } from "@/components/ui/button";

interface InvoiceDeleteUndoBarProps {
  /** Invoice number of the row waiting to be deleted. */
  label: string;
  /** Whole seconds left in the window, for the visible countdown. */
  secondsLeft: number;
  /** Window length in seconds, used to size the progress line. */
  windowSeconds: number;
  onUndo: () => void;
}

export function InvoiceDeleteUndoBar({
  label,
  secondsLeft,
  windowSeconds,
  onUndo,
}: InvoiceDeleteUndoBarProps) {
  const progress =
    windowSeconds > 0
      ? Math.max(0, Math.min(1, secondsLeft / windowSeconds))
      : 0;

  return (
    <div
      className="sticky bottom-4 z-40 mx-auto w-full max-w-xl animate-fade-in overflow-hidden rounded-lg border border-warning/40 bg-card shadow-lg"
      role="status"
      aria-live="polite"
    >
      <div className="flex flex-wrap items-center justify-between gap-3 px-3 py-2">
        <div className="flex min-w-0 items-center gap-2 text-sm">
          <Trash2 className="h-4 w-4 shrink-0 text-warning-text" aria-hidden />
          <span className="truncate">
            حذف الفاتورة{" "}
            <strong className="font-bold" dir="ltr">
              {label}
            </strong>{" "}
            خلال <span className="font-bold tabular-nums">{secondsLeft}</span>{" "}
            ثانية
          </span>
        </div>
        <Button
          type="button"
          size="sm"
          variant="outline"
          className="h-8 gap-1.5"
          onClick={onUndo}
        >
          <Undo2 className="h-3.5 w-3.5" aria-hidden />
          تراجع
        </Button>
      </div>
      <div className="h-1 w-full bg-warning/15" aria-hidden>
        <div
          className="h-full bg-warning transition-[width] duration-200 ease-linear"
          style={{ width: `${progress * 100}%` }}
        />
      </div>
    </div>
  );
}
