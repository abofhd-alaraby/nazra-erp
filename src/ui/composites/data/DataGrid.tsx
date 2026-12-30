/**
 * DataGrid — ERP-1 (UI-state only).
 *
 * @canonicalState Canonical
 * @adr ADR-0004
 * @since UX-1D · extended ERP-1
 *
 * Invariant C9: this composite handles only sort UI state, selection UI
 * state, density, and row activation. It does NOT fetch data, does NOT
 * paginate, does NOT know server semantics. All state is controlled —
 * callers own the source of truth.
 *
 * ERP-1 additions: cell kinds (amount/date/code/state/actions), four load
 * states, density from three variables, permission-filtered row actions, and
 * a print spec. Colour is never the only signal (C11).
 */
import * as React from "react";
import { Ban, Check, Clock, Pencil, Send, TriangleAlert } from "@/ui/icons";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/ui/primitives/Table";
import { Checkbox } from "@/ui/primitives/Checkbox";
import type {
  ColumnDef,
  CompositeEventHandler,
  DensityMode,
  FinancialGlyph,
  FinancialStateName,
  GridActionSpec,
  GridLoadState,
  GridPermission,
  GridPrintSpec,
  GridUIEvent,
  RowId,
  SelectionState,
  SortDirection,
  SortState,
} from "@/ui/contracts";
import { EmptyState } from "@/ui/composites/state/EmptyState";
import { ErrorState } from "@/ui/composites/state/ErrorState";
import { LoadingState } from "@/ui/composites/state/LoadingState";
import { cn } from "@/lib/utils";
import { formatDate, formatTableAmount } from "@/lib/format";
import { FINANCIAL_STATES, FINANCIAL_TONE_CLASS } from "./financialStates";
import { densityCellStyle, densityRowStyle } from "./density";

export interface DataGridProps<TRow extends Record<string, unknown>> {
  rows: ReadonlyArray<TRow>;
  columns: ReadonlyArray<ColumnDef<TRow>>;
  getRowId: (row: TRow) => RowId;
  sort?: SortState;
  selection?: SelectionState;
  density?: DensityMode;
  ariaLabel: string;
  onEvent?: CompositeEventHandler<GridUIEvent>;
  className?: string;
  /** ERP-3 — four designed states. Defaults to "ready". */
  loadState?: GridLoadState;
  loadingLabel?: string;
  emptyTitle?: string;
  emptyDescription?: string;
  emptyAction?: React.ReactNode;
  errorTitle?: string;
  errorDescription?: string;
  onRetry?: () => void;
  /** ERP-7 — actions are filtered by permission, never by role name. */
  permissions?: ReadonlyArray<GridPermission>;
  /** ERP-5 — how this grid prints. */
  printSpec?: GridPrintSpec;
}

const GLYPHS: Record<
  FinancialGlyph,
  React.ComponentType<{ className?: string }>
> = {
  check: Check,
  clock: Clock,
  alert: TriangleAlert,
  ban: Ban,
  pencil: Pencil,
  send: Send,
};

function nextDirection(prev: SortDirection | undefined): SortDirection {
  return prev === "asc" ? "desc" : "asc";
}

/** Amounts and dates never wrap and never ellipsis (C14). */
const NO_TRUNCATE = "whitespace-nowrap tabular-nums";

function StateChip({ state }: { state: FinancialStateName }) {
  const spec = FINANCIAL_STATES[state];
  if (!spec) return <>{String(state)}</>;
  const Glyph = spec.glyph ? GLYPHS[spec.glyph] : null;
  return (
    <span
      className={cn(
        "inline-flex items-center gap-1 rounded-md px-2 py-0.5 text-xs whitespace-nowrap",
        FINANCIAL_TONE_CLASS[spec.tone].chip,
        spec.urgent && "font-semibold",
      )}
    >
      {Glyph ? <Glyph className="size-3.5 shrink-0" aria-hidden /> : null}
      {spec.label}
    </span>
  );
}

