import { CURRENCY_SUFFIX, formatDate, formatMoney, formatNumber } from '@/lib/format';
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { useMoneyVisibility } from '@/hooks/useMoneyVisibility';

import { useNavigate } from "@/lib/router-compat";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import { Checkbox } from "@/components/ui/checkbox";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { Plus, Search, Receipt, Printer, Eye, CreditCard, CheckCircle, XCircle, Clock, Send, FileText, X, Loader2, ChevronDown, Keyboard, Ban, Pencil, TriangleAlert, Check } from "lucide-react";
import InvoiceFormDialog from "@/components/invoices/InvoiceFormDialog";
import PaymentFormDialog from "@/components/payments/PaymentFormDialog";
import { InvoicePrintView } from "@/components/print/InvoicePrintView";
import { BulkPrintConfirmDialog } from "@/components/invoices/BulkPrintConfirmDialog";
import { ExportWithTemplateButton } from "@/components/export/ExportWithTemplateButton";
import { DataTableHeader } from "@/components/ui/data-table-header";
import { ColumnFilterHeader, type ColumnFilterKind, type FilterOption } from "@/components/ui/column-filter";
import { ActiveFiltersBar } from "@/components/table/ActiveFiltersBar";
import { TableViewOptions } from "@/components/table/TableViewOptions";
import { DataTableToolbar } from "@/components/table/DataTableToolbar";
import { useTableLayout } from "@/hooks/useTableLayout";
import { DataTableActions } from "@/components/ui/data-table-actions";
import { EntityLink } from "@/components/shared/EntityLink";
import { useIsMobile } from "@/hooks/use-mobile";
import { EmptyState } from "@/components/shared/EmptyState";
import { Amount } from "@/components/shared/amount/Amount";
import { TableSkeleton } from "@/components/ui/table-skeleton";
import { ServerPagination } from "@/components/shared/ServerPagination";
import { Tooltip, TooltipContent, TooltipTrigger } from "@/components/ui/tooltip";
import { useInvoicesList, type InvoiceWithCustomer } from "@/hooks/invoices/useInvoicesList";
import { useAuth } from "@/hooks/useAuth";
import { usePermissions } from "@/hooks/usePermissions";
import { useListShortcuts, isRowActivationTarget } from "@/hooks/useListShortcuts";
import { ShortcutsHelp } from "@/components/shared/ShortcutsHelp";
import { HighlightText } from "@/components/shared/HighlightText";
import { InvoiceQuickView } from "@/components/invoices/InvoiceQuickView";
import type { Database } from "@/integrations/supabase/types";
import type { FinancialGlyph, FinancialStateName } from "@/ui/contracts";
import {
  FINANCIAL_STATES,
  FINANCIAL_TONE_CLASS,
  SELECTION_TONE,
  SURFACE_TONE_CLASS,
  densityCellStyle,
  densityRowStyle,
  financialStateLabel,
  type SurfaceTone,
} from "@/ui/composites";

// Legacy standalone key from the ungated M1 execution; cleaned up on mount so
// presentation preferences live only in the approved table-layout contract.
const LEGACY_SUMMARY_KEY = 'invoices:summary-strip';

const SHORTCUTS = [
  { keys: '/', description: 'الانتقال إلى حقل البحث' },
  { keys: 'N', description: 'فاتورة جديدة' },
  { keys: 'R', description: 'تحديث القائمة' },
  { keys: 'Esc', description: 'إغلاق النظرة السريعة أو إلغاء التحديد' },
  { keys: '؟ / ?', description: 'عرض هذه القائمة' },
];

type Invoice = Database['public']['Tables']['invoices']['Row'];

/**
 * Status vocabulary of this screen -> the shared financial state contract.
 * `pending` means different things in the two columns, so the mapping lives
 * here (application layer), and the label exception is attached to the screen.
 */
const PAYMENT_STATE: Record<string, FinancialStateName> = {
  pending: "unpaid",
  partial: "partial",
  paid: "paid",
};
const APPROVAL_STATE: Record<string, FinancialStateName> = {
  draft: "draft",
  pending: "pending",
  approved: "approved",
  rejected: "rejected",
};
const INVOICE_APPROVAL_SCREEN = "invoices.approval";

const STATE_GLYPHS: Record<FinancialGlyph, React.ComponentType<{ className?: string }>> = {
  check: Check,
  clock: Clock,
  alert: TriangleAlert,
  ban: Ban,
  pencil: Pencil,
  send: Send,
};

