import { formatDate, formatNumber } from "@/lib/format";
import { memo, type ReactNode } from "react";
import { Crown, MessageCircle, FileText, CreditCard, Edit2 } from "@/ui/icons";
import { Checkbox } from "@/components/ui/checkbox";
import { Button } from "@/components/ui/button";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import CustomerAvatar from "@/components/customers/shared/CustomerAvatar";
import { HighlightText } from "@/components/shared/HighlightText";
import { isRowActivationTarget } from "@/hooks/useListShortcuts";
import { cn } from "@/lib/utils";
import {
  vipLabels,
  typeLabels,
  getBalanceColor,
  vipColors,
} from "@/lib/customerConstants";
import { SURFACE_TONE_CLASS } from "@/ui/composites";
import type { Customer } from "@/lib/customerConstants";
import {
  ColumnFilterHeader,
  type ColumnFilters,
  type FilterOption,
} from "@/components/ui/column-filter";
import { DENSITY_CLASS, type TableLayout } from "@/hooks/useTableLayout";
import { densityRowStyle } from "@/ui/composites";
import { DataTableHeader } from "@/components/ui/data-table-header";
import { CUSTOMER_TABLE_COLUMNS } from "./customerTableColumns";
import { useMoneyVisibility } from "@/hooks/useMoneyVisibility";

/**
 * Customers workspace table (OPA-CUST-001).
 *
 * Presentation only: it renders the customer read model handed to it, emits
 * intents upwards and owns no query, financial or domain behaviour.
 */

const NUMERIC_COLUMNS = new Set(["balance", "credit_limit", "purchases"]);

export interface CustomerTableProps {
  customers: Customer[];
  layout: TableLayout;
  columnFilters: ColumnFilters;
  onColumnFilterChange: (
    key: string,
    filter: ColumnFilters[string] | undefined,
  ) => void;
  searchQuery?: string;
  sortKey: string;
  sortDirection: "asc" | "desc" | null;
  onSort: (dbColumn: string) => void;
  selectedIds: Set<string>;
  onToggleSelect: (id: string, checked: boolean) => void;
  isAllSelected: boolean;
  onToggleSelectAll: (checked: boolean) => void;
  onNavigate: (id: string) => void;
  onEdit?: (customer: Customer) => void;
  onNewInvoice?: (id: string) => void;
  onNewPayment?: (id: string) => void;
  onWhatsApp?: (phone: string) => void;
  onRowHover?: (id: string) => void;
  onRowLeave?: () => void;
  alertCountByCustomer?: Map<string, number>;
  errorCustomerIds?: Set<string>;
  headerTools?: ReactNode;
  filterOptions?: Partial<Record<string, FilterOption[]>>;
  filterOptionsLoading?: boolean;
}

