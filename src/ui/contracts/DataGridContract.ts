/**
 * DataGrid contract — UX-1D.
 *
 * @canonicalState Canonical
 * @adr ADR-0004
 * @since UX-1D
 *
 * Invariant C9: DataGrid handles UI state only — sort UI state, selection UI
 * state, density, column visibility. It does NOT decide pagination strategy,
 * does NOT know about server semantics, and does NOT fetch data.
 *
 * Compile-time only (Invariant C8). No runtime, no React, no fetch types.
 */
import type { CompositeEvent, EventPayload } from "./CompositeEvent";

export type RowId = string;

export type SortDirection = "asc" | "desc";

export interface SortState {
  readonly columnId: string;
  readonly direction: SortDirection;
}

export interface SelectionState {
  readonly mode: "none" | "single" | "multi";
  readonly selectedIds: ReadonlyArray<RowId>;
}

export type DensityMode = "comfortable" | "medium" | "compact";

/** Filter vocabulary exposed by the UI. Query adapters own its translation. */
export type GridFilterKind = "options" | "text" | "date" | "number";

/**
 * Presentation/interaction metadata only. Database column names and business
 * predicates are deliberately excluded and stay in the application layer.
 */
export interface GridColumnInteractionSpec {
  readonly id: string;
  readonly label: string;
  readonly sortable?: boolean;
  readonly filterable?: boolean;
  readonly filterKind?: GridFilterKind;
  readonly resizable?: boolean;
  readonly hideable?: boolean;
  readonly minWidth?: number;
  readonly maxWidth?: number;
  readonly derived?: boolean;
}

/** Per-user, per-screen presentation state. It must never invalidate data. */
export interface GridPresentationState {
  readonly version: number;
  readonly widths: Readonly<Record<string, number>>;
  readonly hidden: ReadonlyArray<string>;
  readonly order: ReadonlyArray<string>;
  readonly density: DensityMode;
  readonly bodyHeight: number;
}

/**
 * Column definition — presentation-only.
 *
 * `accessor` is a plain string key into the row record. `render` is an
 * optional cell renderer. No async, no validators, no formatters tied to
 * domain types.
 */
export interface ColumnDef<TRow extends Record<string, unknown>> {
  readonly id: string;
  readonly header: string;
  readonly accessor?: keyof TRow & string;
  readonly sortable?: boolean;
  readonly align?: "start" | "center" | "end";
  readonly width?: number | string;
  readonly render?: (row: TRow) => unknown;
  /** ERP-1 — decides the number/alignment/overflow rules for this column. */
  readonly kind?: GridCellKind;
  /** Only for `kind: "actions"` — filtered by permission before rendering. */
  readonly actions?: ReadonlyArray<GridActionSpec>;
}

/* ──────────────────────────────────────────────────────────────────────────
 * Grid UI events — every variant flows through the CompositeEvent envelope.
 * ────────────────────────────────────────────────────────────────────────── */

export interface GridSortChangePayload extends EventPayload {
  readonly columnId: string;
  readonly direction: SortDirection;
}

export interface GridSelectionChangePayload extends EventPayload {
  readonly selectedIds: ReadonlyArray<RowId>;
}

export interface GridRowActivatePayload extends EventPayload {
  readonly rowId: RowId;
}

export interface GridDensityChangePayload extends EventPayload {
  readonly density: DensityMode;
}

export interface GridPageChangePayload extends EventPayload {
  readonly page: number;
}

export interface GridRowActionPayload extends EventPayload {
  readonly rowId: RowId;
  readonly actionId: string;
}

export type GridUIEvent =
  | CompositeEvent<"grid.sort.change", GridSortChangePayload>
  | CompositeEvent<"grid.selection.change", GridSelectionChangePayload>
  | CompositeEvent<"grid.row.activate", GridRowActivatePayload>
  | CompositeEvent<"grid.density.change", GridDensityChangePayload>
  | CompositeEvent<"grid.page.change", GridPageChangePayload>
  | CompositeEvent<"grid.row.action", GridRowActionPayload>;

