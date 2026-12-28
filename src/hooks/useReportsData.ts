import { useQuery } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { subDays, startOfMonth, endOfMonth, subMonths, format } from "date-fns";
import { ar } from "date-fns/locale";
import {
  PURCHASE_COUNTED_STATUSES,
  SALES_COUNTED_STATUSES,
  countsAsSale,
  sumCollected,
  sumOutstanding,
  sumSales,
} from "@/lib/reports/inclusion";

const STALE_TIME = 5 * 60 * 1000; // 5 minutes

export function useReportsData(startDate: Date, endDate: Date) {
  const periodDays = Math.round((endDate.getTime() - startDate.getTime()) / (1000 * 60 * 60 * 24));
  const previousStartDate = subDays(startDate, periodDays);

  // Named so a failed read can be reported to the page instead of rendering
  // zeros that read as "no money".
  const salesQuery = useQuery({
    queryKey: ["sales-report", startDate.toISOString(), endDate.toISOString()],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("invoices")
        .select("total_amount, paid_amount, created_at, payment_status, status")
        .gte("created_at", startDate.toISOString())
        .lte("created_at", endDate.toISOString())
        .in("status", SALES_COUNTED_STATUSES);
      if (error) throw error;
      return data;
    },
    staleTime: STALE_TIME,
  });
  const { data: salesData, isLoading: loadingSales } = salesQuery;

  const { data: prevSalesData, error: prevSalesError, refetch: refetchPrevSales } = useQuery({
    queryKey: ["prev-sales-report", previousStartDate.toISOString(), startDate.toISOString()],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("invoices")
        .select("total_amount, paid_amount, payment_status, status")
        .gte("created_at", previousStartDate.toISOString())
        .lt("created_at", startDate.toISOString())
        .in("status", SALES_COUNTED_STATUSES);
      if (error) throw error;
      return data;
    },
    staleTime: STALE_TIME,
  });

  const { data: topProducts, error: topProductsError, refetch: refetchTopProducts } = useQuery({
    queryKey: ["top-products", startDate.toISOString()],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("invoice_items")
        .select(`quantity, total_price, products (name), invoices!inner (created_at, status)`)
        .gte("invoices.created_at", startDate.toISOString())
        .lte("invoices.created_at", endDate.toISOString())
        .in("invoices.status", SALES_COUNTED_STATUSES);
      if (error) throw error;

      const productMap = new Map<string, { name: string; quantity: number; revenue: number }>();
      data?.forEach((item) => {
        const name = item.products?.name || "غير معروف";
        const current = productMap.get(name) || { name, quantity: 0, revenue: 0 };
        current.quantity += item.quantity;
        current.revenue += Number(item.total_price);
        productMap.set(name, current);
      });
      return Array.from(productMap.values()).sort((a, b) => b.revenue - a.revenue).slice(0, 5);
    },
    staleTime: STALE_TIME,
  });

  const { data: topCustomers, error: topCustomersError, refetch: refetchTopCustomers } = useQuery({
    queryKey: ["top-customers", startDate.toISOString()],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("invoices")
        .select(`total_amount, customers (name)`)
        .gte("created_at", startDate.toISOString())
        .lte("created_at", endDate.toISOString())
        .in("status", SALES_COUNTED_STATUSES);
      if (error) throw error;

      const customerMap = new Map<string, { name: string; total: number; count: number }>();
      data?.forEach((invoice) => {
        const name = invoice.customers?.name || "غير معروف";
        const current = customerMap.get(name) || { name, total: 0, count: 0 };
        current.total += Number(invoice.total_amount);
        current.count += 1;
        customerMap.set(name, current);
      });
      return Array.from(customerMap.values()).sort((a, b) => b.total - a.total).slice(0, 5);
    },
    staleTime: STALE_TIME,
  });

  const { data: lowStockProducts, error: lowStockError, refetch: refetchLowStock } = useQuery({
    queryKey: ["low-stock"],
    queryFn: async () => {
      const [{ data: products, error: productsError }, { data: stocks, error: stocksError }] = await Promise.all([
        supabase.from("products").select("id, name, min_stock, is_active").eq("is_active", true),
        supabase.from("product_stock").select("product_id, quantity"),
      ]);
      if (productsError) throw productsError;
      if (stocksError) throw stocksError;

      const stockMap = new Map<string, number>();
      stocks?.forEach((s) => stockMap.set(s.product_id, (stockMap.get(s.product_id) || 0) + s.quantity));

      return products
        ?.map((p) => ({ name: p.name, currentStock: stockMap.get(p.id) || 0, minStock: p.min_stock || 0 }))
        .filter((p) => p.currentStock <= p.minStock)
        .slice(0, 10);
    },
    staleTime: STALE_TIME,
  });

  const { data: paymentDistribution, error: paymentDistributionError, refetch: refetchPaymentDistribution } = useQuery({
    queryKey: ["payment-distribution", startDate.toISOString()],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("invoices")
        .select("payment_status, total_amount")
        .gte("created_at", startDate.toISOString())
        .lte("created_at", endDate.toISOString())
        .in("status", SALES_COUNTED_STATUSES);
      if (error) throw error;

      const statusMap = new Map<string, number>();
      data?.forEach((inv) => statusMap.set(inv.payment_status, (statusMap.get(inv.payment_status) || 0) + Number(inv.total_amount)));

      const labels: Record<string, string> = { paid: "مدفوع", pending: "معلق", partial: "جزئي", overdue: "متأخر" };
      return Array.from(statusMap.entries()).map(([status, value]) => ({ name: labels[status] || status, value }));
    },
    staleTime: STALE_TIME,
  });

  // Optimized: single batched query instead of 6 sequential ones
  const { data: monthlyTrend, error: monthlyTrendError, refetch: refetchMonthlyTrend } = useQuery({
    queryKey: ["monthly-trend"],
    queryFn: async () => {
      const months = Array.from({ length: 6 }, (_, i) => {
        const monthStart = startOfMonth(subMonths(new Date(), 5 - i));
        const monthEnd = endOfMonth(subMonths(new Date(), 5 - i));
        return { month: format(monthStart, "MMM", { locale: ar }), start: monthStart.toISOString(), end: monthEnd.toISOString() };
      });

      // Batch: 2 queries instead of 12
      const [{ data: invoices }, { data: purchases }] = await Promise.all([
        supabase
          .from("invoices")
          .select("total_amount, created_at, status")
          .gte("created_at", months[0].start)
          .lte("created_at", months[5].end)
          .in("status", SALES_COUNTED_STATUSES),
        // Purchases are the supplier's purchase invoices, not the purchase order
        // that started the flow, and they are measured on the same date field as
        // sales (PERIOD_FIELD).
        supabase
          .from("purchase_invoices")
          .select("total_amount, created_at, status")
          .gte("created_at", months[0].start)
          .lte("created_at", months[5].end)
          .in("status", PURCHASE_COUNTED_STATUSES),
      ]);

      return months.map(({ month, start, end }) => {
        const s = new Date(start).getTime();
        const e = new Date(end).getTime();
        return {
          month,
          sales: invoices?.filter(i => { const t = new Date(i.created_at).getTime(); return t >= s && t <= e; }).reduce((sum, i) => sum + Number(i.total_amount), 0) || 0,
          purchases: purchases?.filter(p => { const t = new Date(p.created_at).getTime(); return t >= s && t <= e; }).reduce((sum, p) => sum + Number(p.total_amount), 0) || 0,
        };
      });
    },
    staleTime: STALE_TIME,
  });

  // Computed stats
  // One definition for the three cards: the same counted rows, the same sums
  // (see src/lib/reports/inclusion.ts). "المستحق" is what each invoice still
  // owes, never the full total of the invoices that are not marked paid.
  const totalSales = sumSales(salesData ?? []);
  const paidAmount = sumCollected(salesData ?? []);
  const unpaidAmount = sumOutstanding(salesData ?? []);
  const invoiceCount = (salesData ?? []).filter(countsAsSale).length;
  const prevTotalSales = sumSales(prevSalesData ?? []);
  const prevPaidAmount = sumCollected(prevSalesData ?? []);
  const salesTrend = prevTotalSales > 0 ? ((totalSales - prevTotalSales) / prevTotalSales * 100) : null;
  const collectionTrend = prevPaidAmount > 0 ? ((paidAmount - prevPaidAmount) / prevPaidAmount * 100) : null;

  return {
    salesData, loadingSales,
    /** The headline read failed: the page shows the reason and a retry, never zeros. */
    salesError: (salesQuery.error as Error | null) ?? null,
    refetchSales: salesQuery.refetch,
    topProducts, topCustomers, lowStockProducts,
    paymentDistribution, monthlyTrend,
    totalSales, paidAmount, unpaidAmount, invoiceCount,
    salesTrend, collectionTrend,
    // Every section reports its own failure. A widget that could not read renders
    // empty, and empty reads as "no data" unless the page says otherwise.
    errors: {
      sales: (salesQuery.error as Error | null) ?? null,
      previousSales: (prevSalesError as Error | null) ?? null,
      topProducts: (topProductsError as Error | null) ?? null,
      topCustomers: (topCustomersError as Error | null) ?? null,
      lowStock: (lowStockError as Error | null) ?? null,
      paymentDistribution: (paymentDistributionError as Error | null) ?? null,
      monthlyTrend: (monthlyTrendError as Error | null) ?? null,
    },
    refetchAll: () => {
      void salesQuery.refetch();
      void refetchPrevSales();
      void refetchTopProducts();
      void refetchTopCustomers();
      void refetchLowStock();
      void refetchPaymentDistribution();
      void refetchMonthlyTrend();
    },
  };
}
