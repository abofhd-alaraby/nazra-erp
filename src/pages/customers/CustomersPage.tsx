import { useState, useEffect, useCallback, useRef, useMemo } from "react";
import { useNavigate } from "@/lib/router-compat";
import { toast } from "sonner";
import {
  Keyboard,
  Loader2,
  SlidersHorizontal,
  Trash2,
  Crown,
  X,
} from "@/ui/icons";
import { Button } from "@/components/ui/button";
import { useAuth } from "@/hooks/useAuth";
import { usePermissions } from "@/hooks/usePermissions";
import { useResponsiveView } from "@/hooks/useResponsiveView";
import { usePersistentState } from "@/hooks/usePersistentState";
import { useCustomerFilters } from "@/hooks/customers";
import { useCustomerList } from "@/hooks/customers/useCustomerList";
import { useInfiniteCustomers } from "@/hooks/customers/useInfiniteCustomers";
import { useCustomerMutations } from "@/hooks/customers/useCustomerMutations";
import { useBulkSelection } from "@/hooks/customers/useBulkSelection";
import { storeCustomerNavIds } from "@/hooks/customers/useCustomerNavigation";
import { useCustomerAlerts, type AlertType } from "@/hooks/useCustomerAlerts";
import { useAlertNotifier } from "@/hooks/useAlertNotifier";
import { useCustomerExport } from "@/hooks/customers/useCustomerExport";
import { PageWrapper } from "@/components/shared/PageWrapper";
import type { Customer } from "@/lib/customerConstants";
import { CustomerAlertsBanner } from "@/components/customers/alerts/CustomerAlertsBanner";
import { CustomerAlertsMobileTrigger } from "@/components/customers/alerts/CustomerAlertsMobileTrigger";

// Sub-components
import { CustomerMobileView } from "@/components/customers/list/CustomerMobileView";
import { CustomerStatsBar } from "@/components/customers/list/CustomerStatsBar";
import { CustomerFiltersBar } from "@/components/customers/filters/CustomerFiltersBar";
import { CustomerListSkeleton } from "@/components/customers/list/CustomerListSkeleton";
import {
  CustomerDialogManager,
  type DialogManagerHandle,
} from "@/components/customers/dialogs/CustomerDialogManager";
import { CustomerPageHeader } from "@/components/customers/list/CustomerPageHeader";
import { CustomerFilterDrawer } from "@/components/customers/filters/CustomerFilterDrawer";
import { CustomerEmptyState } from "@/components/customers/list/CustomerEmptyState";
import { CustomerErrorState } from "@/components/customers/list/CustomerErrorState";
import { CustomerQuickAddDialog } from "@/components/customers/dialogs/CustomerQuickAddDialog";
import { CustomerExportDialog } from "@/components/customers/dialogs/CustomerExportDialog";
import { CustomerSavedViews } from "@/components/customers/list/CustomerSavedViews";
import { egyptGovernorates } from "@/lib/egyptLocations";
import { LiveRegion } from "@/components/shared/LiveRegion";
import { useCustomerLayoutPrefs } from "@/hooks/customers/useCustomerLayoutPrefs";
import { CustomerLayoutCustomizer } from "@/components/customers/list/CustomerLayoutCustomizer";
import { CollapsedSummaryBar } from "@/components/customers/list/CollapsedSummaryBar";
import { CustomerTable } from "@/components/customers/list/CustomerTable";
import { useListShortcuts } from "@/hooks/useListShortcuts";
import { ShortcutsHelp } from "@/components/shared/ShortcutsHelp";
import { DataTableToolbar } from "@/components/table/DataTableToolbar";
import { ActiveFiltersBar } from "@/components/table/ActiveFiltersBar";
import { TableViewOptions } from "@/components/table/TableViewOptions";
import { useTableLayout } from "@/hooks/useTableLayout";
import { CustomerSearchPreview } from "@/components/customers/filters/CustomerSearchPreview";
import {
  CUSTOMER_COLUMN_KEYS,
  CUSTOMER_COLUMN_LABELS,
  CUSTOMER_DEFAULT_COLUMNS,
  CUSTOMER_FILTER_META,
} from "@/components/customers/list/customerTableColumns";
import type { ColumnFilters } from "@/components/ui/column-filter";
import {
  URL_KEYS,
  decodeSortParam,
  encodeSortParam,
  normalizeCustomerWorkspaceState,
  normalizeViewId,
  type CustomerWorkspaceStateV1,
} from "@/lib/customers/workspaceState";

/** Presentation-only shortcut reference for the customers workspace. */
const CUSTOMER_SHORTCUTS = [
  { keys: "/", description: "الانتقال إلى البحث" },
  { keys: "N", description: "عميل جديد" },
  { keys: "R", description: "تحديث القائمة" },
  { keys: "Esc", description: "إغلاق النوافذ أو إلغاء التحديد" },
  { keys: "؟", description: "عرض الاختصارات" },
];

