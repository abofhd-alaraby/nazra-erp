import { History, X } from "lucide-react";

export interface WorkspaceRestoreStripProps {
  count: number;
  onDismiss: () => void;
  onStartFresh: () => void;
}

/**
 * One thin line above the tabs bar after a restore (unified tabs plan, phase 2).
 *
 * It answers the question the restored tabs raise — where did these come from? —
 * and gives the way out. It is dismissible, it never blocks the screen, and it
 * shows once per session.
 */
export function WorkspaceRestoreStrip({
  count,
  onDismiss,
  onStartFresh,
}: WorkspaceRestoreStripProps) {
  if (count <= 0) return null;
  return (
    <div className="flex h-8 items-center gap-2 border-b bg-primary/5 px-3 text-[11px] text-foreground">
      <History
        className="h-3.5 w-3.5 shrink-0 text-primary"
        aria-hidden="true"
      />
      <span>
        رجّعنالك <span className="font-bold tabular-nums">{count}</span> تابات من
        آخر جلسة
      </span>
      <button
        type="button"
        onClick={onStartFresh}
        className="rounded border border-border bg-background px-2 py-0.5 font-bold text-foreground hover:bg-muted"
      >
        ابدأ من جديد
      </button>
      <button
        type="button"
        aria-label="إخفاء التنبيه"
        onClick={onDismiss}
        className="ms-auto rounded p-0.5 text-muted-foreground hover:bg-muted hover:text-foreground"
      >
        <X className="h-3 w-3" />
      </button>
    </div>
  );
}
