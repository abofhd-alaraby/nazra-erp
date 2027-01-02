import {
  formatCurrency,
  formatDate,
  formatMoney,
  formatNumber,
} from "@/lib/format";
import { cn } from "@/lib/utils";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { useMoneyVisibility } from "@/hooks/useMoneyVisibility";
import { moneyOutputDenial } from "@/lib/invoices/moneyAccess";

import { useNavigate } from "@/lib/router-compat";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import { Checkbox } from "@/components/ui/checkbox";
import {
  Table,
  TableBody,
  TableCell,
  TableFooter,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import {
  Plus,
  Search,
  Receipt,
  Printer,
  Eye,
  CreditCard,
  Rows4,
  AlignJustify,
  CheckCircle,
  XCircle,
  Clock,
  Send,
  FileText,
  X,
  Loader2,
  ChevronDown,
  Keyboard,
  Ban,
  Pencil,
  TriangleAlert,
  Check,
  Trash2,
  Columns3,
  Maximize2,
  Minimize2,
  Link2,
  HandCoins,
  Download,
} from "@/ui/icons";
import InvoiceFormDialog from "@/components/invoices/InvoiceFormDialog";
import PaymentFormDialog from "@/components/payments/PaymentFormDialog";
import { InvoicePrintView } from "@/components/print/InvoicePrintView";
import { BulkPrintConfirmDialog } from "@/components/invoices/BulkPrintConfirmDialog";
import { ExportWithTemplateButton } from "@/components/export/ExportWithTemplateButton";
import { DataTableHeader } from "@/components/ui/data-table-header";
import { DataTableActions } from "@/components/ui/data-table-actions";
import {
  ColumnFilterHeader,
  type ColumnFilterKind,
  type ColumnFilters,
  type FilterOption,
} from "@/components/ui/column-filter";
import { ActiveFiltersBar } from "@/components/table/ActiveFiltersBar";
import {
  ViewTablePanel,
  type ViewTableColumn,
  type ViewTableDropPreview,
} from "@/components/table/ViewTablePanel";
import {
  Popover,
  PopoverContent,
  PopoverTrigger,
} from "@/components/ui/popover";
import { DENSITY_LABEL, useTableLayout } from "@/hooks/useTableLayout";
import { useSystemDensity } from "@/hooks/useSystemDensity";
import { useUserPreferences } from "@/hooks/useUserPreferences";
import { useToast } from "@/hooks/use-toast";
import { InvoiceAgingStrip } from "@/components/invoices/InvoiceAgingStrip";
import { InvoiceDeleteUndoBar } from "@/components/invoices/InvoiceDeleteUndoBar";
import { agingBuckets, delayStateOf } from "@/lib/invoices/aging";
import { validateBeforeDelete } from "@/lib/services/invoiceService";
import { EntityLink } from "@/components/shared/EntityLink";
import { useIsMobile } from "@/hooks/use-mobile";
import { EmptyState } from "@/components/shared/EmptyState";
import { ListErrorState } from "@/components/shared/ListErrorState";
import { Amount } from "@/components/shared/amount/Amount";
import { TableSkeleton } from "@/components/ui/table-skeleton";
import { ServerPagination } from "@/components/shared/ServerPagination";
import {
  Tooltip,
  TooltipContent,
  TooltipTrigger,
} from "@/components/ui/tooltip";
import {
  useInvoicesList,
  type InvoiceWithCustomer,
} from "@/hooks/invoices/useInvoicesList";
import { useInvoicePdfDownload } from "@/hooks/invoices/useInvoicePdfDownload";
import { useAuth } from "@/hooks/useAuth";
import { usePermissions } from "@/hooks/usePermissions";
import {
  useListShortcuts,
  isRowActivationTarget,
} from "@/hooks/useListShortcuts";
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
  ROW_CONTROL_HEIGHT_PX,
  financialStateLabel,
  type SurfaceTone,
} from "@/ui/composites";

const SHORTCUTS = [
  { keys: "/ أو Ctrl+K", description: "الانتقال إلى حقل البحث" },
  { keys: "↑ ↓", description: "التنقل بين صفوف الجدول" },
  { keys: "Enter", description: "فتح الفاتورة التي عليها المؤشر" },
  { keys: "Space", description: "تحديد / إلغاء تحديد الصف" },
  { keys: "N", description: "فاتورة جديدة" },
  { keys: "R", description: "تحديث القائمة" },
  {
    keys: "Esc",
    description:
      "إغلاق النظرة السريعة، أو تراجع عن الحذف، أو مسح التحديد والفلتر",
  },
  { keys: "؟ / ?", description: "عرض هذه القائمة" },
];

/** How long a deleted row can be brought back before the write happens. */
const DELETE_WINDOW_SECONDS = 5;

/** A row touched in the last day carries a dot, so a fresh edit is visible in the list. */
const RECENT_EDIT_MS = 24 * 60 * 60 * 1000;
function isEditedRecently(updatedAt: string | null | undefined): boolean {
  if (!updatedAt) return false;
  const stamp = new Date(updatedAt).getTime();
  if (Number.isNaN(stamp)) return false;
  const age = Date.now() - stamp;
  // A future stamp (clock skew) is not a recent edit.
  return age >= 0 && age < RECENT_EDIT_MS;
}

type Invoice = Database["public"]["Tables"]["invoices"]["Row"];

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

const STATE_GLYPHS: Record<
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