function CustomerTableInner({
  customers,
  layout,
  columnFilters,
  onColumnFilterChange,
  searchQuery,
  sortKey,
  sortDirection,
  onSort,
  selectedIds,
  onToggleSelect,
  isAllSelected,
  onToggleSelectAll,
  onNavigate,
  onEdit,
  onNewInvoice,
  onNewPayment,
  onWhatsApp,
  onRowHover,
  onRowLeave,
  alertCountByCustomer,
  errorCustomerIds,
  headerTools,
  filterOptions = {},
  filterOptionsLoading = false,
}: CustomerTableProps) {
  // Amounts are a field permission: a storekeeper or a read-only observer sees the
  // customer, not his balance, credit limit or purchase totals.
  const { canSeeCustomerMoney } = useMoneyVisibility();
  const moneyColumns = new Set(["balance", "credit_limit", "purchases"]);
  const columns = layout.visibleKeys
    .filter((key) => canSeeCustomerMoney || !moneyColumns.has(key))
    .map((key) => CUSTOMER_TABLE_COLUMNS.find((column) => column.key === key))
    .filter((column): column is (typeof CUSTOMER_TABLE_COLUMNS)[number] =>
      Boolean(column),
    );

  const renderCell = (customer: Customer, key: string) => {
    const balance = Number(customer.current_balance || 0);
    const creditLimit = Number(customer.credit_limit || 0);
    const alertCount = alertCountByCustomer?.get(customer.id) ?? 0;

    switch (key) {
      case "name":
        return (
          <div className="flex items-center gap-2 min-w-0">
            <CustomerAvatar
              name={customer.name}
              imageUrl={customer.image_url}
              customerType={customer.customer_type}
              size="sm"
              shape="circle"
              className="shrink-0"
            />
            <div className="min-w-0">
              <div className="flex items-center gap-1.5">
                <button
                  type="button"
                  onClick={() => onNavigate(customer.id)}
                  className="max-w-full truncate bg-transparent p-0 text-start text-sm font-semibold hover:underline focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary"
                >
                  <HighlightText text={customer.name} query={searchQuery} />
                </button>
                {alertCount > 0 && (
                  <span
                    className="inline-flex items-center justify-center min-w-[16px] h-4 rounded-full bg-destructive/10 text-destructive-text text-3xs font-bold px-1"
                    aria-label={`${alertCount} تنبيه`}
                  >
                    {alertCount}
                  </span>
                )}
              </div>
              {customer.city && (
                <span className="text-2xs text-muted-foreground truncate block">
                  {customer.city}
                </span>
              )}
            </div>
          </div>
        );
      case "type":
        return (
          <span className="text-xs">
            {typeLabels[customer.customer_type] || customer.customer_type}
          </span>
        );
      case "vip":
        return customer.vip_level && customer.vip_level !== "regular" ? (
          <span
            className={cn(
              "inline-flex items-center gap-0.5 text-3xs font-semibold px-1.5 py-0.5 rounded-full",
              vipColors[customer.vip_level],
            )}
          >
            <Crown className="h-2.5 w-2.5" aria-hidden />
            {vipLabels[customer.vip_level]}
          </span>
        ) : (
          <span className="text-muted-foreground">—</span>
        );
      case "phone":
        return customer.phone ? (
          <span dir="ltr" className="text-xs tabular-nums">
            <HighlightText text={customer.phone} query={searchQuery} />
          </span>
        ) : (
          <span className="text-muted-foreground">—</span>
        );
      case "email":
        return customer.email ? (
          <span dir="ltr" className="text-xs truncate block max-w-[180px]">
            <HighlightText text={customer.email} query={searchQuery} />
          </span>
        ) : (
          <span className="text-muted-foreground">—</span>
        );
      case "tax_number":
        return customer.tax_number ? (
          <span dir="ltr" className="text-xs tabular-nums">
            <HighlightText text={customer.tax_number} query={searchQuery} />
          </span>
        ) : (
          <span className="text-muted-foreground">—</span>
        );
      case "contact_person":
        return customer.contact_person ? (
          <span className="text-xs truncate block max-w-[160px]">
            {customer.contact_person}
          </span>
        ) : (
          <span className="text-muted-foreground">—</span>
        );
      case "governorate":
        return customer.governorate ? (
          <span className="text-xs">{customer.governorate}</span>
        ) : (
          <span className="text-muted-foreground">—</span>
        );
      case "city":
        return customer.city ? (
          <span className="text-xs">{customer.city}</span>
        ) : (
          <span className="text-muted-foreground">—</span>
        );
      case "balance":
        return (
          <span
            className={cn(
              "font-bold text-sm tabular-nums",
              getBalanceColor(balance),
            )}
          >
            {formatNumber(balance)}
          </span>
        );
      case "credit_limit":
        return (
          <span className="text-xs tabular-nums">
            {creditLimit > 0 ? formatNumber(creditLimit) : "—"}
          </span>
        );
      case "purchases":
        return (
          <span className="text-xs tabular-nums">
            {formatNumber(Number(customer.total_purchases_cached || 0))}
          </span>
        );
      case "last_activity":
        return (
          <span className="text-2xs text-muted-foreground whitespace-nowrap">
            {customer.last_activity_at
              ? formatDate(customer.last_activity_at)
              : "—"}
          </span>
        );
      case "created_at":
        return (
          <span className="text-2xs text-muted-foreground whitespace-nowrap">
            {formatDate(customer.created_at)}
          </span>
        );
      case "status": {
        const isActive = customer.is_active !== false;
        return (
          <span
            className={cn(
              "inline-flex items-center gap-1 text-2xs font-medium px-2 py-0.5 rounded-full",
              isActive
                ? SURFACE_TONE_CLASS.success.soft
                : SURFACE_TONE_CLASS.neutral.soft,
            )}
          >
            <span
              className={cn(
                "h-1.5 w-1.5 rounded-full",
                isActive ? "bg-success" : "bg-muted-foreground/50",
              )}
              aria-hidden
            />
            {isActive ? "نشط" : "غير نشط"}
          </span>
        );
      }
      default:
        return null;
    }
  };

  return (
    <div className="w-full overflow-hidden rounded-md border border-border">
      {/* G1 fix: the stats strip is the table's header band but must not scroll
          horizontally with wide column sets — it stays pinned to the visible width. */}
      {headerTools && (
        <div
          className="border-b border-border bg-muted/30 px-3 py-2"
          role="group"
          aria-label="تصفية سريعة لقائمة العملاء"
        >
          {headerTools}
        </div>
      )}
      <div
        className="w-full overflow-auto"
        style={layout.bodyHeight ? { maxHeight: layout.bodyHeight } : undefined}
      >
        <Table className={DENSITY_CLASS[layout.density]}>
          <caption className="sr-only">قائمة العملاء</caption>
          <TableHeader className="sticky top-0 z-10 bg-card shadow-[inset_0_-1px_0_hsl(var(--border))]">
            <TableRow>
              <TableHead className="w-10">
                <Checkbox
                  checked={isAllSelected}
                  onCheckedChange={(checked) => onToggleSelectAll(!!checked)}
                  aria-label="تحديد كل العملاء المعروضين"
                />
              </TableHead>
              {columns.map((column) => (
                <ColumnFilterHeader
                  key={column.key}
                  label={column.label}
                  sortKey={column.sortKey}
                  sortConfig={
                    sortDirection
                      ? { key: sortKey, direction: sortDirection }
                      : undefined
                  }
                  onSort={column.sortKey ? onSort : undefined}
                  filterKey={
                    column.filterable === false ? undefined : column.key
                  }
                  filterKind={column.kind}
                  options={filterOptions[column.key] ?? column.options}
                  optionsLoading={
                    filterOptionsLoading &&
                    (column.key === "name" || column.key === "city")
                  }
                  value={columnFilters[column.key]}
                  onChange={onColumnFilterChange}
                  width={layout.widths[column.key]}
                  onResize={layout.setWidth}
                  onAutoFit={layout.autoFitWidth}
                  className={column.numeric ? "text-end" : undefined}
                />
              ))}
              <DataTableHeader label="إجراءات" className="w-40 text-end" />
            </TableRow>
          </TableHeader>
          <TableBody>
            {customers.map((customer) => {
              const selected = selectedIds.has(customer.id);
              return (
                <TableRow
                  key={customer.id}
                  data-state={selected ? "selected" : undefined}
                  onClick={(e) => {
                    if (isRowActivationTarget(e.target))
                      onNavigate(customer.id);
                  }}
                  onMouseEnter={() => onRowHover?.(customer.id)}
                  onMouseLeave={() => onRowLeave?.()}
                  style={densityRowStyle(layout.density)}
                  className={cn(
                    "cursor-pointer group",
                    customer.is_active === false && "opacity-70",
                    errorCustomerIds?.has(customer.id) && "bg-destructive/5",
                  )}
                >
                  <TableCell>
                    <Checkbox
                      checked={selected}
                      onCheckedChange={(checked) =>
                        onToggleSelect(customer.id, !!checked)
                      }
                      aria-label={`تحديد ${customer.name}`}
                    />
                  </TableCell>
                  {columns.map((column) => (
                    <TableCell
                      key={column.key}
                      className={cn(
                        NUMERIC_COLUMNS.has(column.key) && "text-end",
                      )}
                    >
                      {renderCell(customer, column.key)}
                    </TableCell>
                  ))}
                  <TableCell>
                    <div className="flex items-center justify-end gap-0.5 opacity-80 group-hover:opacity-100 focus-within:opacity-100 transition-opacity">
                      {onNewInvoice && (
                        <Button
                          variant="ghost"
                          size="icon"
                          className="h-9 w-9"
                          aria-label={`فاتورة جديدة لـ${customer.name}`}
                          onClick={() => onNewInvoice(customer.id)}
                        >
                          <FileText className="h-3.5 w-3.5" />
                        </Button>
                      )}
                      {onNewPayment && (
                        <Button
                          variant="ghost"
                          size="icon"
                          className="h-9 w-9"
                          aria-label={`تسجيل دفعة لـ${customer.name}`}
                          onClick={() => onNewPayment(customer.id)}
                        >
                          <CreditCard className="h-3.5 w-3.5" />
                        </Button>
                      )}
                      {customer.phone && onWhatsApp && (
                        <Button
                          variant="ghost"
                          size="icon"
                          className="h-9 w-9"
                          aria-label={`واتساب ${customer.name}`}
                          onClick={() => onWhatsApp(customer.phone!)}
                        >
                          <MessageCircle
                            className={cn(
                              "h-3.5 w-3.5",
                              SURFACE_TONE_CLASS.success.text,
                            )}
                          />
                        </Button>
                      )}
                      {onEdit && (
                        <Button
                          variant="ghost"
                          size="icon"
                          className="h-9 w-9"
                          aria-label={`تعديل ${customer.name}`}
                          onClick={() => onEdit(customer)}
                        >
                          <Edit2 className="h-3.5 w-3.5" />
                        </Button>
                      )}
                    </div>
                  </TableCell>
                </TableRow>
              );
            })}
          </TableBody>
        </Table>
      </div>
    </div>
  );
}

export const CustomerTable = memo(CustomerTableInner);