export function DataGrid<TRow extends Record<string, unknown>>({
  rows,
  columns,
  getRowId,
  sort,
  selection,
  density = "comfortable",
  ariaLabel,
  onEvent,
  className,
  loadState = "ready",
  loadingLabel,
  emptyTitle = "لا توجد بيانات",
  emptyDescription,
  emptyAction,
  errorTitle = "تعذر تحميل البيانات",
  errorDescription,
  onRetry,
  permissions,
  printSpec,
}: DataGridProps<TRow>) {
  const selectedSet = React.useMemo(
    () => new Set(selection?.selectedIds ?? []),
    [selection?.selectedIds],
  );
  const selectionMode = selection?.mode ?? "none";

  const allowed = React.useCallback(
    (action: GridActionSpec) =>
      !permissions || permissions.includes(action.permission),
    [permissions],
  );

  const toggleSort = (col: ColumnDef<TRow>) => {
    if (!col.sortable) return;
    const dir =
      sort?.columnId === col.id ? nextDirection(sort.direction) : "asc";
    onEvent?.({
      type: "grid.sort.change",
      payload: { columnId: col.id, direction: dir },
    });
  };

  const toggleRow = (id: RowId) => {
    if (selectionMode === "none") return;
    if (selectionMode === "single") {
      onEvent?.({
        type: "grid.selection.change",
        payload: { selectedIds: selectedSet.has(id) ? [] : [id] },
      });
      return;
    }
    const next = new Set(selectedSet);
    if (next.has(id)) next.delete(id);
    else next.add(id);
    onEvent?.({
      type: "grid.selection.change",
      payload: { selectedIds: Array.from(next) },
    });
  };

  const toggleAll = () => {
    if (selectionMode !== "multi") return;
    const allIds = rows.map(getRowId);
    const allSelected = allIds.every((id) => selectedSet.has(id));
    onEvent?.({
      type: "grid.selection.change",
      payload: { selectedIds: allSelected ? [] : allIds },
    });
  };

  const allSelected =
    selectionMode === "multi" &&
    rows.length > 0 &&
    rows.every((r) => selectedSet.has(getRowId(r)));

  if (loadState === "loading") {
    return (
      <div
        className={cn("w-full rounded-md border", className)}
        data-density={density}
      >
        <LoadingState label={loadingLabel} />
      </div>
    );
  }
  if (loadState === "error") {
    return (
      <div
        className={cn("w-full rounded-md border", className)}
        data-density={density}
      >
        <ErrorState
          title={errorTitle}
          description={errorDescription}
          action={
            onRetry ? (
              <button
                type="button"
                onClick={onRetry}
                className="rounded-md border border-border bg-background px-3 py-1.5 text-sm font-medium hover:bg-muted"
              >
                إعادة المحاولة
              </button>
            ) : undefined
          }
        />
      </div>
    );
  }
  if (loadState === "empty" || rows.length === 0) {
    return (
      <div
        className={cn("w-full rounded-md border", className)}
        data-density={density}
      >
        <EmptyState
          title={emptyTitle}
          description={emptyDescription}
          action={emptyAction}
        />
      </div>
    );
  }

  const renderCell = (
    col: ColumnDef<TRow>,
    row: TRow,
    rowId: RowId,
  ): React.ReactNode => {
    const raw = col.accessor ? (row[col.accessor] as unknown) : undefined;

    switch (col.kind) {
      case "amount":
        return (
          <span dir="ltr" className={NO_TRUNCATE}>
            {formatTableAmount(raw as number | string | null | undefined)}
          </span>
        );
      case "date":
        return (
          <span dir="ltr" className={NO_TRUNCATE}>
            {formatDate(raw as string | Date | null | undefined)}
          </span>
        );
      case "code":
        return (
          <span dir="ltr" className={NO_TRUNCATE}>
            {raw === null || raw === undefined ? "" : String(raw)}
          </span>
        );
      case "state":
        return <StateChip state={raw as FinancialStateName} />;
      case "actions": {
        const actions = (col.actions ?? []).filter(allowed);
        if (actions.length === 0) return null;
        return (
          <span className="inline-flex items-center gap-1 whitespace-nowrap">
            {actions.map((action) => (
              <button
                key={action.id}
                type="button"
                onClick={() =>
                  onEvent?.({
                    type: "grid.row.action",
                    payload: { rowId, actionId: action.id },
                  })
                }
                className={cn(
                  "rounded px-2 py-0.5 text-xs font-medium hover:underline",
                  action.destructive ? "text-destructive-text" : "text-primary",
                )}
              >
                {action.label}
              </button>
            ))}
          </span>
        );
      }
      default:
        return col.render
          ? (col.render(row) as React.ReactNode)
          : ((raw ?? null) as React.ReactNode);
    }
  };

  const totalsColumns = columns.filter((c) => c.kind === "amount");

  return (
    <div
      data-density={density}
      data-print-repeat-header={printSpec?.repeatHeader ? "true" : undefined}
      className={cn(
        "w-full overflow-auto rounded-md border print:overflow-visible",
        className,
      )}
    >
      <Table aria-label={ariaLabel}>
        <TableHeader>
          <TableRow style={densityRowStyle(density)}>
            {selectionMode === "multi" ? (
              <TableHead className="w-10">
                <Checkbox
                  aria-label="Select all rows"
                  checked={allSelected}
                  onCheckedChange={toggleAll}
                />
              </TableHead>
            ) : null}
            {columns.map((col) => {
              const isSorted = sort?.columnId === col.id;
              const ariaSort = isSorted
                ? sort?.direction === "asc"
                  ? "ascending"
                  : "descending"
                : "none";
              return (
                <TableHead
                  key={col.id}
                  aria-sort={col.sortable ? ariaSort : undefined}
                  style={{ width: col.width, ...densityCellStyle(density) }}
                  className={cn(
                    "text-start align-middle",
                    col.align === "end" && "text-end",
                    col.align === "center" && "text-center",
                  )}
                >
                  {col.sortable ? (
                    <button
                      type="button"
                      className="inline-flex items-center gap-1 font-medium hover:underline focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"
                      onClick={() => toggleSort(col)}
                    >
                      {col.header}
                      {isSorted ? (
                        <span aria-hidden>
                          {sort?.direction === "asc" ? "▲" : "▼"}
                        </span>
                      ) : null}
                    </button>
                  ) : (
                    col.header
                  )}
                </TableHead>
              );
            })}
          </TableRow>
        </TableHeader>
        <TableBody>
          {rows.map((row) => {
            const id = getRowId(row);
            const isSelected = selectedSet.has(id);
            return (
              <TableRow
                key={id}
                data-state={isSelected ? "selected" : undefined}
                style={densityRowStyle(density)}
                className="break-inside-avoid"
                onDoubleClick={() =>
                  onEvent?.({
                    type: "grid.row.activate",
                    payload: { rowId: id },
                  })
                }
              >
                {selectionMode === "multi" ? (
                  <TableCell className="w-10">
                    <Checkbox
                      aria-label={`Select row ${id}`}
                      checked={isSelected}
                      onCheckedChange={() => toggleRow(id)}
                    />
                  </TableCell>
                ) : null}
                {columns.map((col) => (
                  <TableCell
                    key={col.id}
                    style={densityCellStyle(density)}
                    className={cn(
                      "align-middle",
                      (col.kind === "amount" ||
                        col.kind === "date" ||
                        col.kind === "code") &&
                        NO_TRUNCATE,
                      col.align === "end" && "text-end",
                      col.align === "center" && "text-center",
                    )}
                  >
                    {renderCell(col, row, id)}
                  </TableCell>
                ))}
              </TableRow>
            );
          })}
        </TableBody>
        {printSpec?.showTotals && totalsColumns.length > 0 ? (
          <TableFooterRow
            columns={columns}
            selectionMode={selectionMode}
            density={density}
            rows={rows}
            totalsColumns={totalsColumns}
          />
        ) : null}
      </Table>
    </div>
  );
}

