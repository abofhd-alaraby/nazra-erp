/**
 * Grid density — three variables, two modes (ERP-4).
 *
 * Density moves three things together: row height, cell padding, and the
 * text/line-height pair. Font size alone is never the lever.
 *
 * Current state of the app (measured from `components/ui/table.tsx`):
 *   header row `h-12` = 48px · cell padding `p-4` = 16px · text `text-sm` = 14px
 * and `composites/data/DataGrid.tsx` only ever changed padding
 * (`density === "compact" && "py-1.5"`), i.e. one variable out of three.
 *
 * The numbers below are a PROPOSAL. They are not measured yet: they get
 * locked after the invoices screen is built and measured (phase م2), and the
 * locked values replace these in the same single place.
 */
import type { CSSProperties } from "react";
import type { DensitySpec, DensityMode } from "@/ui/contracts";

export const DENSITY_SPECS: Readonly<Record<DensityMode, DensitySpec>> = {
  // Two modes only (design-system plan, item 3). Font size is identical in
  // both: density moves spacing, never the text the user reads.
  compact: {
    rowHeightPx: 34,
    cellPaddingPx: 8,
    fontSizePx: 13,
    lineHeightPx: 19,
  },
  // `medium` is kept as an alias of `comfortable` so stored preferences from
  // the three-mode era still resolve, and the type stays satisfied.
  medium: {
    rowHeightPx: 44,
    cellPaddingPx: 12,
    fontSizePx: 13,
    lineHeightPx: 19,
  },
  comfortable: {
    rowHeightPx: 44,
    cellPaddingPx: 12,
    fontSizePx: 13,
    lineHeightPx: 19,
  },
};

/**
 * Vertical cell padding, on the 4/8/12/16 spacing scale.
 *
 * It used to be `cellPaddingPx / 2`, which produced 6px for medium — a value
 * that belongs to no scale and made the body cells taller than the header by
 * an amount nobody could name. Every cell (header, body, checkbox, actions)
 * now takes this same pair, so one row is one height.
 */
export const CELL_PADDING_BLOCK_PX: Readonly<Record<DensityMode, number>> = {
  compact: 4,
  medium: 8,
  comfortable: 8,
};

/** Header row height per mode. Every value is a step on the same 4px scale. */
export const HEADER_ROW_HEIGHT_PX: Readonly<Record<DensityMode, number>> = {
  compact: 40,
  medium: 48,
  comfortable: 48,
};

/** Row-control height (the تحصيل button, the ⋮ trigger, the checkbox). */
export const ROW_CONTROL_HEIGHT_PX: Readonly<Record<DensityMode, number>> = {
  compact: 24,
  medium: 28,
  comfortable: 28,
};

/** Inline style for a row: the three variables, nothing else. */
export function densityRowStyle(mode: DensityMode): CSSProperties {
  const spec = DENSITY_SPECS[mode];
  return {
    height: spec.rowHeightPx,
    fontSize: spec.fontSizePx,
    lineHeight: `${spec.lineHeightPx}px`,
  };
}

/** Inline style for a cell: horizontal padding follows the same variable. */
export function densityCellStyle(mode: DensityMode): CSSProperties {
  const spec = DENSITY_SPECS[mode];
  return {
    paddingInline: spec.cellPaddingPx,
    paddingBlock: CELL_PADDING_BLOCK_PX[mode],
  };
}

/** Header row: same height for the whole row, so the columns line up. */
export function densityHeaderRowStyle(mode: DensityMode): CSSProperties {
  return { height: HEADER_ROW_HEIGHT_PX[mode] };
}

/**
 * The cell padding as CSS custom properties, set once on the `<table>`.
 *
 * Cells that are not built by the screen (the checkbox cell, the actions cell,
 * the header cells) used to keep the primitive's own `p-4`, which made one row
 * 60px tall while its neighbours were 38px. Publishing the pair here lets one
 * rule apply to every cell.
 */
export function densityTableVars(mode: DensityMode): CSSProperties {
  const spec = DENSITY_SPECS[mode];
  return {
    "--cell-px": `${spec.cellPaddingPx}px`,
    "--cell-py": `${CELL_PADDING_BLOCK_PX[mode]}px`,
  } as CSSProperties;
}