const paymentStatusLabels: Record<string, string> = Object.fromEntries(
  Object.entries(PAYMENT_STATE).map(([value, state]) => [value, financialStateLabel(state)]),
);
const approvalStatusLabels: Record<string, string> = Object.fromEntries(
  Object.entries(APPROVAL_STATE).map(([value, state]) => [
    value,
    financialStateLabel(state, INVOICE_APPROVAL_SCREEN),
  ]),
);

/**
 * The quick-view sheet takes a className map. It is derived from the contract
 * tone, not a second hand-written palette, so the sheet and the table chips
 * cannot drift apart.
 */
const paymentStatusColors: Record<string, string> = Object.fromEntries(
  Object.entries(PAYMENT_STATE).map(([value, state]) => [
    value,
    FINANCIAL_TONE_CLASS[FINANCIAL_STATES[state].tone].chip,
  ]),
);

const toOptions = (labels: Record<string, string>): FilterOption[] =>
  Object.entries(labels).map(([value, label]) => ({ value, label }));

/** Column definitions driving both the header cells and the active-filter chips. */
const INVOICE_FILTER_COLUMNS: {
  key: string;
  label: string;
  kind: ColumnFilterKind;
  sortable?: boolean;
  filterable?: boolean;
  options?: FilterOption[];
}[] = [
  { key: 'invoice_number', label: 'رقم الفاتورة', kind: 'text', sortable: true },
  { key: 'customer_name', label: 'العميل', kind: 'text' },
  { key: 'created_at', label: 'التاريخ', kind: 'date', sortable: true },
  { key: 'total_amount', label: `الإجمالي (${CURRENCY_SUFFIX})`, kind: 'number', sortable: true },
  { key: 'paid_amount', label: `المدفوع (${CURRENCY_SUFFIX})`, kind: 'number', sortable: true },
  // Remaining is derived (total - paid), so it is displayed but not filterable.
  { key: 'remaining', label: `المتبقي (${CURRENCY_SUFFIX})`, kind: 'number', filterable: false },
  { key: 'payment_status', label: 'حالة الدفع', kind: 'options', options: toOptions(paymentStatusLabels) },
  { key: 'approval_status', label: 'حالة الاعتماد', kind: 'options', options: toOptions(approvalStatusLabels) },
];

const FILTER_COLUMN_META = Object.fromEntries(
  INVOICE_FILTER_COLUMNS.map((c) => [c.key, { label: c.label, options: c.options }]),
);

/** Columns whose values must never be truncated (contract C14). */
const MONEY_COLUMNS = new Set(['total_amount', 'paid_amount', 'remaining']);

/**
 * Fixed layout budget, in px, for the default (un-resized) table.
 *
 * Money columns are sized to the widest value the table can format. Measured by
 * rendering the strings in the app's own Cairo file at 14px: "9,999,999.99" is
 * 85.6px, "161,750.00" is 74.6px, "61,750.00" is 61.1px. With 2 x 8px cell
 * padding that is 101.6px, so 108px leaves headroom.
 * The customer name is the only column without a width: it absorbs the rest and
 * truncates instead of pushing the table wider than its container.
 * Fixed total = 860px, so any container >= 860px renders every number whole.
 */
const COL_WIDTH_PX: Record<string, number> = {
  invoice_number: 180,
  created_at: 96,
  total_amount: 108,
  paid_amount: 108,
  remaining: 108,
  payment_status: 104,
  approval_status: 104,
};

const INVOICE_COLUMN_KEYS = INVOICE_FILTER_COLUMNS.map((c) => c.key);
const INVOICE_COLUMN_LABELS = INVOICE_FILTER_COLUMNS.map((c) => ({ key: c.key, label: c.label }));

