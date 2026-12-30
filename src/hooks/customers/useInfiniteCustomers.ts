/**
 * useInfiniteCustomers — Standardized infinite scroll for customer listings.
 * Returns currentPage for use in list queries + accumulates page results.
 */

import { useState, useEffect, useCallback, useRef, useMemo } from "react";
import type { Customer } from "@/lib/customerConstants";

interface UseInfiniteCustomersOptions {
  pageSize: number;
  isMobile: boolean;
  /** Dependencies that should reset pagination when changed */
  resetDeps: unknown[];
}

export function useInfiniteCustomers({
  pageSize,
  isMobile,
  resetDeps,
}: UseInfiniteCustomersOptions) {
  const [mobilePages, setMobilePages] = useState<Customer[][]>([]);
  const [mobilePage, setMobilePage] = useState(1);
  const [desktopPages, setDesktopPages] = useState<Customer[][]>([]);
  const [desktopPage, setDesktopPage] = useState(1);
  const [isFetchingNextPage, setIsFetchingNextPage] = useState(false);
  const [totalCount, setTotalCount] = useState(0);

  const currentPage = isMobile ? mobilePage : desktopPage;
  const totalPages = Math.ceil(totalCount / pageSize);
  const hasNextPage = currentPage < totalPages;

  const handleLoadMore = useCallback(() => {
    if (hasNextPage && !isFetchingNextPage) {
      setIsFetchingNextPage(true);
      if (isMobile) setMobilePage((prev) => prev + 1);
      else setDesktopPage((prev) => prev + 1);
    }
  }, [hasNextPage, isFetchingNextPage, isMobile]);

  // Reset on filter/sort change — and on page-size / breakpoint change, because
  // accumulated pages were fetched with the previous page size (OPA-CUST-002).
  useEffect(() => {
    setMobilePage(1);
    setDesktopPage(1);
    setMobilePages([]);
    setDesktopPages([]);
    setIsFetchingNextPage(false);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [...resetDeps, pageSize, isMobile]);

  /** Call after list query returns to accumulate page data */
  const feedPage = useCallback(
    (customers: Customer[], count: number) => {
      setTotalCount(count);
      // Always clear the in-flight flag, including for an empty page (OPA-CUST-002).
      setIsFetchingNextPage(false);
      if (customers.length > 0) {
        if (isMobile) {
          setMobilePages((prev) => {
            const updated = [...prev];
            updated[mobilePage - 1] = customers;
            return updated;
          });
        } else {
          setDesktopPages((prev) => {
            const updated = [...prev];
            updated[desktopPage - 1] = customers;
            return updated;
          });
        }
      }
    },
    [isMobile, mobilePage, desktopPage],
  );

  const allData = useMemo(() => {
    return isMobile ? mobilePages.flat() : desktopPages.flat();
  }, [isMobile, mobilePages, desktopPages]);

  // Desktop sentinel
  const desktopSentinelRef = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (isMobile || !hasNextPage || isFetchingNextPage) return;
    const el = desktopSentinelRef.current;
    if (!el) return;
    const observer = new IntersectionObserver(
      ([entry]) => {
        if (entry.isIntersecting) handleLoadMore();
      },
      { threshold: 0.1, rootMargin: "200px" },
    );
    observer.observe(el);
    return () => observer.disconnect();
  }, [
    isMobile,
    hasNextPage,
    isFetchingNextPage,
    handleLoadMore,
    allData.length,
  ]);

  return {
    currentPage,
    allData,
    hasNextPage,
    isFetchingNextPage,
    handleLoadMore,
    desktopSentinelRef,
    feedPage,
  };
}