const CustomersPage = () => {
  const navigate = useNavigate();
  const { userRole, user } = useAuth();
  const { hasPermission } = usePermissions();
  const { isMobile } = useResponsiveView();
  const [alertFilterType, setAlertFilterType] = useState<AlertType | null>(
    null,
  );
  const {
    alerts,
    alertsByType,
    totalAlerts,
    alertCountByCustomer,
    errorCustomerIds,
    alertsError,
    refetchAlerts,
  } = useCustomerAlerts();
  useAlertNotifier(alerts, user?.id);
  const dialogRef = useRef<DialogManagerHandle>(null);

  const filters = useCustomerFilters();
  const [quickAddOpen, setQuickAddOpen] = useState(false);
  const [exportDialogOpen, setExportDialogOpen] = useState(false);

  const tableLayoutOptions = useMemo(
    () => ({
      defaultVisibleKeys: CUSTOMER_DEFAULT_COLUMNS,
      legacyVisibleStorageKey: "customer-visible-columns",
    }),
    [],
  );
  const tableLayout = useTableLayout(
    "customers",
    CUSTOMER_COLUMN_KEYS,
    tableLayoutOptions,
  );

  // Layout preferences (show/hide sections above the list — persisted per device)
  const layout = useCustomerLayoutPrefs();

  useEffect(() => {
    const action = filters.searchParams.get("action");
    if (action === "new" || action === "create") {
      // A deep link must not open a form the person cannot submit.
      if (!hasPermission("customers", "create")) return;
      dialogRef.current?.openAdd();
      filters.patchUrl((next) => next.delete("action"));
    }
    // hasPermission belongs here: it is false while the permissions are still
    // loading, so without it the link is dropped on the first render and the
    // effect never runs again once they arrive.
  }, [filters.searchParams, filters.setSearchParams, hasPermission]);

  const canCreate = hasPermission("customers", "create");
  const canEdit = hasPermission("customers", "edit");
  const canDelete = hasPermission("customers", "delete");

  const [sortConfig, setSortConfig] = usePersistentState<{
    key: string;
    direction: "asc" | "desc" | null;
  }>("customers_sort", { key: "", direction: null });
  // B1 — URL sort wins over the persisted preference on first render (validated).
  const urlSortAppliedRef = useRef(false);
  useEffect(() => {
    if (urlSortAppliedRef.current) return;
    urlSortAppliedRef.current = true;
    const fromUrl = decodeSortParam(filters.searchParams.get(URL_KEYS.sort));
    if (
      fromUrl &&
      (fromUrl.key !== sortConfig.key ||
        fromUrl.direction !== sortConfig.direction)
    )
      setSortConfig(fromUrl);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);
  const [activeViewId, setActiveViewId] = useState<string | null>(() =>
    normalizeViewId(filters.searchParams.get(URL_KEYS.view)),
  );
  // Clearing all filters also detaches the active saved view, so it can't be
  // overwritten with an empty state via "حفظ التعديل".
  const handleClearAll = useCallback(() => {
    filters.clearAllFilters();
    setActiveViewId(null);
  }, [filters]);
  // Keep sort + active view in the shareable URL without touching other params.
  const { patchUrl } = filters;
  useEffect(() => {
    if (!urlSortAppliedRef.current) return;
    const sortParam = encodeSortParam(sortConfig);
    patchUrl((next) => {
      if (sortParam) next.set(URL_KEYS.sort, sortParam);
      else next.delete(URL_KEYS.sort);
      if (activeViewId) next.set(URL_KEYS.view, activeViewId);
      else next.delete(URL_KEYS.view);
    });
  }, [sortConfig, activeViewId, patchUrl]);
  /** Column header: asc -> desc -> default. */
  const handleHeaderSort = useCallback(
    (key: string) => {
      setSortConfig(
        (() => {
          const current = sortConfig;
          if (current.key === key) {
            if (current.direction === "asc")
              return { key, direction: "desc" as const };
            if (current.direction === "desc")
              return { key: "", direction: null as null };
          }
          return { key, direction: "asc" as const };
        })(),
      );
    },
    [sortConfig, setSortConfig],
  );

  const [quickFilter, setQuickFilter] = usePersistentState<string | null>(
    "customers_quick_filter",
    null,
  );

  const resetAllQuickFilters = useCallback(() => {
    filters.setStatusFilter("all");
    filters.setVipFilter("all");
    filters.setTypeFilter("all");
  }, [filters]);

  const handleQuickFilter = useCallback(
    (filterId: string | null) => {
      // Quick filters replace the manual status/VIP/type filters — make that visible
      // instead of resetting the user's own filters silently.
      const hadManualFilters =
        filters.statusFilter !== "all" ||
        filters.vipFilter !== "all" ||
        filters.typeFilter !== "all";
      if (filterId && hadManualFilters) {
        toast.info("الفلتر السريع استبدل فلاتر الحالة والنوع وVIP اليدوية");
      }
      setQuickFilter(filterId);
      resetAllQuickFilters();
      if (filterId === "active") filters.setStatusFilter("active");
      else if (filterId === "inactive") filters.setStatusFilter("inactive");
      else if (filterId === "vip") filters.setVipFilter("non-regular");
      else if (filterId === "companies") filters.setTypeFilter("company");
      else if (filterId === "individuals") filters.setTypeFilter("individual");
      else if (filterId === "debtors") filters.setStatusFilter("debtors");
      else if (filterId === "farms") filters.setTypeFilter("farm");
    },
    [filters, resetAllQuickFilters],
  );

  const workspaceState = useMemo<CustomerWorkspaceStateV1>(
    () =>
      normalizeCustomerWorkspaceState({
        version: 1,
        ...filters.snapshot,
        sort: sortConfig,
        activeViewId: null,
      }),
    [filters.snapshot, sortConfig],
  );

  const handleApplyView = useCallback(
    (state: CustomerWorkspaceStateV1, viewId: string) => {
      filters.applyState(state);
      setSortConfig(state.sort);
      setQuickFilter(null);
      setActiveViewId(viewId);
    },
    [filters, setSortConfig, setQuickFilter],
  );

  const pageSize = isMobile ? 12 : 20;

  const {
    currentPage,
    allData: allCustomersRaw,
    hasNextPage,
    isFetchingNextPage,
    handleLoadMore,
    desktopSentinelRef,
    feedPage,
  } = useInfiniteCustomers({
    pageSize,
    isMobile,
    resetDeps: [
      filters.debouncedSearch,
      filters.typeFilter,
      filters.vipFilter,
      filters.governorateFilter,
      filters.statusFilter,
      filters.categoryFilter,
      filters.noCommDays,
      filters.inactiveDays,
      JSON.stringify(filters.columnFilters.filters),
      sortConfig.key,
      sortConfig.direction,
    ],
  });

  const list = useCustomerList({
    debouncedSearch: filters.debouncedSearch,
    typeFilter: filters.typeFilter,
    vipFilter: filters.vipFilter,
    governorateFilter: filters.governorateFilter,
    statusFilter: filters.statusFilter,
    categoryFilter: filters.categoryFilter,
    noCommDays: filters.noCommDays,
    inactiveDays: filters.inactiveDays,
    columnFilters: filters.columnFilters.filters,
    currentPage,
    pageSize,
    sortConfig,
  });

  const displayedFilters = useMemo<ColumnFilters>(
    () => ({
      ...filters.columnFilters.filters,
      ...(filters.typeFilter !== "all"
        ? { type: { kind: "options", values: [filters.typeFilter] } }
        : {}),
      ...(filters.vipFilter !== "all"
        ? {
            vip: {
              kind: "options",
              values:
                filters.vipFilter === "non-regular"
                  ? ["silver", "gold", "platinum"]
                  : [filters.vipFilter],
            },
          }
        : {}),
      ...(filters.governorateFilter !== "all"
        ? {
            governorate: {
              kind: "options",
              values: [filters.governorateFilter],
            },
          }
        : {}),
      ...(filters.statusFilter !== "all"
        ? {
            [filters.statusFilter === "debtors" ? "balance" : "status"]:
              filters.statusFilter === "debtors"
                ? { kind: "number", operator: "gt", from: "0" }
                : {
                    kind: "options",
                    values: [
                      filters.statusFilter === "active" ? "true" : "false",
                    ],
                  },
          }
        : {}),
      ...(filters.categoryFilter !== "all"
        ? {
            category: {
              kind: "text",
              text: filters.categoryFilter,
              operator: "equals",
            },
          }
        : {}),
      ...(filters.noCommDays
        ? {
            noComm: {
              kind: "number",
              operator: "gt",
              from: filters.noCommDays,
            },
          }
        : {}),
      ...(filters.inactiveDays
        ? {
            inactive: {
              kind: "number",
              operator: "gt",
              from: filters.inactiveDays,
            },
          }
        : {}),
    }),
    [
      filters.columnFilters.filters,
      filters.typeFilter,
      filters.vipFilter,
      filters.governorateFilter,
      filters.statusFilter,
      filters.categoryFilter,
      filters.noCommDays,
      filters.inactiveDays,
    ],
  );

  const displayedFilterMeta = useMemo(
    () => ({
      ...CUSTOMER_FILTER_META,
      name: { ...CUSTOMER_FILTER_META.name, options: list.filterOptions.name },
      city: { ...CUSTOMER_FILTER_META.city, options: list.filterOptions.city },
      category: { label: "الفئة" },
      noComm: { label: "بدون تواصل منذ (أيام)" },
      inactive: { label: "بدون نشاط منذ (أيام)" },
    }),
    [list.filterOptions.city, list.filterOptions.name],
  );

  const removeDisplayedFilter = useCallback(
    (key: string) => {
      if (filters.columnFilters.filters[key]) {
        filters.columnFilters.removeFilter(key);
        return;
      }
      const legacyKey: Record<string, string> = {
        type: "type",
        vip: "vip",
        governorate: "gov",
        status: "status",
        balance: "status",
        category: "cat",
        noComm: "noComm",
        inactive: "inactive",
      };
      const target = legacyKey[key];
      if (target) filters.clearFilter(target);
    },
    [filters],
  );

  // Feed page data into the infinite scroll accumulator
  useEffect(() => {
    feedPage(list.customers, list.totalCount);
  }, [list.customers, list.totalCount, feedPage]);

  // Filter by alert type when a badge is clicked
  const allCustomers = useMemo(() => {
    if (!alertFilterType) return allCustomersRaw;
    const typeAlerts = alertsByType.get(alertFilterType);
    if (!typeAlerts?.length) return allCustomersRaw;
    const ids = new Set(typeAlerts.map((a) => a.customerId));
    return allCustomersRaw.filter((c) => ids.has(c.id));
  }, [allCustomersRaw, alertFilterType, alertsByType]);

  const mutations = useCustomerMutations({
    filterKey: list.filterKey,
    currentPage,
    sortConfig,
  });

  // Bulk selection
  const bulk = useBulkSelection(allCustomers);

  // OPA-CUST-002: never carry a selection across a filter/search/sort change —
  // bulk actions must only ever target rows the user can currently see.
  const clearSelection = bulk.clearSelection;
  useEffect(() => {
    clearSelection();
  }, [
    clearSelection,
    filters.debouncedSearch,
    filters.typeFilter,
    filters.vipFilter,
    filters.governorateFilter,
    filters.statusFilter,
    filters.categoryFilter,
    filters.noCommDays,
    filters.inactiveDays,
    filters.columnFilters.filters,
    sortConfig.key,
    sortConfig.direction,
    alertFilterType,
  ]);

  const handleNavigateToCustomer = useCallback(
    (customerId: string) => {
      storeCustomerNavIds(allCustomers.map((c) => c.id));
      navigate(`/customers/${customerId}`);
    },
    [allCustomers, navigate],
  );

  const handleEdit = useCallback((customer: Customer) => {
    dialogRef.current?.openEdit(customer);
  }, []);
  const handleAdd = useCallback(() => {
    setQuickAddOpen(true);
  }, []);
  const handleAddAdvanced = useCallback(() => {
    dialogRef.current?.openAdd();
  }, []);
  const handleDeleteRequest = useCallback((id: string) => {
    dialogRef.current?.confirmDelete(id);
  }, []);
  const handleDeleteConfirm = useCallback(
    (id: string) => {
      mutations.deleteMutation.mutate(id);
    },
    [mutations.deleteMutation],
  );
  const handleNewInvoice = useCallback(
    (customerId: string) => {
      navigate("/invoices", { state: { prefillCustomerId: customerId } });
    },
    [navigate],
  );
  const handleWhatsApp = useCallback((phone: string) => {
    window.open(`https://wa.me/${phone.replace(/\D/g, "")}`, "_blank");
  }, []);
  const handleNewPayment = useCallback(
    (customerId: string) => {
      navigate("/payments", { state: { prefillCustomerId: customerId } });
    },
    [navigate],
  );
  const handleRefresh = async () => {
    await list.refetch();
  };

  // Advanced export handler (extracted to hook)
  const { handleExport: handleAdvancedExport } = useCustomerExport({
    filters: {
      debouncedSearch: filters.debouncedSearch,
      typeFilter: filters.typeFilter,
      vipFilter: filters.vipFilter,
      governorateFilter: filters.governorateFilter,
      statusFilter: filters.statusFilter,
      noCommDays: filters.noCommDays ? Number(filters.noCommDays) : undefined,
      inactiveDays: filters.inactiveDays
        ? Number(filters.inactiveDays)
        : undefined,
    },
    sortConfig,
  });

  const filteredCount = list.totalCount;
  const totalStatsCount = list.stats.total;

  // Keyboard ownership (OPA-CUST-001 / C2) — presentation only.
  const [shortcutsOpen, setShortcutsOpen] = useState(false);
  const focusSearch = useCallback(() => {
    const input =
      document.querySelector<HTMLInputElement>(
        "#customers-search-region input",
      ) ??
      document.querySelector<HTMLInputElement>("[data-customers-search] input");
    input?.focus();
    input?.select();
  }, []);
  const handleEscape = useCallback(() => {
    if (shortcutsOpen) {
      setShortcutsOpen(false);
      return;
    }
    if (filters.filterDrawerOpen) return; // the drawer closes itself first
    if (bulk.hasSelection) bulk.clearSelection();
  }, [shortcutsOpen, filters.filterDrawerOpen, bulk]);
  useListShortcuts({
    onFocusSearch: focusSearch,
    onNew: canCreate ? handleAdd : undefined,
    onRefresh: () => {
      void list.refetch();
    },
    onEscape: handleEscape,
    onToggleHelp: () => setShortcutsOpen((o) => !o),
  });

  // Announce sort + filter changes for screen readers
  const sortLabelMap: Record<string, string> = {
    created_at: "تاريخ الإنشاء",
    name: "الاسم",
    current_balance: "الرصيد",
    last_activity_at: "آخر نشاط",
  };
  const liveMessage = useMemo(() => {
    if (list.isLoading) return "";
    const parts: string[] = [];
    const sortLabel = sortLabelMap[sortConfig.key] || sortLabelMap.created_at;
    // Default (no explicit direction) resolves to descending in the data layer.
    const dirLabel = sortConfig.direction === "asc" ? "تصاعدي" : "تنازلي";
    parts.push(`تم ترتيب القائمة حسب ${sortLabel} ${dirLabel}.`);
    if (filters.activeFiltersCount > 0 || filters.debouncedSearch) {
      parts.push(
        `تم تطبيق ${filters.activeFiltersCount} فلتر، النتائج: ${filteredCount} عميل.`,
      );
    } else {
      parts.push(`عرض ${filteredCount} عميل.`);
    }
    return parts.join(" ");
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [
    sortConfig.key,
    sortConfig.direction,
    filters.activeFiltersCount,
    filters.debouncedSearch,
    filteredCount,
    list.isLoading,
  ]);

  return (
    <PageWrapper title="العملاء">
      <div className="space-y-4 md:space-y-5">
        <LiveRegion message={liveMessage} />
        <CustomerPageHeader
          isMobile={isMobile}
          canEdit={canEdit}
          exportAllLoading={false}
          onAdd={handleAdd}
          onDuplicates={() => dialogRef.current?.openDuplicates()}
          onMerge={() => dialogRef.current?.openMerge()}
          onImport={() => dialogRef.current?.openImport()}
          onExportAll={() => setExportDialogOpen(true)}
          totalCount={totalStatsCount}
          filteredCount={
            filteredCount !== totalStatsCount ? filteredCount : undefined
          }
          searchQuery={filters.searchQuery}
          onSearchChange={filters.setSearchQuery}
          mobileTitleSlot={
            isMobile && totalAlerts > 0 ? (
              <CustomerAlertsMobileTrigger
                alertsByType={alertsByType}
                totalAlerts={totalAlerts}
                onFilterByType={setAlertFilterType}
              />
            ) : undefined
          }
          layoutCustomizerSlot={
            <CustomerLayoutCustomizer
              layout={layout}
              isMobile={isMobile}
              trigger={
                isMobile ? (
                  <button
                    type="button"
                    className="flex items-center justify-center h-10 w-10 rounded-xl border border-border bg-card text-muted-foreground hover:bg-accent transition-colors"
                    aria-label="تخصيص العرض"
                    title="تخصيص ما يظهر فوق القائمة"
                  >
                    {layout.prefs.compact ? (
                      <span className="text-3xs font-bold">عرض</span>
                    ) : (
                      <span className="text-3xs font-bold">طي</span>
                    )}
                  </button>
                ) : (
                  <Button
                    variant="outline"
                    size="sm"
                    aria-label="تخصيص العرض"
                    title="تخصيص ما يظهر فوق القائمة"
                  >
                    {layout.prefs.compact ? "إظهار الأدوات" : "تخصيص العرض"}
                  </Button>
                )
              }
            />
          }
        />

        {/* Compact mode: thin summary bar that lets the user re-open everything */}
        {layout.prefs.compact && (
          <CollapsedSummaryBar
            filteredCount={filteredCount}
            totalCount={totalStatsCount}
            hasActiveFilters={
              filters.activeFiltersCount > 0 || !!filters.debouncedSearch
            }
            sortLabel={
              (
                {
                  created_at: "الأحدث",
                  last_activity_at: "آخر نشاط",
                  current_balance: "الأعلى مديونية",
                  vip_level: "VIP",
                } as Record<string, string>
              )[sortConfig.key || "created_at"]
            }
            onExpand={() => layout.setCompact(false)}
          />
        )}

        {isMobile && layout.isMobileVisible("stats") && (
          <CustomerStatsBar
            stats={list.stats}
            isMobile={isMobile}
            activeFilter={quickFilter}
            onFilterChange={handleQuickFilter}
          />
        )}

        {/* Alerts failed: say so instead of leaving an empty alert area. A missing
          credit-limit warning must never look like a customer who is fine. */}
        {alertsError && (
          <div className="mx-1 my-2 flex items-center justify-between gap-3 rounded-lg border border-destructive/30 bg-destructive/5 px-3 py-2">
            <p className="text-xs font-medium text-destructive">
              مقدرناش نجيب تنبيهات العملاء — التنبيهات مش معروضة دلوقتي
            </p>
            <Button
              size="sm"
              variant="outline"
              className="h-7 text-xs shrink-0"
              onClick={refetchAlerts}
            >
              إعادة المحاولة
            </Button>
          </div>
        )}

        {/* Alert Banner - Desktop */}
        {!isMobile && layout.isDesktopVisible("alerts") && (
          <CustomerAlertsBanner
            alertsByType={alertsByType}
            totalAlerts={totalAlerts}
            onFilterByType={setAlertFilterType}
            activeFilterType={alertFilterType}
          />
        )}

        {isMobile && layout.isMobileVisible("filters") && (
          <div
            id="customers-search-region"
            className="sticky top-0 z-20 bg-background/95 backdrop-blur supports-[backdrop-filter]:bg-background/80 py-2 -mx-1 px-1"
          >
            <CustomerFiltersBar
              searchQuery={filters.searchQuery}
              onSearchChange={filters.setSearchQuery}
              typeFilter={filters.typeFilter}
              onTypeChange={(v) => {
                filters.setTypeFilter(v);
                setQuickFilter(null);
              }}
              vipFilter={filters.vipFilter}
              onVipChange={(v) => {
                filters.setVipFilter(v);
                setQuickFilter(null);
              }}
              governorateFilter={filters.governorateFilter}
              onGovernorateChange={(v) => {
                filters.setGovernorateFilter(v);
                setQuickFilter(null);
              }}
              statusFilter={filters.statusFilter}
              onStatusChange={(v) => {
                filters.setStatusFilter(v);
                setQuickFilter(null);
              }}
              categoryFilter={filters.categoryFilter}
              onCategoryChange={(v) => {
                filters.setCategoryFilter(v);
                setQuickFilter(null);
              }}
              governorates={egyptGovernorates}
              activeFiltersCount={filters.activeFiltersCount}
              isMobile={isMobile}
              onOpenDrawer={filters.openDrawerWithCurrentValues}
              onClearFilter={filters.clearFilter}
              onClearAll={handleClearAll}
              noCommDays={filters.noCommDays}
              inactiveDays={filters.inactiveDays}
            />
          </div>
        )}
        {/* Alert-type filter is applied to the pages already loaded (see STOP CONDITION). */}
        {alertFilterType && (
          <div className="flex items-center justify-between gap-2 rounded-lg border border-border bg-muted/40 px-3 py-2">
            <span className="text-xs text-muted-foreground">
              تصفية حسب نوع التنبيه — تُطبَّق على النتائج المحمّلة حاليًا
            </span>
            <Button
              variant="ghost"
              size="sm"
              className="h-8 text-xs"
              onClick={() => setAlertFilterType(null)}
            >
              <X className="h-3.5 w-3.5 ms-1" aria-hidden />
              إلغاء التصفية
            </Button>
          </div>
        )}

        {isMobile && list.isError && allCustomers.length === 0 && (
          <CustomerErrorState
            message={list.error?.message}
            onRetry={() => {
              void list.refetch();
            }}
            isRetrying={list.isFetching}
          />
        )}

        {isMobile ? (
          <div
            className={
              list.isError && allCustomers.length === 0
                ? "hidden"
                : "pb-fab-safe"
            }
          >
            <CustomerMobileView
              data={allCustomers}
              isLoading={list.isLoading}
              canEdit={canEdit}
              canDelete={canDelete}
              onNavigate={handleNavigateToCustomer}
              onEdit={handleEdit}
              onDelete={handleDeleteRequest}
              onRefresh={handleRefresh}
              hasActiveFilters={
                filters.activeFiltersCount > 0 || !!filters.debouncedSearch
              }
              onClearFilters={handleClearAll}
              onAdd={canCreate ? handleAdd : undefined}
              onImport={() => dialogRef.current?.openImport()}
              onNewInvoice={handleNewInvoice}
              onNewPayment={handleNewPayment}
              hasNextPage={hasNextPage}
              isFetchingNextPage={isFetchingNextPage}
              onLoadMore={handleLoadMore}
              sortKey={sortConfig.key || "created_at"}
              onSortChange={(key) =>
                setSortConfig(
                  sortConfig.key === key && sortConfig.direction === "asc"
                    ? { key, direction: "desc" }
                    : { key, direction: "asc" },
                )
              }
              alertCountByCustomer={alertCountByCustomer}
              errorCustomerIds={errorCustomerIds}
              searchQuery={filters.debouncedSearch}
              selectedIds={bulk.selectedIds}
              onToggleSelect={bulk.toggleSelect}
              showSort={layout.isMobileVisible("sort")}
            />
            {/* FAB removed — global FABMenu (AppLayout) handles "عميل جديد" via pageContext='customers' */}
          </div>
        ) : (
          <div>
            {!layout.isDesktopVisible("filters") && (
              <div
                id="customers-search-region"
                className="sticky top-0 z-20 mb-3 bg-background/95 py-2 backdrop-blur supports-[backdrop-filter]:bg-background/80"
              >
                <CustomerSearchPreview
                  value={filters.searchQuery}
                  onChange={filters.setSearchQuery}
                  isFetching={list.isFetching}
                  className="min-w-64 max-w-xl"
                />
              </div>
            )}
            {layout.isDesktopVisible("filters") && (
              <div
                id="customers-search-region"
                className="sticky top-0 z-20 mb-3 bg-background/95 py-2 backdrop-blur supports-[backdrop-filter]:bg-background/80"
              >
                <DataTableToolbar
                  search={
                    <CustomerSearchPreview
                      value={filters.searchQuery}
                      onChange={filters.setSearchQuery}
                      isFetching={list.isFetching}
                      className="min-w-64 max-w-xl"
                    />
                  }
                  controls={
                    <>
                      <Button
                        type="button"
                        variant={
                          filters.activeFiltersCount >
                          filters.columnFilters.activeCount
                            ? "default"
                            : "outline"
                        }
                        size="sm"
                        className="h-9 gap-1.5"
                        onClick={filters.openDrawerWithCurrentValues}
                      >
                        <SlidersHorizontal className="h-4 w-4" />
                        متقدم
                      </Button>
                      <TableViewOptions
                        layout={tableLayout}
                        columns={CUSTOMER_COLUMN_LABELS}
                      />
                    </>
                  }
                  actions={
                    <>
                      <CustomerSavedViews
                        currentState={workspaceState}
                        activeViewId={activeViewId}
                        onActiveViewChange={setActiveViewId}
                        onApplyView={handleApplyView}
                      />
                      <Button
                        variant="ghost"
                        size="icon"
                        className="h-9 w-9"
                        onClick={() => setShortcutsOpen(true)}
                        aria-label="عرض اختصارات لوحة المفاتيح"
                      >
                        <Keyboard className="h-4 w-4" />
                      </Button>
                    </>
                  }
                  status={
                    <div className="space-y-2">
                      <ActiveFiltersBar
                        section="customers"
                        filters={displayedFilters}
                        columns={displayedFilterMeta}
                        resultCount={list.totalCount}
                        onRemove={removeDisplayedFilter}
                        onClearAll={handleClearAll}
                        onApplySet={filters.columnFilters.replaceFilters}
                        enableSavedSets={false}
                      />
                      <p className="text-xs text-muted-foreground">
                        {list.totalCount} عميل
                        {allCustomers.length !== list.totalCount
                          ? ` — معروض ${allCustomers.length}`
                          : ""}
                      </p>
                    </div>
                  }
                />
              </div>
            )}

            {list.isError && allCustomers.length === 0 ? (
              <CustomerErrorState
                message={list.error?.message}
                onRetry={() => {
                  void list.refetch();
                }}
                isRetrying={list.isFetching}
              />
            ) : list.isLoading && allCustomers.length === 0 ? (
              <CustomerListSkeleton />
            ) : allCustomers.length === 0 ? (
              <CustomerEmptyState
                hasActiveFilters={
                  filters.activeFiltersCount > 0 || !!filters.debouncedSearch
                }
                onClearFilters={handleClearAll}
                onAdd={canCreate ? handleAdd : undefined}
                onImport={() => dialogRef.current?.openImport()}
              />
            ) : (
              <div>
                <CustomerTable
                  customers={allCustomers}
                  layout={tableLayout}
                  columnFilters={filters.columnFilters.filters}
                  onColumnFilterChange={filters.columnFilters.setFilter}
                  searchQuery={filters.debouncedSearch}
                  sortKey={sortConfig.key}
                  sortDirection={sortConfig.direction}
                  onSort={handleHeaderSort}
                  selectedIds={bulk.selectedIds}
                  onToggleSelect={(id, checked) =>
                    bulk.toggleSelect(id, checked)
                  }
                  isAllSelected={bulk.isAllSelected}
                  onToggleSelectAll={(checked) => bulk.toggleSelectAll(checked)}
                  onNavigate={handleNavigateToCustomer}
                  onEdit={canEdit ? handleEdit : undefined}
                  onNewInvoice={handleNewInvoice}
                  onNewPayment={handleNewPayment}
                  onWhatsApp={handleWhatsApp}
                  onRowHover={list.handleRowHover}
                  onRowLeave={list.handleRowLeave}
                  alertCountByCustomer={alertCountByCustomer}
                  errorCustomerIds={errorCustomerIds}
                  filterOptions={list.filterOptions}
                  filterOptionsLoading={list.areFilterOptionsLoading}
                  headerTools={
                    layout.isDesktopVisible("stats") ? (
                      <CustomerStatsBar
                        stats={list.stats}
                        isMobile={false}
                        activeFilter={quickFilter}
                        onFilterChange={handleQuickFilter}
                      />
                    ) : undefined
                  }
                />

                {/* Infinite scroll sentinel */}
                <div
                  ref={desktopSentinelRef}
                  className="h-10 flex items-center justify-center"
                >
                  {isFetchingNextPage && (
                    <Loader2 className="h-5 w-5 animate-spin text-muted-foreground" />
                  )}
                </div>

                {!hasNextPage && allCustomers.length > 0 && (
                  <div className="text-center py-4 text-xs text-muted-foreground">
                    تم عرض جميع النتائج ({allCustomers.length})
                  </div>
                )}
              </div>
            )}
          </div>
        )}

        {/* Floating Bulk Action Bar — raised above mobile FAB */}
        {bulk.hasSelection && (
          <div
            className="fixed end-1/2 -translate-x-1/2 z-50 bg-background border border-border shadow-lg rounded-xl px-4 py-3 flex items-center gap-3 animate-in slide-in-from-bottom-4"
            style={{
              bottom: "calc(env(safe-area-inset-bottom, 0px) + 5.5rem)",
            }}
            role="toolbar"
            aria-label="إجراءات على العملاء المحددين"
          >
            <span className="text-sm font-medium tabular-nums whitespace-nowrap">
              {bulk.selectedIds.size} محدد من {allCustomers.length} معروض (
              {list.totalCount} نتيجة)
            </span>
            <Button
              size="sm"
              variant="destructive"
              onClick={() => dialogRef.current?.openBulkDelete()}
            >
              <Trash2 className="h-3.5 w-3.5 me-1" /> حذف
            </Button>
            <Button
              size="sm"
              variant="outline"
              onClick={() => dialogRef.current?.openBulkVip()}
            >
              <Crown className="h-3.5 w-3.5 me-1" /> VIP
            </Button>
            <Button
              size="sm"
              variant="ghost"
              onClick={bulk.clearSelection}
              aria-label="إلغاء التحديد"
            >
              <X className="h-3.5 w-3.5" />
            </Button>
          </div>
        )}

        {/* Invariant: the bulk bar must never obscure a row or an action — reserve its space. */}
        {bulk.hasSelection && <div aria-hidden className="h-24" />}

        <ShortcutsHelp
          open={shortcutsOpen}
          onOpenChange={setShortcutsOpen}
          shortcuts={CUSTOMER_SHORTCUTS}
        />

        <CustomerFilterDrawer
          open={filters.filterDrawerOpen}
          onOpenChange={filters.setFilterDrawerOpen}
          activeFiltersCount={filters.activeFiltersCount}
          onApply={filters.applyDrawerFilters}
          onReset={filters.resetDrawerFilters}
          tempType={filters.tempType}
          setTempType={filters.setTempType}
          tempVip={filters.tempVip}
          setTempVip={filters.setTempVip}
          tempGovernorate={filters.tempGovernorate}
          setTempGovernorate={filters.setTempGovernorate}
          tempStatus={filters.tempStatus}
          setTempStatus={filters.setTempStatus}
          tempNoCommDays={filters.tempNoCommDays}
          setTempNoCommDays={filters.setTempNoCommDays}
          tempInactiveDays={filters.tempInactiveDays}
          setTempInactiveDays={filters.setTempInactiveDays}
        />

        <CustomerDialogManager
          ref={dialogRef}
          onDeleteConfirm={handleDeleteConfirm}
          onBulkDelete={() => {
            mutations.bulkDeleteMutation.mutate([...bulk.selectedIds], {
              onSuccess: () => bulk.clearSelection(),
            });
          }}
          onBulkVipUpdate={(vipLevel) => {
            mutations.bulkVipMutation.mutate(
              { ids: [...bulk.selectedIds], vipLevel },
              { onSuccess: () => bulk.clearSelection() },
            );
          }}
          bulkSelectedCount={bulk.selectedIds.size}
        />
        <CustomerQuickAddDialog
          open={quickAddOpen}
          onOpenChange={setQuickAddOpen}
          onOpenAdvanced={handleAddAdvanced}
        />

        <CustomerExportDialog
          open={exportDialogOpen}
          onOpenChange={setExportDialogOpen}
          onExport={handleAdvancedExport}
          totalCount={list.stats.total}
          filteredCount={list.totalCount}
        />
      </div>
    </PageWrapper>
  );
};

import { CustomerErrorBoundary } from "@/components/customers/details/CustomerErrorBoundary";

function CustomersPageWrapped() {
  return (
    <CustomerErrorBoundary>
      <CustomersPage />
    </CustomerErrorBoundary>
  );
}

export default CustomersPageWrapped;
