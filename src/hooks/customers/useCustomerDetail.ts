import { useState, useCallback, useEffect } from "react";
import { useQuery, useMutation, useQueryClient, keepPreviousData } from "@tanstack/react-query";
import { useToast } from "@/hooks/use-toast";
import { getSafeErrorMessage, logErrorSafely } from "@/lib/errorHandler";
import { verifyPermissionOnServer } from "@/lib/api/secureOperations";
import { customerRepository } from "@/lib/repositories/customerRepository";
import { customerRelationsRepo } from "@/lib/repositories/customerRelationsRepo";
import { useIsMobile } from "@/hooks/use-mobile";
import { supabase } from "@/integrations/supabase/client";
import type { Customer, CustomerAddress } from "@/lib/customerConstants";
import { useMoneyVisibility } from "@/hooks/useMoneyVisibility";

interface FinancialSummary {
  totalPurchases: number;
  totalPayments: number;
  totalOutstanding: number;
  totalCreditNotes: number;
  invoiceCount: number;
  avgInvoiceValue: number;
  paymentRatio: number;
  dso: number | null;
  clv: number;
}

export function useCustomerDetail(id: string | undefined) {
  const { toast } = useToast();
  const queryClient = useQueryClient();
  const isMobile = useIsMobile();
  const [activeTab, setActiveTab] = useState('financial');
  const [invoicePage, setInvoicePage] = useState(1);
  const [paymentPage, setPaymentPage] = useState(1);
  const invoicePageSize = 20;
  const paymentPageSize = 20;

  // === CORE: customer data ===
  // Use the customer record already cached by the list page as instant
  // placeholder data — eliminates the blank-header flash on mobile (improves LCP).
  const { data: customer, isLoading, error: customerError, refetch: refetchCustomer } = useQuery({
    queryKey: ['customer', id],
    queryFn: () => customerRepository.findById(id!),
    enabled: !!id,
    placeholderData: () => {
      if (!id) return undefined;
      const lists = queryClient.getQueriesData<{ data?: Customer[] } | Customer[] | undefined>({
        queryKey: ['customers'],
      });
      for (const [, value] of lists) {
        const arr = Array.isArray(value) ? value : value?.data;
        const found = arr?.find((c) => c?.id === id);
        if (found) return found as Customer;
      }
      return undefined;
    },
  });

  const { data: addresses = [], error: addressesError } = useQuery({
    queryKey: ['customer-addresses', id],
    queryFn: () => customerRepository.findAddresses(id!),
    enabled: !!id,
  });

  // === FINANCIAL SUMMARY via server-side RPC (replaces client-side calculation) ===
  const { data: financialSummary, error: financialError, refetch: refetchFinancial } = useQuery({
    queryKey: ['customer-financial-summary', id],
    queryFn: async (): Promise<FinancialSummary> => {
      const { data, error } = await supabase.rpc('get_customer_financial_summary', {
        _customer_id: id!,
      });
      if (error) throw error;
      const d = data as Record<string, number | null>;
      return {
        totalPurchases: d.total_purchases ?? 0,
        totalPayments: d.total_payments ?? 0,
        totalOutstanding: d.total_outstanding ?? 0,
        totalCreditNotes: d.total_credit_notes ?? 0,
        invoiceCount: d.invoice_count ?? 0,
        avgInvoiceValue: d.avg_invoice_value ?? 0,
        paymentRatio: d.payment_ratio ?? 0,
        dso: d.dso ?? null,
        clv: d.clv ?? 0,
      };
    },
    enabled: !!id,
    staleTime: 60000,
  });

  // === STAGED LAZY queries ===
  // Previously every query was enabled when `isMobile` was true → up to 12
  // parallel requests on first paint. Now we activate them progressively:
  //   • Stage A (immediate): customer, addresses, financial-summary
  //   • Stage B (active tab): the data the current tab actually renders
  //   • Stage C (mobile, deferred): scroll-down sections after first paint
  // The mobile-deferred stage flips ON shortly after mount so swipe/scroll
  // is still instant, but it never blocks the initial header render.
  const [mobileSecondaryReady, setMobileSecondaryReady] = useState(!isMobile);
  // Use a stable effect to defer extra mobile queries by ~600ms after mount.
  // (Plain setState in useEffect avoids extra renders before the deferral.)
  // eslint-disable-next-line react-hooks/exhaustive-deps
  useEffect(() => {
    if (!isMobile || mobileSecondaryReady) return;
    const t = setTimeout(() => setMobileSecondaryReady(true), 600);
    return () => clearTimeout(t);
  }, [isMobile]);

  // Helper: a query is needed if the active tab matches OR (mobile AND
  // mobileSecondaryReady AND the section is part of the mobile profile feed).
  const needsForTab = (tab: string) => activeTab === tab;
  const needsForMobile = isMobile && mobileSecondaryReady;

  // The profile hides amounts for a role the gate refuses, so the invoice reads
  // stop asking for them: same rows, no money columns. The flag is in both keys
  // and matches useCustomerProfileV19, which shares them.
  const { canSeeInvoiceMoney } = useMoneyVisibility();

  // Non-paginated invoices: header stats + financial tab + mobile feed
  const invoicesNeeded = needsForTab('invoices') || needsForTab('financial') || needsForMobile;
  const { data: invoices = [], isLoading: invoicesLoading, error: invoicesError, refetch: refetchInvoices } = useQuery({
    queryKey: ['customer-invoices', id, canSeeInvoiceMoney],
    queryFn: () => customerRelationsRepo.findInvoices(id!, canSeeInvoiceMoney),
    enabled: !!id && invoicesNeeded,
    staleTime: 60000,
    refetchOnWindowFocus: false,
  });

  // Paginated invoices: only the invoices tab actually paginates the table.
  const { data: paginatedInvoices, isLoading: paginatedInvoicesLoading, error: paginatedInvoicesError, refetch: refetchPaginatedInvoices } = useQuery({
    queryKey: ['customer-invoices-paginated', id, invoicePage, invoicePageSize, canSeeInvoiceMoney],
    queryFn: () => customerRelationsRepo.findInvoicesPaginated(id!, invoicePage, invoicePageSize, canSeeInvoiceMoney),
    enabled: !!id && needsForTab('invoices'),
    staleTime: 60000,
    refetchOnWindowFocus: false,
    placeholderData: keepPreviousData,
  });

  const paymentsNeeded = needsForTab('payments') || needsForMobile;
  const { data: payments = [], isLoading: paymentsLoading, error: paymentsError, refetch: refetchPayments } = useQuery({
    queryKey: ['customer-payments', id],
    queryFn: () => customerRelationsRepo.findPayments(id!),
    enabled: !!id && paymentsNeeded,
    staleTime: 60000,
    refetchOnWindowFocus: false,
  });

  const { data: paginatedPayments, isLoading: paginatedPaymentsLoading, error: paginatedPaymentsError, refetch: refetchPaginatedPayments } = useQuery({
    queryKey: ['customer-payments-paginated', id, paymentPage, paymentPageSize],
    queryFn: () => customerRelationsRepo.findPaymentsPaginated(id!, paymentPage, paymentPageSize),
    enabled: !!id && needsForTab('payments'),
    staleTime: 60000,
    refetchOnWindowFocus: false,
    placeholderData: keepPreviousData,
  });

  // Chart data — only the analytics tab needs it on desktop; on mobile it's
  // shown in the feed but only after the secondary stage (deferred).
  const { data: chartData, error: chartError, refetch: refetchChart } = useQuery({
    queryKey: ['customer-chart-data', id],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('get_customer_chart_data', { _customer_id: id! });
      if (error) throw error;
      return data as { monthly_data: Array<{ month: string; invoice_total: number; invoice_count: number; payment_total: number; payment_count: number }>; top_products: Array<{ product_name: string; total_quantity: number; total_revenue: number }> };
    },
    enabled: !!id && (needsForTab('analytics') || needsForMobile),
    staleTime: 120000,
    refetchOnWindowFocus: false,
  });

  const { data: creditNotes = [], error: creditNotesError, refetch: refetchCreditNotes } = useQuery({
    queryKey: ['customer-credit-notes', id],
    queryFn: () => customerRelationsRepo.findCreditNotes(id!),
    enabled: !!id && (needsForTab('credit-notes') || needsForMobile),
    staleTime: 60000,
  });

  const { data: salesOrders = [], error: salesOrdersError, refetch: refetchSalesOrders } = useQuery({
    queryKey: ['customer-sales-orders', id],
    queryFn: () => customerRelationsRepo.findSalesOrders(id!),
    enabled: !!id && (needsForTab('orders') || needsForMobile),
    staleTime: 60000,
  });

  const { data: quotations = [], error: quotationsError, refetch: refetchQuotations } = useQuery({
    queryKey: ['customer-quotations', id],
    queryFn: () => customerRelationsRepo.findQuotations(id!),
    enabled: !!id && (needsForTab('quotations') || needsForMobile),
    staleTime: 60000,
  });

  const { data: activities = [], error: activitiesError, refetch: refetchActivities } = useQuery({
    queryKey: ['customer-activities', id],
    queryFn: () => customerRelationsRepo.findActivities(id!),
    // Activity log is bottom-of-page on mobile — defer to the secondary stage.
    enabled: !!id && (needsForTab('activity') || needsForMobile),
  });

  const updateImageMutation = useMutation({
    mutationFn: (imageUrl: string | null) => customerRepository.updateImage(id!, imageUrl),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['customer', id] });
      toast({ title: "تم تحديث صورة العميل" });
    },
    onError: (error) => {
      logErrorSafely('CustomerDetailsPage', error);
      toast({ title: "حدث خطأ", description: getSafeErrorMessage(error), variant: "destructive" });
    },
  });

  const deleteAddressMutation = useMutation({
    mutationFn: async (addressId: string) => {
      const hasPermission = await verifyPermissionOnServer('customers', 'delete');
      if (!hasPermission) {
        throw new Error('غير مصرح لك بحذف العناوين');
      }
      return customerRepository.deleteAddress(addressId);
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['customer-addresses', id] });
      toast({ title: "تم حذف العنوان بنجاح" });
    },
    onError: (error) => {
      logErrorSafely('CustomerDetailsPage', error);
      toast({ title: "حدث خطأ", description: getSafeErrorMessage(error), variant: "destructive" });
    },
  });

  // Use server-computed stats (fallback to 0 if not loaded yet)
  const fs = financialSummary;
  const totalPurchases = fs?.totalPurchases ?? 0;
  const totalPayments = fs?.totalPayments ?? 0;
  const paymentRatio = fs?.paymentRatio ?? 0;
  const avgInvoiceValue = fs?.avgInvoiceValue ?? 0;
  const dso = fs?.dso ?? null;
  const clv = fs?.clv ?? 0;
  const totalOutstanding = fs?.totalOutstanding ?? 0;
  const invoiceCount = fs?.invoiceCount ?? 0;
  const lastPurchaseDate = invoices.length > 0 ? invoices[0].created_at : null;

  const creditLimit = Number(customer?.credit_limit || 0);
  const currentBalance = Number(customer?.current_balance || 0);
  const creditUsagePercent = creditLimit > 0 ? Math.min((currentBalance / creditLimit) * 100, 100) : 0;
  const balanceIsDebit = currentBalance > 0;

  const goToInvoicePage = useCallback((p: number) => setInvoicePage(p), []);
  const goToPaymentPage = useCallback((p: number) => setPaymentPage(p), []);

  return {
    customer, isLoading, addresses, invoices, payments, creditNotes,
    salesOrders, quotations, activities, chartData,
    activeTab, setActiveTab,
    updateImageMutation, deleteAddressMutation,
    totalPurchases, totalPayments, paymentRatio, avgInvoiceValue,
    lastPurchaseDate, dso, clv, totalOutstanding, invoiceCount,
    creditLimit, currentBalance, creditUsagePercent, balanceIsDebit,
    // Loading flags for skeletons
    invoicesLoading, paymentsLoading,
    paginatedInvoicesLoading, paginatedPaymentsLoading,
    // Paginated data for tabs
    paginatedInvoices, invoicePage, invoicePageSize, goToInvoicePage,
    paginatedPayments, paymentPage, paymentPageSize, goToPaymentPage,
    // Every read reports its own failure. Without this the page cannot tell a
    // customer with no invoices from a read that never landed, and shows the
    // first as fact on a money screen.
    errors: {
      customer: (customerError as Error | null) ?? null,
      addresses: (addressesError as Error | null) ?? null,
      financial: (financialError as Error | null) ?? null,
      invoices: (invoicesError as Error | null) ?? null,
      invoicesPaginated: (paginatedInvoicesError as Error | null) ?? null,
      payments: (paymentsError as Error | null) ?? null,
      paymentsPaginated: (paginatedPaymentsError as Error | null) ?? null,
      chart: (chartError as Error | null) ?? null,
      creditNotes: (creditNotesError as Error | null) ?? null,
      salesOrders: (salesOrdersError as Error | null) ?? null,
      quotations: (quotationsError as Error | null) ?? null,
      activities: (activitiesError as Error | null) ?? null,
    },
    refetchAll: () => {
      void refetchCustomer();
      void refetchFinancial();
      void refetchInvoices();
      void refetchPaginatedInvoices();
      void refetchPayments();
      void refetchPaginatedPayments();
      void refetchChart();
      void refetchCreditNotes();
      void refetchSalesOrders();
      void refetchQuotations();
      void refetchActivities();
    },
  };
}
