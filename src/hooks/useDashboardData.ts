/**
 * Custom hook for Dashboard data fetching.
 * Centralizes all dashboard queries into one place.
 */

import { useQuery } from '@tanstack/react-query';
import { supabase } from '@/integrations/supabase/client';
import { markPhase } from '@/lib/bootMarks';
import { computeDso, DSO_PERIOD_DAYS } from '@/lib/dashboard/dso';

// ============================================
// Types
// ============================================

export interface DashboardStats {
  customersCount: number;
  productsCount: number;
  invoicesCount: number;
  quotationsCount: number;
  invoiceTrend: number | null;
}

export interface FinancialKPIs {
  /** null = the figure could not be measured; the card renders "—" instead of a fake zero */
  todayRevenue: number | null;
  mtdRevenue: number | null;
  outstandingAR: number | null;
  overdueAR: number | null;
  cashBalance: number | null;
  pendingApprovals: number | null;
  /** null = not enough sales in the period to compute a meaningful DSO */
  dsoDays: number | null;
  grossMarginValue: number | null;
  grossMarginPct: number | null;
}

export interface MonthlySalesPoint {
  name: string;
  sales: number;
}

type InvoiceWithCustomer = {
  id: string;
  invoice_number: string;
  total_amount: number;
  paid_amount: number | null;
  payment_status: string;
  due_date: string | null;
  created_at: string;
  customer_id: string;
  customers: { name: string } | null;
};

// ============================================
// Hook
// ============================================

export function useDashboardData() {
  // Single RPC returns counts + trend + monthly sales (Phase 3)
  const {
    data: overview,
    isLoading: isStatsLoading,
    error: overviewError,
    refetch: refetchOverview,
    isFetching: isOverviewFetching,
  } = useQuery({
    queryKey: ['dashboard-overview'],
    queryFn: async () => {
      markPhase('first_rpc_start');
      const { data, error } = await supabase.rpc('get_dashboard_overview');
      if (error) throw error;
      markPhase('first_rpc_done');
      const since = new Date(Date.now() - DSO_PERIOD_DAYS * 86400000).toISOString();
      // DSO denominator: approved CREDIT sales in the same 90-day window the
      // receivables belong to. Cash invoices are not receivables and would only
      // shrink the ratio, and drafts are not sales yet.
      const { data: periodRows, error: salesError } = await supabase
        .from('invoices')
        .select('total_amount')
        .gte('created_at', since)
        .eq('payment_method', 'credit')
        .eq('status', 'approved')
        .eq('approval_status', 'approved');
      if (salesError) throw salesError;
      const periodSales = Math.round((periodRows ?? []).reduce((s, r) => s + Number(r.total_amount ?? 0), 0) * 100) / 100;
      return { ...(data as object), period_sales_90: periodSales } as {
        period_sales_90: number;
        customers_count: number;
        products_count: number;
        invoices_count: number;
        quotations_count: number;
        current_period_invoices: number;
        previous_period_invoices: number;
        monthly_sales: { month: string; sales: number }[];
        today_revenue?: number;
        mtd_revenue?: number;
        outstanding_ar?: number;
        overdue_ar?: number;
        cash_balance?: number;
        pending_approvals?: number;
        dso_days?: number;
        gross_margin_value?: number;
        gross_margin_pct?: number;
      };
    },
    staleTime: 300000,
    gcTime: 600000,
    retry: 2,
    retryDelay: (i) => Math.min(1000 * 2 ** i, 4000),
  });

  const numOrNull = (v: number | null | undefined) => (v === null || v === undefined ? null : Number(v));

  const dashboardStats: DashboardStats | undefined = overview
    ? {
        customersCount: overview.customers_count || 0,
        productsCount: overview.products_count || 0,
        invoicesCount: overview.invoices_count || 0,
        quotationsCount: overview.quotations_count || 0,
        invoiceTrend:
          overview.previous_period_invoices > 0
            ? ((overview.current_period_invoices - overview.previous_period_invoices) /
                overview.previous_period_invoices) *
              100
            : null,
      }
    : undefined;

  const financialKPIs: FinancialKPIs | undefined = overview
    ? {
        // The server returns JSON null for a key the caller's role may not see.
        // Keep it null: the KPI cards render a dash, and 0 would read as a real number.
        todayRevenue: numOrNull(overview.today_revenue),
        mtdRevenue: numOrNull(overview.mtd_revenue),
        outstandingAR: numOrNull(overview.outstanding_ar),
        overdueAR: numOrNull(overview.overdue_ar),
        cashBalance: numOrNull(overview.cash_balance),
        pendingApprovals: numOrNull(overview.pending_approvals),
        dsoDays:
          overview.outstanding_ar == null
            ? null
            : computeDso({ openReceivables: Number(overview.outstanding_ar), periodSales: overview.period_sales_90, periodDays: DSO_PERIOD_DAYS }),
        grossMarginValue: numOrNull(overview.gross_margin_value),
        grossMarginPct: numOrNull(overview.gross_margin_pct),
      }
    : undefined;

  const monthlyNames = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
  const monthlySalesData: MonthlySalesPoint[] | undefined = overview
    ? (() => {
        const map = new Map(overview.monthly_sales.map(m => [m.month, Number(m.sales)]));
        const out: MonthlySalesPoint[] = [];
        for (let i = 5; i >= 0; i--) {
          const d = new Date();
          d.setMonth(d.getMonth() - i);
          const key = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`;
          out.push({ name: monthlyNames[d.getMonth()], sales: map.get(key) ?? 0 });
        }
        return out;
      })()
    : undefined;

  const { data: tasks } = useQuery({
    queryKey: ['dashboard-tasks'],
    queryFn: async () => {
      const { data } = await supabase
        .from('tasks')
        .select('*')
        .eq('is_completed', false)
        .order('due_date', { ascending: true })
        .limit(5);
      return data || [];
    },
    staleTime: 60000,
    gcTime: 300000,
  });

  const { data: recentInvoices } = useQuery({
    queryKey: ['dashboard-recent-invoices'],
    queryFn: async () => {
      const { data } = await supabase
        .from('invoices')
        .select('id, invoice_number, total_amount, paid_amount, payment_status, due_date, created_at, customer_id, customers(name)')
        .order('created_at', { ascending: false })
        .limit(5);
      return (data || []) as unknown as InvoiceWithCustomer[];
    },
    staleTime: 60000,
    gcTime: 300000,
  });


  return {
    dashboardStats,
    financialKPIs,
    isStatsLoading,
    overviewError: overviewError as Error | null,
    isOverviewFetching,
    refetchOverview,
    monthlySalesData,
    tasks,
    recentInvoices,
  };
}