function TableFooterRow<TRow extends Record<string, unknown>>({
  columns,
  selectionMode,
  density,
  rows,
  totalsColumns,
}: {
  columns: ReadonlyArray<ColumnDef<TRow>>;
  selectionMode: SelectionState["mode"];
  density: DensityMode;
  rows: ReadonlyArray<TRow>;
  totalsColumns: ReadonlyArray<ColumnDef<TRow>>;
}) {
  const sum = (col: ColumnDef<TRow>) => {
    const total = rows.reduce((acc, row) => {
      const value = col.accessor ? Number(row[col.accessor]) : 0;
      return acc + (Number.isFinite(value) ? value : 0);
    }, 0);
    return formatTableAmount(total);
  };

  return (
    <tfoot>
      <TableRow
        style={densityRowStyle(density)}
        className="border-t bg-muted/50 font-semibold"
      >
        {selectionMode === "multi" ? <TableCell className="w-10" /> : null}
        {columns.map((col, index) => (
          <TableCell
            key={col.id}
            style={densityCellStyle(density)}
            className={cn(
              "align-middle",
              col.kind === "amount" && NO_TRUNCATE,
              col.align === "end" && "text-end",
              col.align === "center" && "text-center",
            )}
          >
            {index === 0 ? (
              "الإجمالي"
            ) : totalsColumns.includes(col) ? (
              <span dir="ltr">{sum(col)}</span>
            ) : null}
          </TableCell>
        ))}
      </TableRow>
    </tfoot>
  );
}
