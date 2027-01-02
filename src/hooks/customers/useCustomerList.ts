/**
 * Customer List Hook — Read-only queries + prefetch (CQRS: Query side)
 */

import { useCallback, useMemo, useRef } from "react";
import {
  useQuery,
  useQueryClient,
  keepPreviousData,
} from "@tanstack/react-query";
import { customerRepository } from "@/lib/repositories/customerRepository";
import { customerSearchRepo } from "@/lib/repositories/customerSearchRepo";
import type { SortConfig } from "@/hooks/useTableSort";
import type { ColumnFilters } from "@/components/ui/column-filter";
import { useMoneyVisibility } from "@/hooks/useMoneyVisibility";

interface UseCustomerListOptions {
  debouncedSearch: string;
  typeFilter: string;
  vipFilter: string;
  governorateFilter: string;
  statusFilter: string;
  categoryFilter?: string;
  noCommDays?: string;
  inactiveDays?: string;
  currentPage: number;
  pageSize: number;
  sortConfig: SortConfig;
  columnFilters?: ColumnFilters;
}

export function useCustomerList(options: UseCustomerListOptions) {
  const queryClient = useQueryClient();
  const {
    debouncedSearch,
    typeFilter,
    vipFilter,
    governorateFilter,
    statusFilter,
    categoryFilter,
    noCommDays,
    inactiveDays,
    currentPage,
    pageSize,
    sortConfig,
    columnFilters = {},
  } = options;

  // Money is a field permission: without it the query must not carry the two
  // money columns at all, so the answer is part of the query identity.
  const { canSeeCustomerMoney } = useMoneyVisibility();

  const columnFiltersKey = JSON.stringify(columnFilters);
  const filterKey = [
    debouncedSearch,
    typeFilter,
    vipFilter,
    governorateFilter,
    statusFilter,
    categoryFilter,
    noCommDays,
    inactiveDays,
    columnFiltersKey,
  ];

  // Main list query
  const {
    data: queryResult,
    isLoading,
    isError,
    error,
    isFetching,
    refetch,
  } = useQuery({
    // OPA-CUST-002: pageSize is part of the identity of a page result. Omitting it
    // served a stale short page after the responsive page size changed, hiding rows.
    queryKey: [
      "customers",
      ...filterKey,
      currentPage,
      pageSize,
      sortConfig.key,
      sortConfig.direction,
      canSeeCustomerMoney,
    ],
    placeholderData: keepPreviousData,
    queryFn: () =>
      customerRepository.findAll(
        {
          search: debouncedSearch,
          type: typeFilter,
          vip: vipFilter,
          governorate: governorateFilter,
          status: statusFilter,
          category: categoryFilter,
          noCommDays,
          inactiveDays,
          columnFilters,
        },
        {
          key: sortConfig.key || "created_at",
          direction: sortConfig.direction,
        },
        { page: currentPage, pageSize },
        { includeMoney: canSeeCustomerMoney },
      ),
  });

  const customers = queryResult?.data || [];
  const totalCount = queryResult?.count || 0;

  // Stats query
  const { data: stats } = useQuery({
    queryKey: ["customers-stats"],
    queryFn: async () => {
      const d = await customerRepository.getStats();
      return {
        total: d.total || 0,
        individuals: d.individuals || 0,
        companies: d.companies || 0,
        farms: d.farms || 0,
        vip: d.vip || 0,
        totalBalance: d.total_balance || 0,
        active: d.active || 0,
        inactive: d.inactive || 0,
        debtors: d.debtors || 0,
      };
    },
    staleTime: 60000,
    refetchOnWindowFocus: false,
  });

  const { data: filterOptionRows = [], isLoading: areFilterOptionsLoading } =
    useQuery({
      queryKey: ["customer-filter-options"],
      queryFn: () => customerRepository.listFilterOptions(),
      staleTime: 5 * 60 * 1000,
      refetchOnWindowFocus: false,
    });
  const filterOptions = useMemo(
    () => ({
      name: Array.from(
        new Set(filterOptionRows.map((row) => row.name).filter(Boolean)),
      ).map((name) => ({ value: name, label: name })),
      city: Array.from(
        new Set(
          filterOptionRows
            .map((row) => row.city)
            .filter((city): city is string => Boolean(city)),
        ),
      )
        .sort((a, b) => a.localeCompare(b, "ar"))
        .map((city) => ({ value: city, label: city })),
    }),
    [filterOptionRows],
  );

  // Prefetch on hover
  const prefetchTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);

  const handleRowHover = useCallback(
    (customerId: string) => {
      if (prefetchTimerRef.current) clearTimeout(prefetchTimerRef.current);
      prefetchTimerRef.current = setTimeout(() => {
        queryClient.prefetchQuery({
          queryKey: ["customer", customerId],
          queryFn: () => customerSearchRepo.prefetchCustomer(customerId),
          staleTime: 60000,
        });
        queryClient.prefetchQuery({
          queryKey: ["customer-addresses", customerId],
          queryFn: () => customerSearchRepo.prefetchAddresses(customerId),
          staleTime: 60000,
        });
      }, 200);
    },
    [queryClient],
  );

  const handleRowLeave = useCallback(() => {
    if (prefetchTimerRef.current) {
      clearTimeout(prefetchTimerRef.current);
      prefetchTimerRef.current = null;
    }
  }, []);

  return {
    customers,
    totalCount,
    isLoading,
    isError,
    error: error instanceof Error ? error : null,
    isFetching,
    refetch,
    stats: stats || {
      total: 0,
      individuals: 0,
      companies: 0,
      farms: 0,
      vip: 0,
      totalBalance: 0,
      active: 0,
      inactive: 0,
      debtors: 0,
    },
    filterOptions,
    areFilterOptionsLoading,
    handleRowHover,
    handleRowLeave,
    filterKey,
  };
}