const paymentStatusLabels: Record<string, string> = Object.fromEntries(
  Object.entries(PAYMENT_STATE).map(([value, state]) => [
    value,
    financialStateLabel(state),
  ]),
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
/** Arabic counted-noun forms for «فاتورة»: 0 / 1 / 2 / 3-10 / 11+. */
function invoiceCountLabel(count: number): string {
  if (count === 0) return "لا فواتير";
  if (count === 1) return "فاتورة واحدة";
  if (count === 2) return "فاتورتين";
  if (count <= 10) return `${formatNumber(count)} فواتير`;
  return `${formatNumber(count)} فاتورة`;
}

const INVOICE_FILTER_COLUMNS: {
  key: string;
  label: string;
  kind: ColumnFilterKind;
  sortable?: boolean;
  filterable?: boolean;
  options?: FilterOption[];
}[] = [
  {
    key: "invoice_number",
    label: "رقم الفاتورة",
    kind: "text",
    sortable: true,
  },
  { key: "customer_name", label: "العميل", kind: "text" },
  { key: "created_at", label: "التاريخ", kind: "date", sortable: true },
  { key: "total_amount", label: "الإجمالي", kind: "number", sortable: true },
  { key: "paid_amount", label: "المدفوع", kind: "number", sortable: true },
  // Remaining is derived (total - paid), so it is displayed but not filterable.
  { key: "remaining", label: "المتبقي", kind: "number", filterable: false },
  {
    key: "payment_status",
    label: "حالة الدفع",
    kind: "options",
    options: toOptions(paymentStatusLabels),
  },
  {
    key: "approval_status",
    label: "حالة الاعتماد",
    kind: "options",
    options: toOptions(approvalStatusLabels),
  },
  // How many days late a row is, as a number. Off by default: the approved
  // sample shows six columns, and this one is opt-in from the panel.
  // The column shows a state, not a number of days: «متأخرة 12 يومًا»، «مستحقة
  // اليوم»، «مش مستحقة»، «بدون تاريخ استحقاق». The header says so, and the
  // payment state stays its own column beside it.
  {
    key: "days_overdue",
    label: "حالة الاستحقاق",
    kind: "number",
    filterable: false,
  },
];

const FILTER_COLUMN_META = Object.fromEntries(
  INVOICE_FILTER_COLUMNS.map((c) => [
    c.key,
    { label: c.label, options: c.options },
  ]),
);

/** Columns whose values must never be truncated (contract C14). */
const MONEY_COLUMNS = new Set(["total_amount", "paid_amount", "remaining"]);

/**
 * Layout budget, in px, for the default (un-resized) table.
 *
 * Every width below was measured on the rendered screen, not estimated:
 * the longest invoice number ("TEST-APPROVAL-4110-001") is 165px at 14px in
 * Cairo, the longest customer name 198px, the payment chip 87px at 13px and
 * the row actions 200px; each column adds 2 x 8px cell padding plus slack for
 * the 14px density. Money columns are sized for a seven-digit whole number
 * ("9,999,999" = 72.4px + padding = 80px).
 * The customer name is the column that absorbs spare width; it never drops
 * below CUSTOMER_COL_MIN_PX.
 *
 * The table carries the sum of these widths as a min-width, so a narrow
 * container scrolls the table instead of squeezing a column to zero — the
 * column that used to collapse (and the actions column that used to be cut
 * off) keep their full width at every viewport.
 */
const COL_WIDTH_PX: Record<string, number> = {
  // The customer name is the one thing that must never clip at 1440, so it is
  // the widest column and the only one above CUSTOMER_COL_MIN_PX.
  customer_name: 240,
  invoice_number: 184,
  created_at: 92,
  total_amount: 76,
  paid_amount: 80,
  remaining: 80,
  payment_status: 118,
  // 150, not 100: the header carries the label AND the funnel button, and
  // "حالة الاعتماد" plus the funnel needs ~150px before the cell clips it.
  approval_status: 150,
  // 168, not 96: the column now says «بدون تاريخ استحقاق» and «متأخرة 12 يومًا»,
  // and a state that clips reads as missing data. 168 was measured on the
  // rendered screen: the longest state is 150px at 13px in Cairo plus padding.
  days_overdue: 168,
};

/**
 * Phone widths, in px, for the three columns the first view must hold.
 *
 * On a 390px screen the table wrapper is ~366px wide and the select and
 * actions columns take 80 of it, so the identity, the amount and the payment
 * state have 286 between them. The identity column is the one that gives
 * pixels back: its number and name wrap onto their own lines instead of
 * clipping, which is what the partner asked for — the amount and the payment
 * state come before the date, and the date is what moves out of view.
 */
const PHONE_COL_WIDTH_PX: Record<string, number> = {
  invoice_number: 112,
  total_amount: 76,
  payment_status: 96,
};

/** The three columns a phone reads first, in this order, then the rest. */
const PHONE_LEAD_COLUMNS = ["invoice_number", "total_amount", "payment_status"];

/** A row is late when it still owes money and its due date has passed. */
function isOverdue(invoice: InvoiceWithCustomer): boolean {
  return delayStateOf(invoice, new Date()).kind === "late";
}

/**
 * «متأخرة 3 أيام», not «متأخرة 3 يوم»: Arabic counts 1, 2, 3–10 and 11+ with
 * different nouns, and the office reads this column all day.
 */
function daysLabel(days: number): string {
  if (days === 1) return "يوم واحد";
  if (days === 2) return "يومين";
  if (days <= 10) return `${formatNumber(days)} أيام`;
  return `${formatNumber(days)} يومًا`;
}

/** One row icon per density, so the switch carries no words. */
// Two modes, the same two the system offers (plan item 3). The switch is not
// a per-screen preference any more: it writes the system value.
const DENSITY_ICON = [
  { key: "comfortable", Icon: AlignJustify },
  { key: "compact", Icon: Rows4 },
] as const;

const SELECT_COL_PX = 40;
/** One ⋮ trigger per row; the actions themselves live in its menu. */
const ACTIONS_COL_PX = 40;

/**
 * The invoice number freezes after the two fixed columns: with the column panel
 * open on a narrow screen the table scrolls sideways, and the number is the one
 * thing a reader needs to stay oriented. 40 + 40 = where it starts.
 */
const STICKY_IDENTITY_START_PX = SELECT_COL_PX + ACTIONS_COL_PX;
// 160, not 220: the sum of the columns has to stay within the card, or the
// left edge clips the last column,
// which cut the approval column at the left edge — the defect this screen was
// already reported for. The customer column is the one that absorbs spare
// width, so it is the one that gives the pixels back.
const CUSTOMER_COL_MIN_PX = 160;

const INVOICE_COLUMN_KEYS = INVOICE_FILTER_COLUMNS.map((c) => c.key);

/**
 * The approved view: seven columns, «أيام التأخير» included (the owner asked
 * for it by name). Only the two columns that came in with the merge stay in
 * the panel, off by default.
 */
const INVOICE_DEFAULT_VISIBLE_KEYS = [
  "invoice_number",
  "customer_name",
  "created_at",
  "total_amount",
  "paid_amount",
  "payment_status",
  "days_overdue",
] as const;

/**
 * The columns the «عرض الجدول» panel will not let the user hide: the invoice
 * number is the row's identity, and the customer name is what the export file
 * is filed under. Both keep a lock and a one-word reason instead of a switch.
 */
const INVOICE_PANEL_COLUMNS: ViewTableColumn[] = INVOICE_FILTER_COLUMNS.map(
  (c) => ({
    key: c.key,
    label: c.label,
    ...(c.key === "invoice_number" ? { locked: true, reason: "أساسي" } : {}),
    ...(c.key === "customer_name"
      ? { locked: true, reason: "أساسي", hint: "لازم في ملف التصدير" }
      : {}),
  }),
);

const InvoicesPage = () => {
  const navigate = useNavigate();
  const isMobile = useIsMobile();
  const list = useInvoicesList();
  const invoicePdf = useInvoicePdfDownload();
  const { userRole } = useAuth();
  const { customRole, hasPermission, canViewField } = usePermissions();
  const [bulkPreviewOpen, setBulkPreviewOpen] = useState(false);
  const [paymentInvoice, setPaymentInvoice] =
    useState<InvoiceWithCustomer | null>(null);
  const [quickInvoice, setQuickInvoice] = useState<InvoiceWithCustomer | null>(
    null,
  );
  const [helpOpen, setHelpOpen] = useState(false);
  // The columns panel, and the column it would drop on (the table draws the
  // dashed band there while the drag is in flight).
  const { preferences: shellPreferences, updateSidebarCompact } =
    useUserPreferences();
  const [panelOpen, setPanelOpen] = useState(false);
  const [dropPreview, setDropPreview] = useState<ViewTableDropPreview | null>(
    null,
  );
  const searchRef = useRef<HTMLInputElement>(null);
  // Per-user table presentation (widths, density, visible columns, height,
  // summary collapse). Presentation preferences only — no business filters.
  // Density changes the row height, never how many rows the page holds.
  const layout = useTableLayout("invoices", INVOICE_COLUMN_KEYS, {
    defaultVisibleKeys: INVOICE_DEFAULT_VISIBLE_KEYS,
  });
  // Density is a system setting (plan item 3), not a per-screen one: the
  // toolbar switch below is the single control that writes it.
  const { density, setDensity } = useSystemDensity();
  const summaryOpen = !layout.summaryCollapsed;
  const { toast } = useToast();

  // Row cursor for keyboard navigation. It is an id, not an index, so a
  // refetch that reorders the list cannot move the cursor to another invoice.
  const [focusedRowId, setFocusedRowId] = useState<string | null>(null);
  const rowRefs = useRef<Map<string, HTMLTableRowElement>>(new Map());

  // Safe delete (suggestion 12): the row leaves the table now, the write
  // happens when the window closes. `hiddenIds` is the only optimistic state.
  const [pendingDelete, setPendingDelete] = useState<{
    id: string;
    number: string;
    endsAt: number;
  } | null>(null);
  const [deleteSecondsLeft, setDeleteSecondsLeft] = useState(
    DELETE_WINDOW_SECONDS,
  );
  const [hiddenIds, setHiddenIds] = useState<Set<string>>(new Set());
  const deleteWindowTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const deleteTickTimer = useRef<ReturnType<typeof setInterval> | null>(null);

  /** Rows the table shows: the pending-delete row has already left it. */
  const visibleRows = useMemo(
    () =>
      (list.sortedData as InvoiceWithCustomer[]).filter(
        (invoice) => !hiddenIds.has(invoice.id),
      ),
    [list.sortedData, hiddenIds],
  );

  // Aging is measured against the day the screen was opened.
  const today = useMemo(() => new Date(), []);
  const aging = useMemo(
    () => agingBuckets(list.agingRows, today),
    [list.agingRows, today],
  );

  // A shared view link carries the quick search and the column filters; the
  // screen applies them once, and anything it does not recognise is dropped
  // by the filter setter instead of breaking the list.
  const viewLinkApplied = useRef(false);
  useEffect(() => {
    if (viewLinkApplied.current) return;
    viewLinkApplied.current = true;
    const params = new URLSearchParams(window.location.search);
    const query = params.get("q");
    if (query) list.setSearchQuery(query);
    const sortKey = params.get("s");
    if (sortKey && INVOICE_COLUMN_KEYS.includes(sortKey)) {
      list.requestSort(sortKey);
      if (params.get("d") === "desc") list.requestSort(sortKey);
    }
    const rawFilters = params.get("f");
    if (rawFilters) {
      try {
        const parsed = JSON.parse(rawFilters) as ColumnFilters;
        // Only columns this screen actually has: an unknown key in a shared link
        // is dropped here instead of reaching the query layer.
        const known = Object.fromEntries(
          Object.entries(parsed).filter(([key]) =>
            INVOICE_COLUMN_KEYS.includes(key),
          ),
        ) as ColumnFilters;
        if (Object.keys(known).length > 0)
          list.columnFilters.replaceFilters(known);
      } catch {
        /* a malformed link just opens the unfiltered list */
      }
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const copyViewLink = useCallback(async () => {
    const params = new URLSearchParams();
    if (list.searchQuery) params.set("q", list.searchQuery);
    const filters = list.columnFilters.filters;
    if (Object.keys(filters).length > 0)
      params.set("f", JSON.stringify(filters));
    if (list.sortConfig.key && list.sortConfig.direction) {
      params.set("s", list.sortConfig.key);
      params.set("d", list.sortConfig.direction);
    }
    const url = `${window.location.origin}${window.location.pathname}${params.toString() ? `?${params.toString()}` : ""}`;
    try {
      await navigator.clipboard.writeText(url);
      toast({
        title: "تم نسخ رابط العرض",
        description: "الرابط بيفتح بنفس البحث والفلاتر.",
      });
    } catch {
      toast({
        title: "مش قادر أنسخ الرابط",
        description: url,
        variant: "destructive",
      });
    }
  }, [list.columnFilters.filters, list.searchQuery, list.sortConfig, toast]);

  const clearAllFilters = useCallback(() => {
    list.setSearchQuery("");
    list.columnFilters.clearFilters();
  }, [list]);

  const clearDeleteTimers = useCallback(() => {
    if (deleteWindowTimer.current) {
      clearTimeout(deleteWindowTimer.current);
      deleteWindowTimer.current = null;
    }
    if (deleteTickTimer.current) {
      clearInterval(deleteTickTimer.current);
      deleteTickTimer.current = null;
    }
  }, []);

  const restoreRow = useCallback((id: string) => {
    setHiddenIds((prev) => {
      const next = new Set(prev);
      next.delete(id);
      return next;
    });
  }, []);

  const commitDelete = useCallback(
    async (id: string) => {
      clearDeleteTimers();
      setPendingDelete(null);
      setDeleteSecondsLeft(DELETE_WINDOW_SECONDS);
      try {
        await list.deleteMutation.mutateAsync(id);
      } catch {
        // The mutation already surfaced the failure; the row comes back so the
        // table never shows a deletion that did not happen.
        restoreRow(id);
      }
    },
    [clearDeleteTimers, list.deleteMutation, restoreRow],
  );

  // The window is driven by one effect keyed on the request, so a re-render
  // cannot restart the countdown and keep the delete from ever happening.
  const commitDeleteRef = useRef(commitDelete);
  useEffect(() => {
    commitDeleteRef.current = commitDelete;
  }, [commitDelete]);

  useEffect(() => {
    if (!pendingDelete) return;
    const { id, endsAt } = pendingDelete;
    const tick = () => {
      const left = Math.max(0, Math.ceil((endsAt - Date.now()) / 1000));
      setDeleteSecondsLeft(left);
      if (left <= 0) void commitDeleteRef.current(id);
    };
    deleteTickTimer.current = setInterval(tick, 200);
    deleteWindowTimer.current = setTimeout(
      () => {
        void commitDeleteRef.current(id);
      },
      Math.max(0, endsAt - Date.now()),
    );
    return clearDeleteTimers;
  }, [pendingDelete, clearDeleteTimers]);

  const undoDelete = useCallback(() => {
    if (!pendingDelete) return;
    clearDeleteTimers();
    restoreRow(pendingDelete.id);
    setPendingDelete(null);
    setDeleteSecondsLeft(DELETE_WINDOW_SECONDS);
  }, [pendingDelete, clearDeleteTimers, restoreRow]);

  const requestDelete = useCallback(
    async (invoice: InvoiceWithCustomer) => {
      // The existing guard runs before the window opens: an invoice with linked
      // payments never enters it, so a delete that cannot happen is never shown
      // as pending.
      const guard = await validateBeforeDelete(invoice.id);
      if (!guard.safe) {
        toast({
          title: "مش هينفع نحذف الفاتورة",
          description: guard.reason ?? "الفاتورة عليها دفعات مرتبطة.",
          variant: "destructive",
        });
        return;
      }
      // One window at a time: a second request commits the first right away.
      if (pendingDelete) await commitDelete(pendingDelete.id);
      setHiddenIds((prev) => new Set(prev).add(invoice.id));
      if (list.selectedIds.has(invoice.id)) list.toggleSelect(invoice.id);
      if (quickInvoice?.id === invoice.id) setQuickInvoice(null);
      setDeleteSecondsLeft(DELETE_WINDOW_SECONDS);
      setPendingDelete({
        id: invoice.id,
        number: invoice.invoice_number,
        endsAt: Date.now() + DELETE_WINDOW_SECONDS * 1000,
      });
    },
    [commitDelete, list, pendingDelete, quickInvoice, toast],
  );

  // The cursor moves in the table, so the row it lands on must take focus and
  // stay visible without the page jumping.
  useEffect(() => {
    if (!focusedRowId) return;
    const row = rowRefs.current.get(focusedRowId);
    if (!row) return;
    row.focus({ preventScroll: true });
    row.scrollIntoView({ block: "nearest" });
  }, [focusedRowId]);

  // Escape closes the highest-priority transient UI first, then the undo
  // window, then selection, and only then clears search and filters.
  const shortcutHandlers = useMemo(
    () => ({
      onFocusSearch: () => searchRef.current?.focus(),
      onNew: () => list.handleAdd(),
      onRefresh: () => list.handleRefresh(),
      onEscape: () => {
        if (helpOpen) {
          setHelpOpen(false);
          return;
        }
        if (quickInvoice) {
          setQuickInvoice(null);
          return;
        }
        if (pendingDelete) {
          undoDelete();
          return;
        }
        if (list.selectedIds.size > 0) {
          list.clearSelection();
          return;
        }
        if (
          list.searchQuery ||
          Object.keys(list.columnFilters.filters).length > 0
        ) {
          clearAllFilters();
          return;
        }
        setFocusedRowId(null);
      },
      onToggleHelp: () => setHelpOpen((prev) => !prev),
      onMoveRow: (direction: 1 | -1) => {
        if (visibleRows.length === 0) return;
        const currentIndex = focusedRowId
          ? visibleRows.findIndex((row) => row.id === focusedRowId)
          : -1;
        const nextIndex =
          currentIndex < 0
            ? direction === 1
              ? 0
              : visibleRows.length - 1
            : Math.min(
                visibleRows.length - 1,
                Math.max(0, currentIndex + direction),
              );
        setFocusedRowId(visibleRows[nextIndex].id);
      },
      onActivateRow: () => {
        const row = visibleRows.find((invoice) => invoice.id === focusedRowId);
        if (row) setQuickInvoice(row);
      },
      onToggleRowSelection: () => {
        if (focusedRowId) list.toggleSelect(focusedRowId);
      },
    }),
    [
      list,
      quickInvoice,
      helpOpen,
      pendingDelete,
      undoDelete,
      clearAllFilters,
      visibleRows,
      focusedRowId,
    ],
  );
  useListShortcuts(shortcutHandlers, !isMobile);

  // Invoices that match the current selection — used by the preview dialog.
  const selectedInvoices = useMemo(
    () =>
      (list.sortedData as InvoiceWithCustomer[]).filter((i) =>
        list.selectedIds.has(i.id),
      ),
    [list.sortedData, list.selectedIds],
  );

  const selectedIdsArr = useMemo(
    () => Array.from(list.selectedIds),
    [list.selectedIds],
  );

  const handleDownloaded = useCallback(() => {
    list.clearSelection();
  }, [list]);

  const { moneyAccess, canSeeInvoiceMoney } = useMoneyVisibility();
  const moneyDenial = moneyOutputDenial(moneyAccess);
  const builtInFinancialAccess =
    userRole === "admin" || userRole === "accountant";
  const canViewFinancialSummary =
    (customRole ? hasPermission("payments", "view") : builtInFinancialAccess) &&
    canViewField("invoices", "total_amount") &&
    canViewField("invoices", "paid_amount");

  const statItems = useMemo(() => {
    const common = [
      {
        label: "إجمالي الفواتير",
        value: list.invoiceStats.total,
        icon: Receipt,
        tone: "primary",
        statuses: undefined,
      },
      {
        label: "غير مدفوعة",
        value: list.invoiceStats.unpaid,
        icon: Clock,
        tone: "destructive",
        statuses: ["pending"],
      },
    ];
    if (canViewFinancialSummary) {
      return [
        ...common,
        {
          label: "الإجمالي",
          value: formatMoney(list.invoiceStats.totalValue, {
            withSuffix: false,
            trimZeros: true,
          }),
          icon: CreditCard,
          tone: "success",
          statuses: undefined,
        },
        {
          label: "مستحق التحصيل",
          value: formatMoney(list.invoiceStats.unpaidValue, {
            withSuffix: false,
            trimZeros: true,
          }),
          icon: CreditCard,
          tone: "warning",
          statuses: ["pending", "partial"],
        },
      ];
    }
    return [
      ...common,
      {
        label: "مدفوعة جزئيًا",
        value: list.invoiceStats.partial,
        icon: CreditCard,
        tone: "warning",
        statuses: ["partial"],
      },
      {
        label: "مكتملة السداد",
        value: list.invoiceStats.paid,
        icon: CheckCircle,
        tone: "success",
        statuses: ["paid"],
      },
    ];
  }, [canViewFinancialSummary, list.invoiceStats]);

  const applySummaryFilter = useCallback(
    (statuses?: string[]) => {
      list.columnFilters.setFilter(
        "payment_status",
        statuses ? { kind: "options", values: statuses } : undefined,
      );
    },
    [list.columnFilters],
  );

  const isSummaryActive = useCallback(
    (statuses?: string[]) => {
      const active = list.columnFilters.filters.payment_status?.values ?? [];
      if (!statuses) return active.length === 0;
      return (
        active.length === statuses.length &&
        statuses.every((status) => active.includes(status))
      );
    },
    [list.columnFilters.filters.payment_status],
  );

  /** One state chip for the whole screen: label + tone + glyph, never colour alone. */
  const renderStateChip = (state: FinancialStateName, screenId?: string) => {
    const spec = FINANCIAL_STATES[state];
    const Glyph = spec.glyph ? STATE_GLYPHS[spec.glyph] : null;
    return (
      <span
        className={`inline-flex items-center gap-1 whitespace-nowrap rounded-md border px-2 py-0.5 text-xs ${FINANCIAL_TONE_CLASS[spec.tone].chip}${spec.urgent ? " font-semibold" : ""}`}
      >
        {Glyph ? <Glyph className="h-3 w-3 shrink-0" aria-hidden /> : null}
        {financialStateLabel(state, screenId)}
      </span>
    );
  };

  const renderTableView = () => {
    if (list.isLoading) return <TableSkeleton rows={5} columns={9} />;

    // Error before empty: a failed load must never read as "there are no
    // invoices" (design-system plan, item 6 — the seven states).
    if (list.error && list.sortedData.length === 0) {
      return (
        <ListErrorState
          error={list.error}
          onRetry={() => {
            void list.refetch();
          }}
        />
      );
    }

    // Two different empty screens: nothing exists yet, or nothing matches what
    // the user narrowed the list to. The second one offers the way back out.
    if (visibleRows.length === 0) {
      const hasNarrowing =
        list.searchQuery.trim().length > 0 ||
        Object.keys(list.columnFilters.filters).length > 0;
      if (hasNarrowing) {
        return (
          <EmptyState
            icon={Search}
            title="مفيش فواتير مطابقة"
            description="مفيش فاتورة مطابقة للبحث أو الفلتر الحالي. امسح الفلتر لعرض كل الفواتير."
            action={{
              label: "مسح الفلتر والبحث",
              onClick: clearAllFilters,
              icon: X,
              variant: "outline",
            }}
            compact
          />
        );
      }
      return (
        <EmptyState
          icon={Receipt}
          title="لا توجد فواتير"
          description="ابدأ بإضافة فاتورة جديدة"
          action={
            hasPermission("invoices", "create")
              ? { label: "فاتورة جديدة", onClick: list.handleAdd, icon: Plus }
              : undefined
          }
        />
      );
    }

    const allSelected =
      visibleRows.length > 0 &&
      visibleRows.every((i) => list.selectedIds.has(i.id));
    const someSelected = visibleRows.some((i) => list.selectedIds.has(i.id));
    const toggleAll = () => {
      if (allSelected) list.clearSelection();
      else
        visibleRows.forEach((i) => {
          if (!list.selectedIds.has(i.id)) list.toggleSelect(i.id);
        });
    };

    /** One renderer per column id so hiding / reordering stays data-driven. */
    const renderCell = (key: string, invoice: InvoiceWithCustomer) => {
      const remaining =
        Number(invoice.total_amount) - Number(invoice.paid_amount || 0);
      switch (key) {
        case "invoice_number": {
          const numberLine = (
            <div
              className={cn(
                "flex items-center gap-1",
                // Phone: the identity column is narrow by design, so the number
                // wraps onto its own lines instead of being cut.
                mergedIdentity ? "flex-wrap break-words" : "whitespace-nowrap",
              )}
            >
              <EntityLink type="invoice" id={invoice.id}>
                <HighlightText
                  text={invoice.invoice_number}
                  query={list.searchQuery}
                />
              </EntityLink>
              {isOverdue(invoice) && (
                // The approved v4 list asks for an overdue badge separate from the
                // due-state column: the column says how late, this says "late" at
                // the identity the reader is already looking at.
                <span className="rounded-xs bg-destructive/10 px-1 py-px text-3xs font-semibold text-destructive-text whitespace-nowrap">
                  متأخرة
                </span>
              )}
              {isEditedRecently(invoice.updated_at) && (
                <span
                  aria-label="اتعدلت خلال آخر 24 ساعة"
                  title="اتعدلت خلال آخر 24 ساعة"
                  className="inline-block h-1.5 w-1.5 shrink-0 rounded-full bg-primary"
                />
              )}
            </div>
          );
          if (!mergedIdentity) return numberLine;
          // Phone: the customer name rides under the number in the same cell, so
          // the long number never pushes the name out of the viewport and the
          // name wraps instead of being cut.
          return (
            <div className="flex min-w-0 flex-col gap-0.5">
              {numberLine}
              {invoice.customers?.name ? (
                <div className="min-w-0 whitespace-normal break-words text-xs leading-snug text-muted-foreground">
                  <EntityLink type="customer" id={invoice.customer_id}>
                    <HighlightText
                      text={invoice.customers.name}
                      query={list.searchQuery}
                    />
                  </EntityLink>
                </div>
              ) : (
                <span className="text-xs text-muted-foreground">-</span>
              )}
            </div>
          );
        }
        case "customer_name":
          return invoice.customers?.name ? (
            <div className="truncate" title={invoice.customers.name}>
              <EntityLink type="customer" id={invoice.customer_id}>
                <HighlightText
                  text={invoice.customers.name}
                  query={list.searchQuery}
                />
              </EntityLink>
            </div>
          ) : (
            "-"
          );
        case "created_at":
          return formatDate(invoice.created_at);
        case "total_amount":
          // C14: a money value is never truncated, and this screen shows whole
          // numbers: trimZeros drops the ".00" and keeps real piasters.
          return (
            <Amount
              value={Number(invoice.total_amount)}
              withSymbol={false}
              trimZeros
              className="font-bold"
            />
          );
        case "paid_amount": {
          // The paid cell carries its progress bar in every row: a settled row
          // fills it, a partial one shows how far the collection got, and an
          // unpaid one stays an empty track instead of a number with no scale.
          const total = Number(invoice.total_amount || 0);
          const paid = Number(invoice.paid_amount || 0);
          const ratio = total > 0 ? Math.min(1, Math.max(0, paid / total)) : 0;
          const percent = Math.round(ratio * 100);
          return (
            <div className="flex flex-col gap-1">
              <Amount value={paid} withSymbol={false} trimZeros />
              <span
                role="progressbar"
                aria-valuemin={0}
                aria-valuemax={100}
                aria-valuenow={percent}
                aria-label={`نسبة المسدد ${percent}%`}
                className="block h-1 w-full overflow-hidden rounded-full bg-muted"
              >
                <span
                  className={cn(
                    "block h-full rounded-full",
                    ratio >= 1 ? "bg-success" : "bg-primary",
                  )}
                  style={{ width: `${percent}%` }}
                />
              </span>
            </div>
          );
        }
        case "remaining":
          // Owner decision 2026-12-08: a settled remainder shows 0.00, not the
          // table-cell dash (money.ts §9 rule 310 keeps the dash elsewhere).
          return <Amount value={remaining} variant="full" />;
        case "payment_status": {
          const state = PAYMENT_STATE[invoice.payment_status];
          return state ? (
            renderStateChip(state)
          ) : (
            <span className="text-muted-foreground">-</span>
          );
        }
        case "days_overdue": {
          // Payment state and lateness are two different questions, so this
          // column answers both instead of printing one dash for four states.
          const state = delayStateOf(invoice, new Date());
          switch (state.kind) {
            case "late":
              return (
                <span className="whitespace-nowrap font-semibold text-warning-text">
                  متأخرة {daysLabel(state.days)}
                </span>
              );
            case "due_today":
              return (
                <span className="whitespace-nowrap font-medium text-warning-text">
                  مستحقة اليوم
                </span>
              );
            case "not_due":
              return (
                <span
                  className="whitespace-nowrap text-muted-foreground"
                  title={`لسه ما استحقتش — بعد ${daysLabel(state.daysLeft)}`}
                >
                  مش مستحقة
                </span>
              );
            case "no_due_date":
              return (
                <span
                  className="whitespace-nowrap text-muted-foreground"
                  title="مفيش تاريخ استحقاق مسجّل على الفاتورة"
                >
                  بدون تاريخ استحقاق
                </span>
              );
            case "settled":
              return (
                <span className="whitespace-nowrap text-muted-foreground">
                  مسددة
                </span>
              );
          }
          return null;
        }
        case "approval_status": {
          const state = APPROVAL_STATE[invoice.approval_status || "draft"];
          return state ? (
            renderStateChip(state, INVOICE_APPROVAL_SCREEN)
          ) : (
            <span className="text-muted-foreground">-</span>
          );
        }
        default:
          return null;
      }
    };

    const moneyColumns = new Set(["total_amount", "paid_amount", "remaining"]);
    const visibleColumns = layout.visibleKeys
      .filter((key) => canSeeInvoiceMoney || !moneyColumns.has(key))
      .map((key) => INVOICE_FILTER_COLUMNS.find((c) => c.key === key))
      .filter(Boolean) as typeof INVOICE_FILTER_COLUMNS;

    // On a phone the invoice number and the customer name are one column: the
    // number is what identifies the row, the name is what the office reads, and
    // side by side neither fits — the name used to be cut to «تجريبي — شركة».
    // Stacked, the name takes a second line and wraps instead of truncating, and
    // both are readable without a sideways scroll.
    const mergedIdentity = isMobile;
    // Phone reading order: what the row is, what it costs, whether it is paid —
    // then everything else, and the date last. Before this the first view on a
    // phone ended at the date, so the amount and the payment state needed a
    // sideways scroll to be seen at all.
    const columnsForRender = mergedIdentity
      ? (() => {
          const rest = visibleColumns.filter(
            (col) => col.key !== "customer_name",
          );
          const lead = PHONE_LEAD_COLUMNS.flatMap((key) =>
            rest.filter((col) => col.key === key),
          );
          const middle = rest.filter(
            (col) =>
              !PHONE_LEAD_COLUMNS.includes(col.key) && col.key !== "created_at",
          );
          const tail = rest.filter((col) => col.key === "created_at");
          return [...lead, ...middle, ...tail];
        })()
      : visibleColumns;

    // The table never renders narrower than its columns need; the wrapper
    // scrolls instead, so no column can be squeezed to zero or cut off.
    // Where the dragged column would land, drawn on that column so the user
    // sees the real position in the table, not just a line in the panel.
    const previewBeforeKey = dropPreview?.beforeKey ?? null;
    const previewClass = "border-s-2 border-dashed border-primary bg-primary/5";

    const widthOf = (key: string) => {
      if (mergedIdentity && PHONE_COL_WIDTH_PX[key])
        return PHONE_COL_WIDTH_PX[key];
      return layout.widths[key] ?? COL_WIDTH_PX[key] ?? CUSTOMER_COL_MIN_PX;
    };
    const tableMinWidth =
      SELECT_COL_PX +
      ACTIONS_COL_PX +
      columnsForRender.reduce((sum, col) => sum + widthOf(col.key), 0);

    return (
      <>
        <div
          className="w-full overflow-auto rounded-md border border-border transition-[width] duration-200"
          style={{
            ...(layout.bodyHeight ? { maxHeight: layout.bodyHeight } : {}),
            // The panel floats over the table's inline end. `width: 100%` plus a
            // margin only overflows, so the box itself gives the panel's width
            // back while it is open: the inline start stays put and the inline
            // end stops exactly where the panel begins.
            width: panelOpen ? "calc(100% - 344px)" : undefined,
          }}
        >
          <Table
            // One padding pair for every cell, header and body alike, published
            // as CSS variables so the checkbox and actions cells obey it too.
            className="w-full table-fixed text-body leading-[19px] [&_td]:px-[var(--cell-px)] [&_td]:py-[var(--cell-py)] [&_td]:tabular-nums [&_td]:leading-[var(--leading-ar)] [&_th]:h-[var(--head-h)] [&_th]:px-[var(--cell-px)] [&_th]:py-[var(--cell-py)] [&_th]:text-sm"
            style={{ minWidth: tableMinWidth }}
          >
            <colgroup>
              <col style={{ width: SELECT_COL_PX }} />
              <col style={{ width: ACTIONS_COL_PX }} />
              {columnsForRender.map((col) => (
                <col key={col.key} style={{ width: widthOf(col.key) }} />
              ))}
            </colgroup>
            <TableHeader className="sticky top-0 z-10 bg-card shadow-[inset_0_-1px_0_hsl(var(--border))]">
              <TableRow>
                <TableHead className="w-10">
                  <Checkbox
                    className="rounded-xs"
                    checked={allSelected}
                    aria-label="تحديد الكل"
                    onCheckedChange={toggleAll}
                    {...(someSelected && !allSelected
                      ? { "data-state": "indeterminate" as const }
                      : {})}
                  />
                </TableHead>
                <DataTableHeader label="إجراءات" className="text-end" />
                {columnsForRender.map((col) => (
                  <ColumnFilterHeader
                    key={col.key}
                    label={col.label}
                    stickyAt={
                      col.key === "invoice_number"
                        ? STICKY_IDENTITY_START_PX
                        : undefined
                    }
                    className={
                      previewBeforeKey === col.key ? previewClass : undefined
                    }
                    sortKey={col.sortable ? col.key : undefined}
                    sortConfig={list.sortConfig}
                    onSort={list.requestSort}
                    filterKey={col.filterable === false ? undefined : col.key}
                    filterKind={col.kind}
                    options={
                      col.key === "customer_name"
                        ? list.customerOptions
                        : col.key === "invoice_number"
                          ? list.invoiceNumberOptions
                          : col.options
                    }
                    optionsLoading={
                      col.key === "customer_name"
                        ? list.customerOptionsLoading
                        : col.key === "invoice_number"
                          ? list.invoiceNumberOptionsLoading
                          : false
                    }
                    value={list.columnFilters.filters[col.key]}
                    onChange={list.columnFilters.setFilter}
                    width={layout.widths[col.key]}
                    onResize={layout.setWidth}
                    onAutoFit={layout.autoFitWidth}
                  />
                ))}
              </TableRow>
            </TableHeader>
            <TableBody>
              {visibleRows.map((invoice) => {
                const isSelected = list.selectedIds.has(invoice.id);
                const isFocused = focusedRowId === invoice.id;
                const remaining =
                  Number(invoice.total_amount) -
                  Number(invoice.paid_amount || 0);
                return (
                  <TableRow
                    key={invoice.id}
                    ref={(node) => {
                      if (node) rowRefs.current.set(invoice.id, node);
                      else rowRefs.current.delete(invoice.id);
                    }}
                    tabIndex={-1}
                    aria-selected={isSelected}
                    data-focused={isFocused ? "true" : undefined}
                    data-state={isSelected ? "selected" : undefined}
                    data-overdue={isOverdue(invoice) ? "true" : undefined}
                    data-paid={
                      invoice.payment_status === "paid" ? "true" : undefined
                    }
                    className="group h-[var(--row-h)] cursor-pointer outline-none transition-colors odd:bg-card even:bg-muted/30 hover:bg-primary/5 data-[paid=true]:opacity-70 data-[paid=true]:hover:opacity-100 data-[state=selected]:bg-primary/5 data-[state=selected]:opacity-100 data-[focused=true]:bg-primary/5 data-[focused=true]:opacity-100 data-[focused=true]:shadow-[inset_0_0_0_2px_hsl(var(--ring))]"
                    onFocus={() => setFocusedRowId(invoice.id)}
                    // Row activation contract: interactive children keep their own behaviour.
                    onClick={(e) => {
                      if (!isRowActivationTarget(e.target)) return;
                      setFocusedRowId(invoice.id);
                      setQuickInvoice(invoice);
                    }}
                  >
                    <TableCell
                      className="relative sticky z-20 bg-inherit"
                      style={{ insetInlineStart: 0 }}
                      onClick={(e) => e.stopPropagation()}
                    >
                      {isOverdue(invoice) && (
                        // The overdue mark lives inside the row: a fixed 3px bar on the
                        // row's leading edge, inset from the row rules so it reads as a
                        // marker on this row and never spills past the table card.
                        <span
                          aria-hidden
                          className="pointer-events-none absolute inset-y-[5px] start-[1px] w-[3px] rounded-full bg-destructive"
                        />
                      )}
                      <Checkbox
                        className="rounded-xs"
                        checked={isSelected}
                        onCheckedChange={() => list.toggleSelect(invoice.id)}
                        aria-label={`تحديد فاتورة ${invoice.invoice_number}`}
                      />
                    </TableCell>
                    <TableCell
                      className="sticky z-20 bg-inherit"
                      style={{ insetInlineStart: SELECT_COL_PX }}
                    >
                      <div
                        className="flex items-center justify-center"
                        onClick={(e) => e.stopPropagation()}
                      >
                        <DataTableActions
                          variant="dropdown"
                          className={
                            density === "compact" ? "h-6 w-6" : "h-7 w-7"
                          }
                          onView={() => navigate(`/invoices/${invoice.id}`)}
                          canEdit={list.canEdit}
                          onEdit={
                            list.canEdit
                              ? () =>
                                  list.handleEdit(invoice as unknown as Invoice)
                              : undefined
                          }
                          canDelete={list.canDelete}
                          onDelete={
                            list.canDelete
                              ? () => {
                                  void requestDelete(invoice);
                                }
                              : undefined
                          }
                          extraItems={[
                            ...(remaining > 0
                              ? [
                                  {
                                    key: "collect",
                                    label: "تحصيل",
                                    icon: (
                                      <CreditCard className="h-4 w-4 ms-2" />
                                    ),
                                    onSelect: () => setPaymentInvoice(invoice),
                                  },
                                ]
                              : []),
                            // The sheet carries the amounts, so the actions that produce it
                            // follow the same field permission the columns do. They stay
                            // visible and disabled, with the reason in the hint, so a
                            // restricted user is not left guessing why they are missing.
                            {
                              key: "download-pdf",
                              label:
                                invoicePdf.pendingId === invoice.id
                                  ? "جاري تجهيز الملف…"
                                  : "تحميل PDF",
                              icon:
                                invoicePdf.pendingId === invoice.id ? (
                                  <Loader2 className="h-4 w-4 ms-2 animate-spin" />
                                ) : (
                                  <Download className="h-4 w-4 ms-2" />
                                ),
                              onSelect: () => {
                                void invoicePdf.download(invoice.id);
                              },
                              disabled: Boolean(moneyDenial),
                              hint: moneyDenial ?? undefined,
                            },
                            {
                              key: "print",
                              label: "طباعة",
                              icon: <Printer className="h-4 w-4 ms-2" />,
                              onSelect: () => {
                                list.setPrintInvoiceId(invoice.id);
                                list.setPrintDialogOpen(true);
                              },
                              disabled: Boolean(moneyDenial),
                              hint: moneyDenial ?? undefined,
                            },
                          ]}
                        />
                      </div>
                    </TableCell>
                    {columnsForRender.map((col) => {
                      const numeric =
                        MONEY_COLUMNS.has(col.key) || col.key === "created_at";
                      return (
                        <TableCell
                          key={col.key}
                          style={
                            col.key === "invoice_number"
                              ? { insetInlineStart: STICKY_IDENTITY_START_PX }
                              : undefined
                          }
                          className={cn(
                            numeric
                              ? "whitespace-nowrap tabular-nums"
                              : mergedIdentity && col.key === "invoice_number"
                                ? "whitespace-normal align-top"
                                : "truncate whitespace-nowrap",
                            col.key === "invoice_number" &&
                              "sticky z-10 bg-inherit",
                            previewBeforeKey === col.key && previewClass,
                          )}
                        >
                          {renderCell(col.key, invoice)}
                        </TableCell>
                      );
                    })}
                  </TableRow>
                );
              })}
            </TableBody>
            {list.sortedData.length > 0 && (
              <TableFooter className="sticky bottom-0 z-10 bg-muted/95 backdrop-blur">
                <TableRow className="bg-muted/60 hover:bg-muted/60">
                  <TableCell />
                  {columnsForRender.map((col, index) => (
                    <TableCell
                      key={col.key}
                      className="whitespace-nowrap font-semibold"
                    >
                      {index === 0 && (
                        <span className="text-sm">
                          الإجمالي · {invoiceCountLabel(list.totals.count)}
                        </span>
                      )}
                      {col.key === "total_amount" && (
                        <Amount value={list.totals.total} variant="full" />
                      )}
                      {col.key === "paid_amount" && (
                        <Amount value={list.totals.paid} variant="full" />
                      )}
                      {col.key === "remaining" && (
                        <Amount value={list.totals.remaining} variant="full" />
                      )}
                    </TableCell>
                  ))}
                  <TableCell />
                </TableRow>
              </TableFooter>
            )}
          </Table>
        </div>
        <ServerPagination
          currentPage={list.pagination.currentPage}
          totalPages={list.pagination.totalPages}
          totalCount={list.totalCount}
          pageSize={list.PAGE_SIZE}
          onPageChange={list.pagination.goToPage}
          hasNextPage={list.pagination.hasNextPage}
          hasPrevPage={list.pagination.hasPrevPage}
        />
        {/* The sums of what is on screen, and the keys this table answers to —
            both live in the strip under the table, as in the sample. */}
        <div className="flex flex-wrap items-center justify-between gap-2 border-t border-border bg-muted/30 px-2 py-1.5 text-2xs">
          <span className="text-muted-foreground">
            مجموع المعروض {formatNumber(visibleRows.length)} من{" "}
            {formatNumber(list.totalCount)}
          </span>
          <div className="flex flex-wrap items-center gap-1.5">
            <span className="hidden items-center gap-1 text-muted-foreground md:flex">
              <kbd className="rounded border border-border bg-card px-1">↑</kbd>
              <kbd className="rounded border border-border bg-card px-1">↓</kbd>
              تنقل
              <kbd className="rounded border border-border bg-card px-1">
                Enter
              </kbd>
              فتح
              <kbd className="rounded border border-border bg-card px-1">
                Space
              </kbd>
              تحديد
            </span>
          </div>
        </div>
      </>
    );
  };

  return (
    // Bulk Action Bar invariant: while it is visible the page reserves the
    // space it occupies, so it never obscures the last row, pagination or any
    // actionable control.
    <div
      className={`space-y-2 animate-fade-in ${list.selectedIds.size > 0 ? "pb-28" : ""}`}
    >
      {/* Title and the screen's actions share one line, the way the approved
          sample has them: nothing above the table needs its own band. */}
      <div className="flex flex-wrap items-center justify-between gap-2 border-b border-border/60 pb-2">
        <div className="flex items-center gap-2">
          <span
            className={`flex h-8 w-8 items-center justify-center rounded-lg shadow-sm ${SURFACE_TONE_CLASS.primary.soft}`}
          >
            <Receipt className="h-4 w-4" />
          </span>
          <div className="leading-tight">
            <div className="flex items-center gap-2">
              <h1 className="text-xl font-bold tracking-tight">الفواتير</h1>
              <Badge
                variant="secondary"
                className="px-1.5 py-0 text-2xs font-medium"
              >
                {formatNumber(list.totalCount)} فاتورة
              </Badge>
            </div>
            <p className="text-2xs text-muted-foreground">المبيعات والتحصيل</p>
          </div>
        </div>
        <div className="flex flex-wrap items-center gap-2">
          {hasPermission("invoices", "create") && (
            <Button size="sm" onClick={list.handleAdd}>
              <Plus className="h-4 w-4 ms-1" />
              فاتورة جديدة
            </Button>
          )}
          <ExportWithTemplateButton
            section="invoices"
            sectionLabel="الفواتير"
            data={list.sortedData}
            columns={[
              { key: "invoice_number", label: "رقم الفاتورة" },
              { key: "customers.name", label: "العميل" },
              { key: "total_amount", label: "الإجمالي" },
              { key: "paid_amount", label: "المدفوع" },
              { key: "payment_status", label: "حالة الدفع" },
              { key: "created_at", label: "التاريخ" },
            ]}
          />
          <Button
            size="sm"
            variant="outline"
            onClick={() => setBulkPreviewOpen(true)}
            disabled={list.selectedIds.size === 0}
            title={
              list.selectedIds.size === 0
                ? "حدد فواتير من الجدول لطباعتها"
                : `طباعة ${list.selectedIds.size} فاتورة`
            }
          >
            <Printer className="h-4 w-4 ms-1" />
            طباعة
          </Button>
          <div
            className="flex items-center gap-0.5 rounded-md border border-border bg-background p-0.5 shadow-sm"
            role="group"
            aria-label="كثافة الصفوف"
          >
            {DENSITY_ICON.map(({ key, Icon }) => (
              <Tooltip key={key}>
                <TooltipTrigger asChild>
                  <button
                    type="button"
                    aria-pressed={density === key}
                    aria-label={`كثافة ${DENSITY_LABEL[key]}`}
                    onClick={() => setDensity(key)}
                    className={`rounded p-1 transition-colors ${
                      density === key
                        ? "bg-primary text-primary-foreground"
                        : "text-muted-foreground hover:bg-muted"
                    }`}
                  >
                    <Icon className="h-4 w-4" aria-hidden />
                  </button>
                </TooltipTrigger>
                <TooltipContent>كثافة {DENSITY_LABEL[key]}</TooltipContent>
              </Tooltip>
            ))}
          </div>
          <Popover
            open={panelOpen}
            onOpenChange={(open) => {
              setPanelOpen(open);
              if (!open) setDropPreview(null);
            }}
          >
            <PopoverTrigger asChild>
              <Button
                variant="outline"
                size="sm"
                className="h-9 gap-2 px-3"
                aria-label="عرض الجدول"
                title="اختر الأعمدة الظاهرة وترتيبها"
              >
                <Columns3 className="h-4 w-4" aria-hidden />
                <span className="text-xs">عرض الجدول</span>
                {layout.hidden.length > 0 && (
                  <span className="rounded-sm bg-primary/10 px-1.5 py-0.5 text-2xs font-semibold text-primary">
                    {layout.hidden.length}
                  </span>
                )}
              </Button>
            </PopoverTrigger>
            <PopoverContent
              align="start"
              side="bottom"
              sideOffset={8}
              className="w-auto border-0 bg-transparent p-0 shadow-none"
            >
              <ViewTablePanel
                columns={INVOICE_PANEL_COLUMNS}
                orderedKeys={layout.orderedKeys}
                hiddenKeys={layout.hidden}
                onToggle={layout.toggleColumn}
                onReorder={layout.setOrder}
                onSetHidden={layout.setHidden}
                onReset={layout.reset}
                onPreviewChange={setDropPreview}
                onClose={() => setPanelOpen(false)}
              />
            </PopoverContent>
          </Popover>
          <Button
            variant="outline"
            size="sm"
            className="h-9 gap-2 px-3"
            onClick={() => {
              void copyViewLink();
            }}
            title="انسخ رابط فيه البحث والفلاتر الحالية"
          >
            <Link2 className="h-4 w-4" aria-hidden />
            <span className="text-xs">رابط العرض</span>
          </Button>
          <Button
            variant="outline"
            size="sm"
            className="h-9 px-2"
            aria-pressed={shellPreferences.sidebar_compact}
            aria-label={
              shellPreferences.sidebar_compact
                ? "رجّع القائمة الجانبية"
                : "ملء الشاشة للجدول"
            }
            title={
              shellPreferences.sidebar_compact
                ? "رجّع القائمة الجانبية"
                : "ملء الشاشة — يخفي القائمة ويوسّع الجدول"
            }
            onClick={() =>
              updateSidebarCompact(!shellPreferences.sidebar_compact)
            }
          >
            {shellPreferences.sidebar_compact ? (
              <Minimize2 className="h-4 w-4" aria-hidden />
            ) : (
              <Maximize2 className="h-4 w-4" aria-hidden />
            )}
          </Button>
        </div>
      </div>

      {/* Unified layout: identical structure on mobile and desktop. */}
      <>
        {/* One compact filter bar, as in the approved sample: the search,
              the chips that narrow or reset it, and the density switch all
              live on a single row instead of a card with its own rows. */}
        <div className="sticky top-0 z-20 flex flex-wrap items-center gap-2 rounded-md border border-border bg-card px-2 py-1.5 shadow-sm">
          <div className="relative min-w-[200px] flex-1">
            <Search
              className="absolute start-2 top-1/2 h-3.5 w-3.5 -translate-y-1/2 text-muted-foreground"
              aria-hidden
            />
            <Input
              ref={searchRef}
              placeholder="بحث سريع برقم الفاتورة أو اسم العميل (اضغط /)"
              value={list.searchQuery}
              onChange={(e) => list.setSearchQuery(e.target.value)}
              className="h-8 pe-8 ps-8 text-xs"
              aria-label="بحث سريع"
            />
            {list.searchQuery && (
              <Button
                type="button"
                variant="ghost"
                size="icon"
                aria-label="مسح الحقل"
                title="مسح الحقل"
                className="absolute end-0.5 top-1/2 h-6 w-6 -translate-y-1/2"
                onClick={() => {
                  list.setSearchQuery("");
                  searchRef.current?.focus();
                }}
              >
                <X className="h-3.5 w-3.5" />
              </Button>
            )}
          </div>
          <Button
            variant="outline"
            size="sm"
            className="h-8 text-xs"
            onClick={clearAllFilters}
            disabled={
              !list.searchQuery &&
              Object.keys(list.columnFilters.filters).length === 0
            }
          >
            عرض كل الفواتير
          </Button>
          <Badge
            variant="secondary"
            className="h-7 px-2 text-2xs font-medium"
            title="عدد النتائج المطابقة"
          >
            {formatNumber(list.totalCount)} نتيجة
          </Badge>
          <Button
            variant="outline"
            size="sm"
            className="h-8 text-xs"
            onClick={() => setHelpOpen(true)}
          >
            <Keyboard className="h-3.5 w-3.5 ms-1" aria-hidden />
            تفاصيل
          </Button>
        </div>
        <ActiveFiltersBar
          section="invoices"
          filters={list.columnFilters.filters}
          columns={FILTER_COLUMN_META}
          resultCount={list.totalCount}
          onRemove={list.columnFilters.removeFilter}
          onClearAll={list.columnFilters.clearFilters}
          onApplySet={list.columnFilters.replaceFilters}
        />
        {/* Summary and debt aging share ONE full-width band: the summary on
              the right, the aging chips on the left, nothing left empty. */}
        <div
          className="flex flex-col gap-1 overflow-hidden rounded-md border border-border/70 bg-card px-2 py-1 transition-[width] duration-200 md:flex-row md:flex-nowrap md:items-center md:justify-between md:gap-2"
          style={{ width: panelOpen ? "calc(100% - 344px)" : undefined }}
        >
          <section
            aria-label={
              canViewFinancialSummary
                ? "الملخص المالي للفواتير"
                : "ملخص متابعة الفواتير"
            }
            className="flex min-w-0 flex-nowrap items-center gap-1 overflow-x-auto text-xs"
          >
            <button
              type="button"
              onClick={() => layout.setSummaryCollapsed(summaryOpen)}
              aria-expanded={summaryOpen}
              className="inline-flex shrink-0 items-center gap-1 whitespace-nowrap rounded px-1 py-0.5 text-xs font-medium text-muted-foreground hover:text-primary"
              title={summaryOpen ? "طي الملخص" : "عرض الملخص"}
            >
              <ChevronDown
                className={`h-3.5 w-3.5 transition-transform ${summaryOpen ? "" : "-rotate-90"}`}
              />
              <span className="sr-only">الملخص المالي</span>
            </button>
            {summaryOpen &&
              statItems.map((stat, i) => {
                // «مستحق التحصيل» is the number the office acts on, so it reads one step
                // stronger than the rest: larger label, heavier value, a soft shadow.
                // Identified by its status pair (pending + partial) rather than its label.
                const collectible =
                  stat.statuses?.includes("pending") &&
                  stat.statuses?.includes("partial");
                return (
                  <button
                    key={i}
                    type="button"
                    aria-pressed={isSummaryActive(stat.statuses)}
                    onClick={() => applySummaryFilter(stat.statuses)}
                    className={`inline-flex shrink-0 items-center gap-1 whitespace-nowrap rounded border px-1.5 py-0.5 transition-shadow hover:shadow-sm aria-pressed:ring-1 aria-pressed:ring-current ${collectible ? "text-sm font-medium shadow-sm" : "text-xs"} ${SURFACE_TONE_CLASS[stat.tone as SurfaceTone].badge}`}
                  >
                    <stat.icon className="h-3.5 w-3.5 shrink-0" aria-hidden />
                    <span className="opacity-80">{stat.label}</span>
                    <span
                      className={`tabular-nums ${collectible ? "font-extrabold" : "font-bold"}`}
                    >
                      {stat.value}
                    </span>
                  </button>
                );
              })}
          </section>
          <InvoiceAgingStrip
            buckets={aging}
            canSeeMoney={canSeeInvoiceMoney}
            dense
          />
        </div>
        {(() => {
          const pageData = visibleRows;
          const allOnPageSelected =
            pageData.length > 0 &&
            pageData.every((i) => list.selectedIds.has(i.id));
          const someOnPageSelected = pageData.some((i) =>
            list.selectedIds.has(i.id),
          );
          const selectedTotal = selectedInvoices.reduce(
            (s, i) => s + Number(i.total_amount || 0),
            0,
          );
          const selectionState: "all" | "partial" | "none" = allOnPageSelected
            ? "all"
            : someOnPageSelected || list.selectedIds.size > 0
              ? "partial"
              : "none";
          const toggleAllOnPage = () => {
            if (allOnPageSelected) list.clearSelection();
            else
              pageData.forEach((i) => {
                if (!list.selectedIds.has(i.id)) list.toggleSelect(i.id);
              });
          };
          const stateLabel: Record<typeof selectionState, string> = {
            all: "تم تحديد كل فواتير الصفحة",
            partial: "تحديد جزئي",
            none: "لم يتم تحديد أي فاتورة",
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
                  className="rounded-xs"
                  checked={allOnPageSelected}
                  aria-label={
                    allOnPageSelected ? "إلغاء تحديد الكل" : "تحديد الكل"
                  }
                  onCheckedChange={toggleAllOnPage}
                  {...(someOnPageSelected && !allOnPageSelected
                    ? { "data-state": "indeterminate" as const }
                    : {})}
                />
                <Badge
                  variant="outline"
                  className={`font-bold ${SURFACE_TONE_CLASS[SELECTION_TONE[selectionState]].badge}`}
                >
                  {stateLabel[selectionState]}
                </Badge>
                <span className="text-sm text-muted-foreground">
                  المحدد:{" "}
                  <strong className="text-foreground">
                    {list.selectedIds.size}
                  </strong>{" "}
                  من <span className="font-medium">{list.totalCount}</span>
                </span>
                {list.selectedIds.size > 0 && (
                  <span className="flex items-center gap-2 border-r pe-3 text-sm text-muted-foreground">
                    إجمالي المحدد:{" "}
                    <strong className="text-success-text">
                      {formatCurrency(selectedTotal)}
                    </strong>
                  </span>
                )}
              </div>
              <div className="flex flex-wrap items-center gap-2">
                <Button
                  size="sm"
                  variant="outline"
                  onClick={toggleAllOnPage}
                  disabled={pageData.length === 0}
                >
                  {allOnPageSelected ? "إلغاء تحديد الصفحة" : "تحديد الصفحة"}
                </Button>
                <Button
                  size="sm"
                  variant="outline"
                  onClick={list.selectAllFiltered}
                  disabled={list.isSelectingAll || list.totalCount === 0}
                  title={
                    list.debouncedSearch
                      ? "تحديد كل الفواتير المطابقة للبحث"
                      : "تحديد كل الفواتير المعروضة"
                  }
                >
                  {list.isSelectingAll && (
                    <Loader2 className="h-4 w-4 ms-2 animate-spin" />
                  )}
                  تحديد كل المعروض ({list.totalCount})
                </Button>
                <Button
                  size="sm"
                  variant="outline"
                  onClick={() => {
                    const first = selectedInvoices[0];
                    if (first) setPaymentInvoice(first);
                  }}
                  disabled={selectedInvoices.length !== 1}
                  title={
                    selectedInvoices.length === 1
                      ? "تحصيل الفاتورة المحددة"
                      : "التحصيل متاح لفاتورة واحدة"
                  }
                >
                  <HandCoins className="h-4 w-4 ms-1" aria-hidden />
                  تحصيل المحدد
                </Button>
                <>
                  <ExportWithTemplateButton
                    section="invoices"
                    sectionLabel="الفواتير المحددة"
                    data={selectedInvoices}
                    columns={[
                      { key: "invoice_number", label: "رقم الفاتورة" },
                      { key: "customers.name", label: "العميل" },
                      { key: "total_amount", label: "الإجمالي" },
                      { key: "paid_amount", label: "المدفوع" },
                      { key: "payment_status", label: "حالة الدفع" },
                      { key: "created_at", label: "التاريخ" },
                    ]}
                  />
                  <Button
                    size="sm"
                    variant={list.selectedIds.size > 0 ? "default" : "outline"}
                    onClick={() => setBulkPreviewOpen(true)}
                    loading={list.isBulkPrinting}
                    disabled={list.selectedIds.size === 0}
                  >
                    <FileText className="h-4 w-4 ms-2" />
                    معاينة وطباعة PDF
                  </Button>
                </>
                {list.selectedIds.size > 0 && (
                  <Button
                    size="sm"
                    variant="ghost"
                    onClick={list.clearSelection}
                  >
                    <X className="h-4 w-4 ms-1" />
                    إلغاء التحديد
                  </Button>
                )}
              </div>
            </div>
          );
        })()}
        <Card className="overflow-hidden">
          <CardContent className="p-0">{renderTableView()}</CardContent>
        </Card>
      </>

      {pendingDelete && (
        <InvoiceDeleteUndoBar
          label={pendingDelete.number}
          secondsLeft={deleteSecondsLeft}
          windowSeconds={DELETE_WINDOW_SECONDS}
          onUndo={undoDelete}
        />
      )}

      <InvoiceFormDialog
        open={list.dialogOpen}
        onOpenChange={(open) => {
          list.setDialogOpen(open);
          if (!open) list.setPrefillCustomerId(undefined);
        }}
        invoice={list.selectedInvoice}
        prefillCustomerId={list.prefillCustomerId}
      />
      <PaymentFormDialog
        open={paymentInvoice !== null}
        onOpenChange={(open) => {
          if (!open) setPaymentInvoice(null);
        }}
        prefillCustomerId={paymentInvoice?.customer_id}
        prefillInvoiceId={paymentInvoice?.id}
      />
      <InvoiceQuickView
        invoice={quickInvoice}
        open={quickInvoice !== null}
        onOpenChange={(open) => {
          if (!open) setQuickInvoice(null);
        }}
        onOpenFull={(id) => {
          setQuickInvoice(null);
          navigate(`/invoices/${id}`);
        }}
        onPrint={(id) => {
          setQuickInvoice(null);
          list.setPrintInvoiceId(id);
          list.setPrintDialogOpen(true);
        }}
        onRecordPayment={(invoice) => {
          setQuickInvoice(null);
          setPaymentInvoice(invoice);
        }}
        paymentStatusLabels={paymentStatusLabels}
        paymentStatusColors={paymentStatusColors}
        approvalStatusLabels={approvalStatusLabels}
      />
      <ShortcutsHelp
        open={helpOpen}
        onOpenChange={setHelpOpen}
        shortcuts={SHORTCUTS}
      />
      {list.printInvoiceId && (
        <InvoicePrintView
          invoiceId={list.printInvoiceId}
          open={list.printDialogOpen}
          onOpenChange={list.setPrintDialogOpen}
        />
      )}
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
