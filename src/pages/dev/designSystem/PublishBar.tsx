/**
 * The one publish control for the whole editor.
 *
 * It sits under every section, never inside one: the sections are the approved
 * drawings and carry no buttons of their own. The bar says what state the
 * company look is in and holds the only two actions — save the draft, publish
 * it. When the database cannot store the draft the bar says so and both actions
 * stay out of reach, because a control that looks like it saved is worse than
 * no control.
 */
import type { AppearanceState } from "./appearanceStore";

export function PublishBar({
  state,
  dirty,
  busy,
  publishedVersion,
  onSaveDraft,
  onPublish,
}: {
  state: AppearanceState;
  dirty: boolean;
  busy: boolean;
  publishedVersion: number | null;
  onSaveDraft: () => void;
  onPublish: () => void;
}) {
  const ready = state.kind === "ready";
  const hasDraft = state.kind === "ready" && (state.hasDraft || dirty);

  const status = (() => {
    if (state.kind === "loading") return "بنتحقق من آخر حفظ…";
    if (state.kind === "unavailable") return state.reason;
    if (state.kind === "error") return state.message;
    if (publishedVersion !== null) return `اتنشر — النسخة ${publishedVersion}.`;
    if (state.hasDraft || dirty) return "فيه تعديلات لسه ما اتنشرتش.";
    return "كل حاجة منشورة — مفيش تعديلات.";
  })();

  return (
    <div className="mt-2 flex items-center justify-between gap-3 rounded-lg border border-border bg-card px-3 py-2 shadow-sm">
      <p className="min-w-0 truncate text-xs font-semibold text-muted-foreground-strong">{status}</p>
      <div className="flex shrink-0 items-center gap-2">
        <button
          type="button"
          onClick={onSaveDraft}
          disabled={!ready || !dirty || busy}
          className="h-8 rounded-md border border-border px-3 text-xs font-bold text-foreground disabled:opacity-50"
        >
          حفظ مسودة
        </button>
        <button
          type="button"
          onClick={onPublish}
          disabled={!ready || !hasDraft || busy}
          className="h-8 rounded-md bg-primary px-3 text-xs font-bold text-primary-foreground disabled:opacity-50"
        >
          نشر
        </button>
      </div>
    </div>
  );
}
