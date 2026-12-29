import { forwardRef, useImperativeHandle } from "react";
import { describe, expect, it, vi, beforeEach } from "vitest";
import { render, screen, waitFor } from "@/test/utils";

/**
 * The page opens the "new customer" dialog from ?action=new, but only if the
 * person may create customers. Permissions arrive asynchronously, so the first
 * render after navigation sees `hasPermission -> false`.
 *
 * This test flips the permission on while the page stays mounted: the dialog
 * must open when the permission arrives, not only when it was already there.
 */

const openAdd = vi.fn();
let permissionsLoaded = false;

// Stable across renders, like useSearchParams returns. If the mock handed back
// a fresh object every render, the effect would re-run for the wrong reason and
// the test would pass with or without the fix.
const SEARCH = new URLSearchParams("action=new");
const SET_SEARCH = vi.fn();

const denyAll = () => false;
const allowAll = () => true;

vi.mock("@/hooks/useAuth", () => ({
  useAuth: () => ({ user: { id: "u1" }, userRole: "employee", loading: false }),
}));

vi.mock("@/hooks/usePermissions", () => ({
  // A new function identity when the permissions load — exactly what
  // useCallback([isAdmin, sectionPermissions]) produces in the real hook.
  usePermissions: () => ({
    hasPermission: permissionsLoaded ? allowAll : denyAll,
    canViewField: () => true,
    isAdmin: false,
    customRole: null,
    sectionPermissions: [],
    fieldPermissions: [],
    roleLimits: null,
    permissionsLoading: false,
  }),
}));

vi.mock("@/hooks/useResponsiveView", () => ({
  useResponsiveView: () => ({ isMobile: false, effectiveView: "list" }),
}));

vi.mock("@/hooks/usePersistentState", () => ({
  usePersistentState: (_k: string, def: unknown) => [def, vi.fn()],
}));

vi.mock("@/hooks/customers", () => ({
  useCustomerFilters: () => ({
    searchParams: SEARCH,
    setSearchParams: SET_SEARCH,
    patchUrl: vi.fn(),
    searchQuery: "",
    setSearchQuery: vi.fn(),
    debouncedSearch: "",
    typeFilter: "all",
    setTypeFilter: vi.fn(),
    vipFilter: false,
    setVipFilter: vi.fn(),
    governorateFilter: "",
    setGovernorateFilter: vi.fn(),
    statusFilter: "all",
    setStatusFilter: vi.fn(),
    categoryFilter: "all",
    setCategoryFilter: vi.fn(),
    noCommDays: 0,
    setNoCommDays: vi.fn(),
    inactiveDays: 0,
    setInactiveDays: vi.fn(),
    columnFilters: {
      activeCount: 0,
      filters: {},
      removeFilter: vi.fn(),
      replaceFilters: vi.fn(),
      setFilter: vi.fn(),
    },
    filterDrawerOpen: false,
    setFilterDrawerOpen: vi.fn(),
    activeFiltersCount: 0,
    tempType: "all",
    setTempType: vi.fn(),
    tempVip: false,
    setTempVip: vi.fn(),
    tempGovernorate: "",
    setTempGovernorate: vi.fn(),
    tempStatus: "all",
    setTempStatus: vi.fn(),
    tempNoCommDays: 0,
    setTempNoCommDays: vi.fn(),
    tempInactiveDays: 0,
    setTempInactiveDays: vi.fn(),
    applyDrawerFilters: vi.fn(),
    resetDrawerFilters: vi.fn(),
    openDrawerWithCurrentValues: vi.fn(),
    clearAllFilters: vi.fn(),
    clearFilter: vi.fn(),
    applyState: vi.fn(),
    snapshot: {},
  }),
}));