const InvoicesPage = () => {
  const navigate = useNavigate();
  const isMobile = useIsMobile();
  const list = useInvoicesList();
  const { userRole } = useAuth();
  const { customRole, hasPermission, canViewField } = usePermissions();
  const [bulkPreviewOpen, setBulkPreviewOpen] = useState(false);
  const [paymentInvoice, setPaymentInvoice] = useState<InvoiceWithCustomer | null>(null);
  const [quickInvoice, setQuickInvoice] = useState<InvoiceWithCustomer | null>(null);
  const [helpOpen, setHelpOpen] = useState(false);
  const searchRef = useRef<HTMLInputElement>(null);
  // Per-user table presentation (widths, density, visible columns, height,
  // summary collapse). Presentation preferences only — no business filters.
  const layout = useTableLayout('invoices', INVOICE_COLUMN_KEYS);
  const summaryOpen = !layout.summaryCollapsed;
  // Once the user has resized a column their px widths rule; until then the
  // table is fixed to its container so no column can be clipped.
  const hasCustomWidths = Object.keys(layout.widths).length > 0;

  useEffect(() => {
    try { window.localStorage.removeItem(LEGACY_SUMMARY_KEY); } catch { /* storage unavailable */ }
  }, []);

  // Escape closes the highest-priority transient UI first, then clears selection.
  const shortcutHandlers = useMemo(() => ({
    onFocusSearch: () => searchRef.current?.focus(),
    onNew: () => list.handleAdd(),
    onRefresh: () => list.handleRefresh(),
    onEscape: () => {
      if (helpOpen) { setHelpOpen(false); return; }
      if (quickInvoice) { setQuickInvoice(null); return; }
      if (list.selectedIds.size > 0) list.clearSelection();
    },
    onToggleHelp: () => setHelpOpen((prev) => !prev),
  }), [list, quickInvoice, helpOpen]);
  useListShortcuts(shortcutHandlers, !isMobile);

  // Invoices that match the current selection — used by the preview dialog.
  const selectedInvoices = useMemo(
    () => (list.sortedData as InvoiceWithCustomer[]).filter((i) => list.selectedIds.has(i.id)),
    [list.sortedData, list.selectedIds]
  );

  const selectedIdsArr = useMemo(() => Array.from(list.selectedIds), [list.selectedIds]);

  const handleDownloaded = useCallback(() => {
    list.clearSelection();
  }, [list]);


  const { canSeeInvoiceMoney } = useMoneyVisibility();
  const builtInFinancialAccess = userRole === 'admin' || userRole === 'accountant';
  const canViewFinancialSummary = (customRole ? hasPermission('payments', 'view') : builtInFinancialAccess)
    && canViewField('invoices', 'total_amount')
    && canViewField('invoices', 'paid_amount');

  const statItems = useMemo(() => {
    const common = [
      { label: 'إجمالي الفواتير', value: list.invoiceStats.total, icon: Receipt, tone: 'primary', statuses: undefined },
      { label: 'غير مدفوعة', value: list.invoiceStats.unpaid, icon: Clock, tone: 'destructive', statuses: ['pending'] },
    ];
    if (canViewFinancialSummary) {
      return [
        ...common,
        { label: 'إجمالي المبيعات', value: `${formatMoney(list.invoiceStats.totalValue)}`, icon: CreditCard, tone: 'success', statuses: undefined },
        { label: 'مستحق التحصيل', value: `${formatMoney(list.invoiceStats.unpaidValue)}`, icon: CreditCard, tone: 'warning', statuses: ['pending', 'partial'] },
      ];
    }
    return [
      ...common,
      { label: 'مدفوعة جزئيًا', value: list.invoiceStats.partial, icon: CreditCard, tone: 'warning', statuses: ['partial'] },
      { label: 'مكتملة السداد', value: list.invoiceStats.paid, icon: CheckCircle, tone: 'success', statuses: ['paid'] },
    ];
  }, [canViewFinancialSummary, list.invoiceStats]);

  const applySummaryFilter = useCallback((statuses?: string[]) => {
    list.columnFilters.setFilter('payment_status', statuses
      ? { kind: 'options', values: statuses }
      : undefined);
  }, [list.columnFilters]);

  const isSummaryActive = useCallback((statuses?: string[]) => {
    const active = list.columnFilters.filters.payment_status?.values ?? [];
    if (!statuses) return active.length === 0;
    return active.length === statuses.length && statuses.every((status) => active.includes(status));
  }, [list.columnFilters.filters.payment_status]);


  /** One state chip for the whole screen: label + tone + glyph, never colour alone. */
  const renderStateChip = (state: FinancialStateName, screenId?: string) => {
    const spec = FINANCIAL_STATES[state];
    const Glyph = spec.glyph ? STATE_GLYPHS[spec.glyph] : null;
    return (
      <span
        className={`inline-flex items-center gap-1 whitespace-nowrap rounded-md border px-2 py-0.5 text-xs ${FINANCIAL_TONE_CLASS[spec.tone].chip}${spec.urgent ? ' font-semibold' : ''}`}
      >
        {Glyph ? <Glyph className="h-3 w-3 shrink-0" aria-hidden /> : null}
        {financialStateLabel(state, screenId)}
      </span>
    );
  };

  const renderTableView = () => {
    if (list.isLoading) return <TableSkeleton rows={5} columns={9} />;
    if (list.sortedData.length === 0) return <EmptyState icon={Receipt} title="لا توجد فواتير" description="ابدأ بإضافة فاتورة جديدة" action={hasPermission('invoices', 'create') ? { label: "فاتورة جديدة", onClick: list.handleAdd, icon: Plus } : undefined} />;

    const allSelected = list.sortedData.length > 0 && list.sortedData.every((i) => list.selectedIds.has(i.id));
    const someSelected = list.sortedData.some((i) => list.selectedIds.has(i.id));
    const toggleAll = () => {
      if (allSelected) list.clearSelection();
      else list.sortedData.forEach((i) => { if (!list.selectedIds.has(i.id)) list.toggleSelect(i.id); });
    };

    /** One renderer per column id so hiding / reordering stays data-driven. */
    const renderCell = (key: string, invoice: InvoiceWithCustomer) => {
      const remaining = Number(invoice.total_amount) - Number(invoice.paid_amount || 0);
      switch (key) {
        case 'invoice_number':
          return (
            <div className="whitespace-nowrap">
              <EntityLink type="invoice" id={invoice.id}>
                <HighlightText text={invoice.invoice_number} query={list.searchQuery} />
              </EntityLink>
            </div>
          );
        case 'customer_name':
          return invoice.customers?.name
            ? (
              <div className="max-w-[160px] truncate" title={invoice.customers.name}>
                <EntityLink type="customer" id={invoice.customer_id}>
                  <HighlightText text={invoice.customers.name} query={list.searchQuery} />
                </EntityLink>
              </div>
            )
            : '-';
        case 'created_at':
          return formatDate(invoice.created_at);
        case 'total_amount':
          // C14: a money value is never truncated. The unit lives in the column
          // header, so the cell carries digits only and the column stays narrow.
          return <Amount value={Number(invoice.total_amount)} withSymbol={false} className="font-bold" />;
        case 'paid_amount':
          return <Amount value={Number(invoice.paid_amount || 0)} withSymbol={false} />;
        case 'remaining':
          return <Amount value={remaining} withSymbol={false} />;
        case 'payment_status': {
          const state = PAYMENT_STATE[invoice.payment_status];
          return state ? renderStateChip(state) : <span className="text-muted-foreground">-</span>;
        }
        case 'approval_status': {
          const state = APPROVAL_STATE[invoice.approval_status || 'draft'];
          return state ? renderStateChip(state, INVOICE_APPROVAL_SCREEN) : <span className="text-muted-foreground">-</span>;
        }
        default:
          return null;
      }
    };

    const moneyColumns = new Set(['total_amount', 'paid_amount', 'remaining']);
    const visibleColumns = layout.visibleKeys
      .filter((key) => canSeeInvoiceMoney || !moneyColumns.has(key))
      .map((key) => INVOICE_FILTER_COLUMNS.find((c) => c.key === key))
      .filter(Boolean) as typeof INVOICE_FILTER_COLUMNS;

    return (
      <>
        <div
          className="w-full overflow-auto rounded-md border border-border"
          style={layout.bodyHeight ? { maxHeight: layout.bodyHeight } : undefined}
        >
          <Table className={hasCustomWidths ? undefined : 'w-full table-fixed [&_td]:px-2 [&_th]:px-2'}>
            {!hasCustomWidths && (
              <colgroup>
                <col style={{ width: 40 }} />
                {visibleColumns.map((col) => (
                  <col key={col.key} style={COL_WIDTH_PX[col.key] ? { width: COL_WIDTH_PX[col.key] } : undefined} />
                ))}
                <col style={{ width: 72 }} />
              </colgroup>
            )}
            <TableHeader className="sticky top-0 z-10 bg-card shadow-[inset_0_-1px_0_hsl(var(--border))]">
              <TableRow style={densityRowStyle(layout.density)}>
                <TableHead className="w-10">
                  <Checkbox
                    checked={allSelected}
                    aria-label="تحديد الكل"
                    onCheckedChange={toggleAll}
                    {...(someSelected && !allSelected ? { 'data-state': 'indeterminate' as const } : {})}
                  />
                </TableHead>
                {visibleColumns.map((col) => (
                  <ColumnFilterHeader
                    key={col.key}
                    label={col.label}
                    sortKey={col.sortable ? col.key : undefined}
                    sortConfig={list.sortConfig}
                    onSort={list.requestSort}
                    filterKey={col.filterable === false ? undefined : col.key}
                    filterKind={col.kind}
                    options={col.key === 'customer_name' ? list.customerOptions
                      : col.key === 'invoice_number' ? list.invoiceNumberOptions
                      : col.options}
                    optionsLoading={col.key === 'customer_name' ? list.customerOptionsLoading
                      : col.key === 'invoice_number' ? list.invoiceNumberOptionsLoading
                      : false}
                    value={list.columnFilters.filters[col.key]}
                    onChange={list.columnFilters.setFilter}
                    width={layout.widths[col.key]}
                    onResize={layout.setWidth}
                    onAutoFit={layout.autoFitWidth}
                  />
                ))}
                <DataTableHeader label="إجراءات" className="text-end" />
              </TableRow>
            </TableHeader>
            <TableBody>
              {(list.sortedData as InvoiceWithCustomer[]).map((invoice) => {
                const isSelected = list.selectedIds.has(invoice.id);
                return (
                  <TableRow
                    key={invoice.id}
                    data-state={isSelected ? 'selected' : undefined}
                    className="cursor-pointer hover:bg-muted/50"
                    style={densityRowStyle(layout.density)}
                    // Row activation contract: interactive children keep their own behaviour.
                    onClick={(e) => { if (isRowActivationTarget(e.target)) setQuickInvoice(invoice); }}
                  >
                    <TableCell onClick={(e) => e.stopPropagation()}>
                      <Checkbox checked={isSelected} onCheckedChange={() => list.toggleSelect(invoice.id)} aria-label={`تحديد فاتورة ${invoice.invoice_number}`} />
                    </TableCell>
                    {visibleColumns.map((col) => {
                      const numeric = MONEY_COLUMNS.has(col.key) || col.key === 'created_at';
                      return (
                        <TableCell
                          key={col.key}
                          className={numeric ? 'whitespace-nowrap tabular-nums' : 'truncate whitespace-nowrap'}
                          style={{
                            ...densityCellStyle(layout.density),
                            ...(layout.widths[col.key] ? { width: layout.widths[col.key], maxWidth: layout.widths[col.key] } : {}),
                          }}
                        >
                          {renderCell(col.key, invoice)}
                        </TableCell>
                      );
                    })}
                    <TableCell>
                      <div className="flex gap-1" onClick={(e) => e.stopPropagation()}>
                        <Button variant="ghost" size="icon" onClick={() => navigate(`/invoices/${invoice.id}`)}><Eye className="h-4 w-4" /></Button>
                        <Button variant="ghost" size="icon" onClick={() => { list.setPrintInvoiceId(invoice.id); list.setPrintDialogOpen(true); }}><Printer className="h-4 w-4" /></Button>
                        {invoice.payment_status !== 'paid' && (
                          <Tooltip>
                            <TooltipTrigger asChild>
                              <Button
                                variant="ghost"
                                size="icon"
                                aria-label={`تسجيل دفعة للفاتورة ${invoice.invoice_number}`}
                                onClick={() => setPaymentInvoice(invoice)}
                              >
                                <CreditCard className="h-4 w-4" />
                              </Button>
                            </TooltipTrigger>
                            <TooltipContent>تسجيل دفعة</TooltipContent>
                          </Tooltip>
                        )}
                        <DataTableActions onEdit={() => list.handleEdit(invoice as unknown as Invoice)} onDelete={() => list.deleteMutation.mutate(invoice.id)} canEdit={list.canEdit} canDelete={list.canDelete} deleteDescription="سيتم حذف هذه الفاتورة وجميع بنودها نهائياً." />
                      </div>
                    </TableCell>
                  </TableRow>
                );
              })}
            </TableBody>
          </Table>
        </div>
        <ServerPagination currentPage={list.pagination.currentPage} totalPages={list.pagination.totalPages} totalCount={list.totalCount} pageSize={list.PAGE_SIZE} onPageChange={list.pagination.goToPage} hasNextPage={list.pagination.hasNextPage} hasPrevPage={list.pagination.hasPrevPage} />
      </>
    );
  };

  return (
    // Bulk Action Bar invariant: while it is visible the page reserves the
    // space it occupies, so it never obscures the last row, pagination or any
    // actionable control.
    <div className={`space-y-6 animate-fade-in ${list.selectedIds.size > 0 ? 'pb-28' : ''}`}>
      <div className="flex flex-col sm:flex-row items-start sm:items-center justify-between gap-4 pb-4 border-b border-border/60">
        <div className="flex items-center gap-3">
          <span className={`flex h-10 w-10 items-center justify-center rounded-xl shadow-sm ${SURFACE_TONE_CLASS.primary.soft}`}>
            <Receipt className="h-5 w-5" />
          </span>
          <div>
            <h1 className="text-2xl font-bold tracking-tight">الفواتير</h1>
            <p className="text-sm text-muted-foreground">إدارة فواتير المبيعات والتحصيل</p>
          </div>
        </div>
        <Badge variant="secondary" className="h-8 px-3 text-sm font-medium">
          {formatNumber(list.totalCount)} فاتورة
        </Badge>
      </div>

      {/* Unified layout: identical structure on mobile and desktop. */}
      <>
          <section aria-label={canViewFinancialSummary ? 'الملخص المالي للفواتير' : 'ملخص متابعة الفواتير'}>
            <div className="mb-2 flex items-center justify-between gap-3">
              <button
                type="button"
                onClick={() => layout.setSummaryCollapsed(summaryOpen)}
                aria-expanded={summaryOpen}
                className="flex items-center gap-2 rounded-md px-1 py-1 text-sm font-medium hover:text-primary"
              >
                <ChevronDown className={`h-4 w-4 transition-transform ${summaryOpen ? '' : '-rotate-90'}`} />
                {canViewFinancialSummary ? 'الملخص المالي' : 'متابعة حالات السداد'}
              </button>
              <p className="text-xs text-muted-foreground">
                {summaryOpen ? 'اختر رقمًا لتصفية القائمة' : 'الملخص مطوي — اضغط لعرضه'}
              </p>
            </div>
            {summaryOpen && (
            // One line, not KPI cards: every number stays visible, the strip is
            // still clickable to filter, and it costs ~36px of vertical space.
            <div className="flex flex-wrap items-center gap-x-4 gap-y-1 rounded-md border border-border/70 bg-card px-3 py-1.5 text-sm">
              {statItems.map((stat, i) => (
                <button
                  key={i}
                  type="button"
                  aria-pressed={isSummaryActive(stat.statuses)}
                  onClick={() => applySummaryFilter(stat.statuses)}
                  className="inline-flex items-center gap-1.5 rounded px-1.5 py-0.5 text-start transition-colors hover:bg-muted aria-pressed:bg-primary/5 aria-pressed:text-primary-text"
                >
                  <stat.icon className={`h-3.5 w-3.5 shrink-0 ${SURFACE_TONE_CLASS[stat.tone as SurfaceTone].text}`} />
                  <span className="text-muted-foreground">{stat.label}</span>
                  <span className="font-bold tabular-nums">{stat.value}</span>
                </button>
              ))}
            </div>
            )}
          </section>
          <Card className="sticky top-0 z-20 shadow-sm"><CardContent className="p-4">
            <DataTableToolbar
              search={(
                <div className="relative">
                <Search className="absolute right-3 top-1/2 -translate-y-1/2 h-4 w-4 text-muted-foreground" />
                <Input
                  ref={searchRef}
                  placeholder="بحث برقم الفاتورة أو اسم العميل... (اضغط /)"
                  value={list.searchQuery}
                  onChange={(e) => list.setSearchQuery(e.target.value)}
                  className="pe-10 ps-9"
                />
                {list.searchQuery && (
                  <Button
                    type="button"
                    variant="ghost"
                    size="icon"
                    aria-label="مسح البحث"
                    className="absolute left-1 top-1/2 h-7 w-7 -translate-y-1/2"
                    onClick={() => { list.setSearchQuery(''); searchRef.current?.focus(); }}
                  >
                    <X className="h-4 w-4" />
                  </Button>
                )}
                </div>
              )}
              status={(
                <div className="flex w-full items-center justify-between gap-2">
                  <ActiveFiltersBar
                    section="invoices"
                    filters={list.columnFilters.filters}
                    columns={FILTER_COLUMN_META}
                    resultCount={list.totalCount}
                    onRemove={list.columnFilters.removeFilter}
                    onClearAll={list.columnFilters.clearFilters}
                    onApplySet={list.columnFilters.replaceFilters}
                  />
                  <Tooltip>
                    <TooltipTrigger asChild>
                      <Button
                        type="button"
                        variant="ghost"
                        size="icon"
                        aria-label="اختصارات لوحة المفاتيح"
                        onClick={() => setHelpOpen(true)}
                      >
                        <Keyboard className="h-4 w-4" />
                      </Button>
                    </TooltipTrigger>
                    <TooltipContent>اختصارات لوحة المفاتيح (؟)</TooltipContent>
                  </Tooltip>
                </div>
              )}
            />
          </CardContent></Card>
          {(() => {
            const pageData = list.sortedData as InvoiceWithCustomer[];
            const allOnPageSelected = pageData.length > 0 && pageData.every((i) => list.selectedIds.has(i.id));
            const someOnPageSelected = pageData.some((i) => list.selectedIds.has(i.id));
            const selectedTotal = selectedInvoices.reduce((s, i) => s + Number(i.total_amount || 0), 0);
            const selectionState: 'all' | 'partial' | 'none' = allOnPageSelected
              ? 'all'
              : someOnPageSelected || list.selectedIds.size > 0
              ? 'partial'
              : 'none';
            const toggleAllOnPage = () => {
              if (allOnPageSelected) list.clearSelection();
              else pageData.forEach((i) => { if (!list.selectedIds.has(i.id)) list.toggleSelect(i.id); });
            };
            const stateLabel: Record<typeof selectionState, string> = {
              all: 'تم تحديد كل فواتير الصفحة',
              partial: 'تحديد جزئي',
              none: 'لم يتم تحديد أي فاتورة',
            };
            // The bar only exists while something is selected, so it never
            // steals vertical space from the table in the default state.
            if (list.selectedIds.size === 0) return null;
            return (
              <div
                className="sticky bottom-4 z-30 flex flex-col lg:flex-row flex-wrap items-start lg:items-center justify-between gap-3 rounded-lg border border-primary/30 bg-card/95 p-3 shadow-lg backdrop-blur animate-fade-in"
                role="region"
                aria-label="أدوات التحديد الجمعي للفواتير"
                aria-live="polite"
              >
                <div className="flex flex-wrap items-center gap-3">
                  <Checkbox
                    checked={allOnPageSelected}
                    aria-label={allOnPageSelected ? 'إلغاء تحديد الكل' : 'تحديد الكل'}
                    onCheckedChange={toggleAllOnPage}
                    {...(someOnPageSelected && !allOnPageSelected ? { 'data-state': 'indeterminate' as const } : {})}
                  />
                  <Badge variant="outline" className={`font-bold ${SURFACE_TONE_CLASS[SELECTION_TONE[selectionState]].badge}`}>
                    {stateLabel[selectionState]}
                  </Badge>
                  <span className="text-sm text-muted-foreground">
                    المحدد: <strong className="text-foreground">{list.selectedIds.size}</strong> من <span className="font-medium">{list.totalCount}</span>
                  </span>
                  {list.selectedIds.size > 0 && (
                    <span className="flex items-center gap-2 border-r pe-3 text-sm text-muted-foreground">
                      إجمالي المحدد: <strong className="text-success-text">{formatMoney(selectedTotal)}</strong>
                    </span>
                  )}
                </div>
                <div className="flex flex-wrap items-center gap-2">
                  <Button size="sm" variant="outline" onClick={toggleAllOnPage} disabled={pageData.length === 0}>
                    {allOnPageSelected ? 'إلغاء تحديد الصفحة' : 'تحديد الصفحة'}
                  </Button>
                  <Button
                    size="sm"
                    variant="outline"
                    onClick={list.selectAllFiltered}
                    disabled={list.isSelectingAll || list.totalCount === 0}
                    title={list.debouncedSearch ? 'تحديد كل الفواتير المطابقة للبحث' : 'تحديد كل الفواتير المعروضة'}
                  >
                    {list.isSelectingAll && <Loader2 className="h-4 w-4 ms-2 animate-spin" />}
                    تحديد كل المعروض ({list.totalCount})
                  </Button>
                  <Button
                    size="sm"
                    variant={list.selectedIds.size > 0 ? 'default' : 'outline'}
                    onClick={() => setBulkPreviewOpen(true)}
                    disabled={list.isBulkPrinting || list.selectedIds.size === 0}
                  >
                    {list.isBulkPrinting ? <Loader2 className="h-4 w-4 ms-2 animate-spin" /> : <FileText className="h-4 w-4 ms-2" />}
                    معاينة وطباعة PDF
                  </Button>
                  {list.selectedIds.size > 0 && (
                    <Button size="sm" variant="ghost" onClick={list.clearSelection}>
                      <X className="h-4 w-4 ms-1" />إلغاء التحديد
                    </Button>
                  )}
                </div>
              </div>
            );
          })()}
          <Card>
            <CardHeader className="flex flex-col gap-4 space-y-0 border-b border-border/60 pb-4 sm:flex-row sm:items-center sm:justify-between">
              <div className="flex min-w-0 items-center gap-3">
                <span className={`flex h-9 w-9 items-center justify-center rounded-lg ${SURFACE_TONE_CLASS.primary.soft}`}>
                  <FileText className="h-4 w-4" />
                </span>
                <div>
                  <CardTitle className="text-lg">قائمة الفواتير</CardTitle>
                  <p className="text-xs text-muted-foreground">{formatNumber(list.totalCount)} فاتورة مطابقة</p>
                </div>
              </div>
              <div className="flex flex-wrap items-center gap-2">
                {hasPermission('invoices', 'create') && (
                  <Button onClick={list.handleAdd}>
                    <Plus className="h-4 w-4 ms-2" />
                    فاتورة جديدة
                  </Button>
                )}
                <span className="h-6 w-px bg-border" aria-hidden="true" />
                <ExportWithTemplateButton section="invoices" sectionLabel="الفواتير" data={list.sortedData} columns={[{ key: 'invoice_number', label: 'رقم الفاتورة' }, { key: 'customers.name', label: 'العميل' }, { key: 'total_amount', label: 'الإجمالي' }, { key: 'paid_amount', label: 'المدفوع' }, { key: 'payment_status', label: 'حالة الدفع' }, { key: 'created_at', label: 'التاريخ' }]} />
                <Tooltip>
                  <TooltipTrigger asChild>
                    <div>
                      <TableViewOptions layout={layout} columns={INVOICE_COLUMN_LABELS} />
                    </div>
                  </TooltipTrigger>
                  <TooltipContent>تخصيص عرض الجدول</TooltipContent>
                </Tooltip>
              </div>
            </CardHeader>
            <CardContent>{renderTableView()}</CardContent>
          </Card>
        </>

      <InvoiceFormDialog open={list.dialogOpen} onOpenChange={(open) => { list.setDialogOpen(open); if (!open) list.setPrefillCustomerId(undefined); }} invoice={list.selectedInvoice} prefillCustomerId={list.prefillCustomerId} />
      <PaymentFormDialog
        open={paymentInvoice !== null}
        onOpenChange={(open) => { if (!open) setPaymentInvoice(null); }}
        prefillCustomerId={paymentInvoice?.customer_id}
        prefillInvoiceId={paymentInvoice?.id}
      />
      <InvoiceQuickView
        invoice={quickInvoice}
        open={quickInvoice !== null}
        onOpenChange={(open) => { if (!open) setQuickInvoice(null); }}
        onOpenFull={(id) => { setQuickInvoice(null); navigate(`/invoices/${id}`); }}
        onPrint={(id) => { setQuickInvoice(null); list.setPrintInvoiceId(id); list.setPrintDialogOpen(true); }}
        onRecordPayment={(invoice) => { setQuickInvoice(null); setPaymentInvoice(invoice); }}
        paymentStatusLabels={paymentStatusLabels}
        paymentStatusColors={paymentStatusColors}
        approvalStatusLabels={approvalStatusLabels}
      />
      <ShortcutsHelp open={helpOpen} onOpenChange={setHelpOpen} shortcuts={SHORTCUTS} />
      {list.printInvoiceId && <InvoicePrintView invoiceId={list.printInvoiceId} open={list.printDialogOpen} onOpenChange={list.setPrintDialogOpen} />}
      <BulkPrintConfirmDialog
        open={bulkPreviewOpen}
        onOpenChange={setBulkPreviewOpen}
        invoices={selectedInvoices}
        selectedIds={selectedIdsArr}
        onDownloaded={handleDownloaded}
      />
    </div>
  );
};

export default InvoicesPage;