/* ──────────────────────────────────────────────────────────────────────────
 * Financial document states (ERP-1)
 *
 * The grid does not decide what a document state means; it renders the label
 * and the tone the application gives it. Tone is a colour ROLE, never a
 * colour value, so the mapping can be re-pointed in one place
 * (`composites/data/financialStates.ts`) without touching any screen.
 *
 * Invariant C11: a financial state is always rendered as text + tone, and
 * urgent states also carry an icon. Colour alone is never the signal.
 * ────────────────────────────────────────────────────────────────────────── */

export type FinancialStateName =
  | "paid"
  | "approved"
  | "accepted"
  | "partial"
  | "unpaid"
  | "pending"
  | "overdue"
  | "rejected"
  | "cancelled"
  | "draft"
  | "sent"
  | "escalated";

/** Colour role. Maps to `--success-text` / `--warning-text` / `--destructive-text` / muted. */
export type FinancialTone = "success" | "warning" | "destructive" | "neutral";

/** Optional glyph the renderer draws next to the label. */
export type FinancialGlyph = "check" | "clock" | "alert" | "ban" | "pencil" | "send";

/* ──────────────────────────────────────────────────────────────────────────
 * Cells — the kind decides the number/alignment/overflow rules (ERP-2)
 * ────────────────────────────────────────────────────────────────────────── */

export type GridCellKind =
  /** free text, may wrap, may ellipsis */
  | "text"
  /** money: shared formatter, tabular figures, never truncated */
  | "amount"
  /** date: shared formatter, never truncated */
  | "date"
  /** identifier/code: Latin digits, monospace-ish, never wrapped */
  | "code"
  /** financial state: label + tone (+ glyph) */
  | "state"
  /** row actions, permission-filtered */
  | "actions";

/* ──────────────────────────────────────────────────────────────────────────
 * Permissions — actions are filtered by permission, never by role name
 * ────────────────────────────────────────────────────────────────────────── */

export type GridPermission =
  | "view"
  | "create"
  | "edit"
  | "delete"
  | "approve"
  | "export"
  | "print";

export interface GridActionSpec {
  readonly id: string;
  readonly label: string;
  readonly permission: GridPermission;
  /** Destructive actions are separated and need confirmation. */
  readonly destructive?: boolean;
}

/* ──────────────────────────────────────────────────────────────────────────
 * Load states — four, all designed (ERP-3)
 * ────────────────────────────────────────────────────────────────────────── */

export type GridLoadState = "loading" | "ready" | "empty" | "error";

/* ──────────────────────────────────────────────────────────────────────────
 * Density — three variables, two modes (ERP-4)
 *
 * Font size is NOT the lever for density. Row height, cell padding and the
 * text/line-height pair move together.
 * ────────────────────────────────────────────────────────────────────────── */

export interface DensitySpec {
  readonly rowHeightPx: number;
  readonly cellPaddingPx: number;
  readonly fontSizePx: number;
  readonly lineHeightPx: number;
}

/* ──────────────────────────────────────────────────────────────────────────
 * Print — the grid prints as a document, not as a screenshot (ERP-5)
 * ────────────────────────────────────────────────────────────────────────── */

export interface GridPrintSpec {
  /** Repeat the header row on every printed page. */
  readonly repeatHeader: boolean;
  /** Never split a row across pages. */
  readonly avoidRowSplit: boolean;
  /** Totals row pinned to the end of the printed table. */
  readonly showTotals: boolean;
  /** Columns hidden on screen but required on paper (or the reverse). */
  readonly printOnlyColumnIds?: ReadonlyArray<string>;
  readonly screenOnlyColumnIds?: ReadonlyArray<string>;
}

/* ──────────────────────────────────────────────────────────────────────────
 * Numbers — policy by data type, not one rule for everything (ERP-6)
 * ────────────────────────────────────────────────────────────────────────── */

export type GridNumberPolicy =
  /** money and quantities used in arithmetic: shared formatter, Latin digits */
  | "formatted"
  /** codes and document numbers: Latin digits, no grouping, no reformatting */
  | "literal-code"
  /** text the user typed: shown exactly as typed, never reformatted */
  | "as-typed";
