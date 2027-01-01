/**
 * Surface tones — the non-state half of the colour contract.
 *
 * Row states come from `financialStates`. Everything else that tints a
 * surface (KPI pills, selection badges, counters) picks one of these five
 * tones, so a page never writes a colour class by hand. Tokens only: no hex,
 * no rgb, no arbitrary values.
 */

export type SurfaceTone =
  "primary" | "success" | "warning" | "destructive" | "violet" | "neutral";

export const SURFACE_TONE_CLASS: Readonly<
  Record<
    SurfaceTone,
    { readonly soft: string; readonly badge: string; readonly text: string }
  >
> = {
  primary: {
    // Measured: --primary text on --primary/10 over --card is 4.39 light /
    // 3.96 dark, so this tone carries icons and borders, not body text. For
    // text on a tinted surface use a state tone (7.62 to 8.68 measured).
    soft: "bg-primary/10 text-primary-text",
    badge: "bg-primary/10 text-primary-text border-primary/30",
    text: "text-primary",
  },
  success: {
    soft: "bg-success/10 text-success-text",
    badge: "bg-success/10 text-success-text border-success/30",
    text: "text-success-text",
  },
  warning: {
    soft: "bg-warning/10 text-warning-text",
    badge: "bg-warning/10 text-warning-text border-warning/30",
    text: "text-warning-text",
  },
  destructive: {
    soft: "bg-destructive/10 text-destructive-text",
    badge: "bg-destructive/10 text-destructive-text border-destructive/30",
    text: "text-destructive-text",
  },
  violet: {
    // Measured: --violet-text on --violet/10 over --card is 7.38 light /
    // 6.46 dark, so it carries text (the platinum membership pill).
    soft: "bg-violet/10 text-violet-text",
    badge: "bg-violet/10 text-violet-text border-violet/30",
    text: "text-violet-text",
  },
  neutral: {
    // `--muted-foreground` on `--muted` measures 4.30:1 in light, below the
    // 4.5 body-text floor, so neutral surfaces carry `--foreground` instead:
    // 16.31 light / 12.86 dark / 18.38 high-contrast.
    soft: "bg-muted text-foreground",
    badge: "bg-muted text-foreground border-border",
    text: "text-muted-foreground",
  },
};

/** Bulk-selection state is not a financial state; it only borrows a tone. */
export const SELECTION_TONE: Readonly<
  Record<"all" | "partial" | "none", SurfaceTone>
> = {
  all: "success",
  partial: "warning",
  none: "neutral",
};