vi.mock("@/hooks/customers/useCustomerList", () => ({
  useCustomerList: () => ({
    customers: [],
    filterOptions: { city: [], name: [] },
    filterKey: "",
    stats: {},
    totalCount: 0,
    isLoading: false,
    isFetching: false,
    isError: false,
    areFilterOptionsLoading: false,
    error: null,
    refetch: vi.fn(),
    handleRowHover: vi.fn(),
    handleRowLeave: vi.fn(),
    handleAdd: vi.fn(),
  }),
}));
vi.mock("@/hooks/customers/useInfiniteCustomers", () => ({
  useInfiniteCustomers: () => ({
    currentPage: 1,
    allData: [],
    hasNextPage: false,
    isFetchingNextPage: false,
    handleLoadMore: vi.fn(),
    desktopSentinelRef: { current: null },
    feedPage: vi.fn(() => []),
  }),
}));
vi.mock("@/hooks/customers/useCustomerMutations", () => ({
  useCustomerMutations: () => ({
    bulkDeleteMutation: { mutate: vi.fn() },
    bulkVipMutation: { mutate: vi.fn() },
    deleteMutation: { mutate: vi.fn() },
  }),
}));
vi.mock("@/hooks/customers/useBulkSelection", () => ({
  useBulkSelection: () => ({
    selectedIds: new Set<string>(),
    hasSelection: false,
    isAllSelected: false,
    toggleSelect: vi.fn(),
    toggleSelectAll: vi.fn(),
    clearSelection: vi.fn(),
  }),
}));
vi.mock("@/hooks/customers/useCustomerNavigation", () => ({
  storeCustomerNavIds: vi.fn(),
}));
vi.mock("@/hooks/useCustomerAlerts", () => ({
  useCustomerAlerts: () => ({
    alerts: [],
    alertsByType: {},
    totalAlerts: 0,
    alertCountByCustomer: {},
    errorCustomerIds: [],
    alertsError: null,
    refetchAlerts: vi.fn(),
  }),
}));
vi.mock("@/hooks/useAlertNotifier", () => ({ useAlertNotifier: vi.fn() }));
vi.mock("@/hooks/customers/useCustomerExport", () => ({
  useCustomerExport: () => ({ handleExport: vi.fn() }),
}));
vi.mock("@/lib/router-compat", () => ({ useNavigate: () => vi.fn() }));
vi.mock("sonner", () => ({
  toast: { success: vi.fn(), error: vi.fn() },
  Toaster: () => null,
}));

vi.mock("@/components/customers/dialogs/CustomerDialogManager", () => ({
  CustomerDialogManager: forwardRef(function MockManager(_p, ref) {
    useImperativeHandle(ref, () => ({
      openAdd,
      openEdit: vi.fn(),
      confirmDelete: vi.fn(),
      openImport: vi.fn(),
      openMerge: vi.fn(),
      openDuplicates: vi.fn(),
      openBulkDelete: vi.fn(),
      openBulkVip: vi.fn(),
    }));
    return null;
  }),
}));

vi.mock("@/components/shared/PageWrapper", () => ({
  PageWrapper: ({ children }: { children: React.ReactNode }) => <>{children}</>,
}));
vi.mock("@/components/customers/alerts/CustomerAlertsBanner", () => ({
  CustomerAlertsBanner: () => null,
}));
vi.mock("@/components/customers/alerts/CustomerAlertsMobileTrigger", () => ({
  CustomerAlertsMobileTrigger: () => null,
}));
vi.mock("@/components/customers/list/CustomerMobileView", () => ({
  CustomerMobileView: () => null,
}));
vi.mock("@/components/customers/list/CustomerStatsBar", () => ({
  CustomerStatsBar: () => null,
}));
vi.mock("@/components/customers/filters/CustomerFiltersBar", () => ({
  CustomerFiltersBar: () => null,
}));
vi.mock("@/components/customers/list/CustomerListSkeleton", () => ({
  CustomerListSkeleton: () => null,
}));
vi.mock("@/components/customers/list/CustomerPageHeader", () => ({
  CustomerPageHeader: () => null,
}));

import CustomersPage from "../CustomersPage";

describe("CustomersPage — ?action=new deep link", () => {
  beforeEach(() => {
    openAdd.mockClear();
    permissionsLoaded = false;
  });

  it("opens the dialog when the permission arrives after the first render", async () => {
    const { rerender } = render(<CustomersPage />);
    // eslint-disable-next-line no-console
    console.log("BODY LEN", document.body.innerHTML.length);
    // Permissions are still loading: the link must not open the form yet.
    expect(openAdd).not.toHaveBeenCalled();

    permissionsLoaded = true;
    rerender(<CustomersPage />);

    await waitFor(() => expect(openAdd).toHaveBeenCalledTimes(1));
  });
});
