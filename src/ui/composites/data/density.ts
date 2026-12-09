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
  compact: { rowHeightPx: 32, cellPaddingPx: 8, fontSizePx: 13, lineHeightPx: 18 },
  // `medium` exists in the `DensityMode` type from UX-1D. It is kept here so the
  // type stays satisfied, but the contract offers only compact and comfortable.
  medium: { rowHeightPx: 38, cellPaddingPx: 12, fontSizePx: 13, lineHeightPx: 19 },
  comfortable: { rowHeightPx: 44, cellPaddingPx: 16, fontSizePx: 14, lineHeightPx: 20 },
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
  return { paddingInline: spec.cellPaddingPx, paddingBlock: Math.round(spec.cellPaddingPx / 2) };
}
