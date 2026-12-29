/**
 * Financial document states — single source (ERP-1).
 *
 * One line to change a mapping. The grid and every badge read from here, so a
 * decision like "overdue is red" is made once and not in 40 screens.
 *
 * Owner decision, 2026-12-09:
 *   red    → cancelled · rejected · overdue
 *   yellow → partial · unpaid · pending
 *   green  → paid · approved · accepted
 *   gray   → draft · sent · escalated
 *
 * Colour is never the only signal (Invariant C11): every state renders its
 * Arabic label, and urgent states also render a glyph.
 *
 * Labels come from the labels already used in the app. Where two screens
 * disagree, the canonical one is kept here and the conflict is recorded in
 * `contracts/DataGridContract.md` (§2.3):
 *   pending: "معلق" (some screens say "قيد الانتظار")
 *   paid:    "مدفوع" (logistics uses the feminine "مدفوعة" for invoices)
 */
import type {
  FinancialGlyph,
  FinancialStateName,
  FinancialTone,
} from "@/ui/contracts";

export interface FinancialStateSpec {
  /** Arabic label shown in the cell. */
  readonly label: string;
  /** Colour role — never a colour value. */
  readonly tone: FinancialTone;
  /** Glyph drawn before the label. Urgent states must have one. */
  readonly glyph?: FinancialGlyph;
  /** Money is at stake and the user must act: gets the glyph and bold weight. */
  readonly urgent?: boolean;
}

export const FINANCIAL_STATES: Readonly<
  Record<FinancialStateName, FinancialStateSpec>
> = {
  // green
  paid: { label: "مدفوع", tone: "success", glyph: "check" },
  approved: { label: "معتمد", tone: "success", glyph: "check" },
  accepted: { label: "مقبول", tone: "success", glyph: "check" },

  // yellow
  partial: { label: "جزئي", tone: "warning", glyph: "clock", urgent: true },
  unpaid: { label: "غير مدفوع", tone: "warning", glyph: "clock", urgent: true },
  pending: { label: "معلق", tone: "warning", glyph: "clock" },

  // red
  overdue: {
    label: "متأخر",
    tone: "destructive",
    glyph: "alert",
    urgent: true,
  },
  rejected: { label: "مرفوض", tone: "destructive", glyph: "ban", urgent: true },
  cancelled: { label: "ملغي", tone: "destructive", glyph: "ban" },

  // gray
  draft: { label: "مسودة", tone: "neutral", glyph: "pencil" },
  sent: { label: "مُرسل", tone: "neutral", glyph: "send" },
  escalated: { label: "مصعّدة", tone: "neutral" },
};

/**
 * Tone → classes. Every class here is token-backed; no literal colours.
 * Text ratios for these tokens are measured in `contracts/DataGridContract.md`
 * §2.2 (light 6.70–8.55, dark 6.53–9.41 against the card).
 */
export const FINANCIAL_TONE_CLASS: Readonly<
  Record<FinancialTone, { readonly chip: string; readonly text: string }>
> = {
  success: {
    chip: "bg-success/15 text-success-text border border-success/30",
    text: "text-success-text",
  },
  warning: {
    chip: "bg-warning/15 text-warning-text border border-warning/30",
    text: "text-warning-text",
  },
  destructive: {
    chip: "bg-destructive/15 text-destructive-text border border-destructive/30",
    text: "text-destructive-text",
  },
  neutral: {
    // muted-foreground on --muted measures 4.30:1 in light (below 4.5), so the
    // chip uses --foreground on --muted: 16.31 light / 12.86 dark / 18.38 hc.
    chip: "bg-muted text-foreground border border-border",
    text: "text-muted-foreground",
  },
};

/**
 * Per-screen label exceptions.
 *
 * The exception belongs to the SCREEN, not to the state: a document type may
 * need a grammatically different form ("مدفوعة" for فاتورة). Screens opt in
 * here by id, so the canonical label in FINANCIAL_STATES never changes.
 */
export const FINANCIAL_STATE_SCREEN_OVERRIDES: Readonly<
  Record<string, Partial<Record<FinancialStateName, string>>>
> = {
  logistics: { paid: "مدفوعة", cancelled: "ملغاة" },
  // The invoices screen shows an approval status, where `pending` means
  // "awaiting approval", not "unpaid".
  "invoices.approval": {
    pending: "في انتظار الموافقة",
    approved: "معتمدة",
    rejected: "مرفوضة",
  },
};

export function financialStateSpec(
  state: FinancialStateName,
): FinancialStateSpec {
  return FINANCIAL_STATES[state];
}

/** Label for a state, with an optional screen override. */
export function financialStateLabel(
  state: FinancialStateName,
  screenId?: string,
): string {
  const override = screenId
    ? FINANCIAL_STATE_SCREEN_OVERRIDES[screenId]?.[state]
    : undefined;
  return override ?? FINANCIAL_STATES[state].label;
}
