/**
 * Custom hook for Dashboard data fetching.
 * Centralizes all dashboard queries into one place.
 */

import { useQuery } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { markPhase } from "@/lib/bootMarks";
import { DSO_PERIOD_DAYS } from "@/lib/dashboard/dso";
import {
  DASHBOARD_ERROR_MESSAGES,
  describeDashboardError,
  describeRepairFailure,
  describeTenantRepair,
  describeTenantRepairError,
  mapOverviewToFinancialKPIs,
  type DashboardOverviewPayload,
} from "@/lib/dashboard/overview";
import {
  isMoneyDeniedError,
  markMoneyDenied,
} from "@/lib/invoices/moneyAccess";
import { useMoneyVisibility } from "@/hooks/useMoneyVisibility";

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
  todayRevenue: number;
  mtdRevenue: number;
  outstandingAR: number;
  overdueAR: number;
  cashBalance: number;
  pendingApprovals: number;
  /** null = not enough sales in the period to compute a meaningful DSO */
  dsoDays: number | null;
  /**
   * null = the server withheld the margin (a line item points at another
   * company's product, so the margin would be incomplete). null is not zero:
   * an incomplete margin shown as 0 reads as a real, terrible margin.
   */
  grossMarginValue: number | null;
  grossMarginPct: number | null;
  /** Counts stay; the amounts behind them are not this caller's to see. */
  moneyRestricted?: boolean;
  /** The server's own marker for a partial answer. The card reads this, not a guess. */
  integrity?: DashboardIntegrity | null;
}

/**
 * `integrity` from get_dashboard_overview: which fields the server withheld, why,
 * and which are estimates. The card reads these names instead of guessing from a
 * single code: a withheld percentage does not mean the margin amount is missing.
 */
export interface DashboardIntegrity {
  suspect_rows?: number;
  /** invoices in the month whose total is not the sum of this company's lines */
  basis_rows?: number;
  /** margin rows whose product cost is unknown and entered the margin as zero */
  unknown_cost_rows?: number;
  /** how many line items the month's margin is computed from (0 = no lines at all) */
  margin_rows?: number;
  /**
   * (مراجعة ١٠١، البند ٢) line items in the month whose invoice is not approved yet.
   * Without it, a month full of draft invoices looks exactly like an empty month.
   */
  month_items_unapproved?: number;
  /** (مراجعة الشريك، البند ٤) فواتير ملغية: حالة تالتة، مش «غير معتمدة». */
  month_items_cancelled?: number;
  /** (مراجعة الشريك، البند ٤) تغطية الاعتماد على محور مستقل: pending_only · partial · all_approved */
  approval_state?: string | null;
  /** (قرار المراجع) بنود الشهر المستبعدة بفلتر الشركة — معلنة مش صامتة. */
  cross_tenant_rows?: number;
  /**
   * (مراجعة ١٠١، البند ٢) the server's single explicit margin state:
   * `suspect_rows` · `pending_approval` · `no_rows` · `zero_revenue` · `estimated` ·
   * `complete`. The card reads this instead of inferring a reason from counters, and
   * an absent state is rendered as "reason not available", never as a specific claim.
   */
  margin_state?: string | null;
  /** which revenue figure the margin percentage is divided by */
  margin_basis?: string | null;
  /** fields the server withheld — these are absent, not zero */
  partial_fields?: string[];
  /** fields that are present but estimated (an unknown cost entered as zero) */
  estimated_fields?: string[];
  code?: string | null;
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
  // The field permissions answer what the overview's money_restricted flag will
  // say once the gate is applied in the database: until then this is the only
  // answer, and either one refusing keeps the amounts off the wire.
  const { canSeeInvoiceMoney } = useMoneyVisibility();
  // Single RPC returns counts + trend + monthly sales (Phase 3)
  const {
    data: overview,
    isLoading: isStatsLoading,
    error: overviewError,
    refetch: refetchOverview,
    isFetching: isOverviewFetching,
  } = useQuery({
    queryKey: ["dashboard-overview", canSeeInvoiceMoney],
    queryFn: async () => {
      markPhase("first_rpc_start");
      const { data, error } = await supabase.rpc("get_dashboard_overview");
      // (مراجعة ١٠١، البند ٤) الأخطاء بتوصل للمستخدم بمعناها: `ACCOUNT_INACTIVE`
      // كان بيطلع كنص تقني خام. التحويل في `describeDashboardError` ومقيس في اختباره.
      if (error) {
        // (مراجعة الشريك، البند ١) «الحساب غير نشط» بتيجي من `get_current_tenant()`
        // **قبل** أي وصول لدالة الإصلاح، فحالة «مفيش ملف شخصي» ما كانتش قابلة للوصول
        // من مسار اللوحة. بننده دالة الإصلاح هنا **للتشخيص بس** (هي مابتكتبش حاجة في
        // الحالة دي) عشان نفرّق «موقوف» عن «ملف ناقص» قبل ما نعرض رسالة.
        if (
          /ACCOUNT_INACTIVE/i.test(
            String((error as { message?: string })?.message ?? ""),
          )
        ) {
          // (مراجعة الشريك، البند ٥) تشخيص **بلا كتابة**: `_dry_run` بيرجّع الحالة
          // اللي كانت هتحصل من غير ما يلمس صف.
          const probe = await supabase.rpc("ensure_default_tenant", {
            _dry_run: true,
          });
          const probePayload = probe.data as {
            status?: string;
            profile_active_null?: boolean;
          } | null;
          const status = probePayload?.status;
          if (status === "no_profile") {
            throw new Error(DASHBOARD_ERROR_MESSAGES.noProfile, {
              cause: error,
            });
          }
          if (status === "inactive") {
            const named = describeTenantRepair(status, probePayload);
            throw new Error(
              named.message ?? DASHBOARD_ERROR_MESSAGES.inactive,
              {
                cause: error,
              },
            );
          }
          throw describeDashboardError(error);
        }
        throw describeDashboardError(error);
      }
      let overview = data as DashboardOverviewPayload | null;
      // The server answers `no_tenant` when the caller's membership is not marked
      // as default. That is a state the person can act on, not a broken dashboard:
      // say so instead of drawing zeroed cards that look like real figures.
      // (مراجعة ١٠١، البند ٧) ولو كان فيه عضوية بلا افتراضية، التطبيق بيصلّحها بنفسه
      // بدل ما يبعت المستخدم لمدير النظام في حالة التطبيق يقدر يحلها.
      if (overview?.error === "no_tenant") {
        const repair = await supabase.rpc("ensure_default_tenant");
        // (مراجعة الشريك، بند الترتيب) لو الترحيل لسه ما اتطبقش، الدالة مش موجودة.
        // ده ترتيب طرح مش خطأ المستخدم: بنقع على رسالة «مفيش شركة» المفهومة، ومبنرميش
        // خطأ الدالة الخام على الشاشة.
        // (مراجعة الشريك، البند ٣) الفشل هنا مش بالضرورة «مفيش شركة»: بنفرّق
        // «الدالة مش موجودة» (ترتيب طرح) عن فشل شبكة/صلاحية، ولكل واحد رسالته.
        if (repair.error) throw describeRepairFailure(repair.error);
        const repairPayload = repair.data as {
          status?: string;
          profile_active_null?: boolean;
        } | null;
        // (٢ يناير) أرضية وقت التشغيل: الحالة الخام بتتحفظ في `cause` مع الرسالة،
        // فالحالة اللي الحارس النصي مش شايفها بتوصل «مش معروفة» + أثر للتصحيح.
        const outcome = describeTenantRepairError(
          repairPayload?.status,
          repairPayload,
        );
        if (!outcome.retry) throw outcome.error ?? new Error("");
        const retried = await supabase.rpc("get_dashboard_overview");
        if (retried.error) throw describeDashboardError(retried.error);
        overview = retried.data as DashboardOverviewPayload | null;
        if (overview?.error === "no_tenant") {
          throw new Error(
            "فيه عضوية ليك بس مش محددة كافتراضية، والإصلاح التلقائي ما نجحش. راجع مدير النظام.",
          );
        }
      }
      markPhase("first_rpc_done");
      const payload = overview;
      const restricted = payload?.money_restricted === true;
      // A restricted caller gets counts only. Asking for invoice money would be
      // refused, and the refusal would turn the whole dashboard into an error page.
      let periodSales = 0;
      if (!restricted && canSeeInvoiceMoney) {
        const since = new Date(
          Date.now() - DSO_PERIOD_DAYS * 86400000,
        ).toISOString();
        const { data: periodRows, error: salesError } = await supabase
          .from("invoices")
          .select("total_amount")
          .gte("created_at", since)
          .neq("status", "cancelled");
        if (salesError) throw salesError;
        periodSales =
          Math.round(
            (periodRows ?? []).reduce(
              (s, r) => s + Number(r.total_amount ?? 0),
              0,
            ) * 100,
          ) / 100;
      }
      return {
        ...(payload as object),
        period_sales_90: periodSales,
        money_restricted: restricted,
      } as {
        period_sales_90: number;
        customers_count: number;
        products_count: number;
        invoices_count: number;
        quotations_count: number;
        current_period_invoices: number;
        previous_period_invoices: number;
        monthly_sales?: { month: string; sales: number }[];
        /** The money gate answered: this caller gets counts only, no amounts. */
        money_restricted?: boolean;
        /** The dashboard's own marker: partial answer, named fields withheld. */
        integrity?: DashboardIntegrity | null;
        today_revenue?: number;
        mtd_revenue?: number;
        outstanding_ar?: number;
        overdue_ar?: number;
        cash_balance?: number;
        pending_approvals?: number;
        dso_days?: number;
        /** null = withheld by the server (see `integrity`), never a zero stand-in. */
        gross_margin_value?: number | null;
        gross_margin_pct?: number | null;
      };
    },
    staleTime: 300000,
    gcTime: 600000,
    retry: 2,
    retryDelay: (i) => Math.min(1000 * 2 ** i, 4000),
  });

  const dashboardStats: DashboardStats | undefined = overview
    ? {
        customersCount: overview.customers_count || 0,
        productsCount: overview.products_count || 0,
        invoicesCount: overview.invoices_count || 0,
        quotationsCount: overview.quotations_count || 0,
        invoiceTrend:
          overview.previous_period_invoices > 0
            ? ((overview.current_period_invoices -
                overview.previous_period_invoices) /
                overview.previous_period_invoices) *
              100
            : null,
      }
    : undefined;

  // (مراجعة ١٠١، البند ٣) الخريطة دالة نقية في `lib/dashboard/overview` — الاختبار
  // بيمشي من **حمولة الخادم الفعلية** عبرها للكارت، فالوصلة نفسها مقاسة.
  const financialKPIs: FinancialKPIs | undefined = overview
    ? mapOverviewToFinancialKPIs(overview, overview.period_sales_90)
    : undefined;

  const monthlyNames = [
    "يناير",
    "فبراير",
    "مارس",
    "أبريل",
    "مايو",
    "يونيو",
    "يوليو",
    "أغسطس",
    "سبتمبر",
    "أكتوبر",
    "نوفمبر",
    "ديسمبر",
  ];
  const monthlySalesData: MonthlySalesPoint[] | undefined = overview
    ? (() => {
        const map = new Map(
          (overview.monthly_sales ?? []).map((m) => [m.month, Number(m.sales)]),
        );
        const out: MonthlySalesPoint[] = [];
        for (let i = 5; i >= 0; i--) {
          const d = new Date();
          d.setMonth(d.getMonth() - i);
          const key = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}`;
          out.push({
            name: monthlyNames[d.getMonth()],
            sales: map.get(key) ?? 0,
          });
        }
        return out;
      })()
    : undefined;

  const {
    data: tasks,
    error: tasksError,
    refetch: refetchTasks,
  } = useQuery({
    queryKey: ["dashboard-tasks"],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("tasks")
        .select("*")
        .eq("is_completed", false)
        .order("due_date", { ascending: true })
        .limit(5);
      if (error) throw error;
      return data ?? [];
    },
    staleTime: 60000,
    gcTime: 300000,
  });

  const {
    data: recentInvoices,
    error: recentInvoicesError,
    refetch: refetchRecentInvoices,
  } = useQuery({
    queryKey: ["dashboard-recent-invoices"],
    queryFn: async () => {
      // The five rows feed a widget that prints an amount and hands it to the
      // quick actions, so the columns stay until the widget can render without
      // them; it is on the next-batch list in the inventory.
      const { data, error } = await supabase
        .from("invoices")
        .select(
          "id, invoice_number, total_amount, paid_amount, payment_status, due_date, created_at, customer_id, customers(name)",
        )
        .order("created_at", { ascending: false })
        .limit(5);
      if (error) throw error;
      return (data ?? []) as unknown as InvoiceWithCustomer[];
    },
    staleTime: 60000,
    gcTime: 300000,
  });

  // A refused money read is a permission answer, not a failure: mark the
  // session and stay quiet instead of showing the dashboard error banner.
  const moneyDenied = isMoneyDeniedError(overviewError);
  if (moneyDenied) markMoneyDenied();

  return {
    dashboardStats,
    financialKPIs,
    moneyDenied,
    isStatsLoading,
    overviewError: moneyDenied ? null : (overviewError as Error | null),
    isOverviewFetching,
    refetchOverview,
    monthlySalesData,
    tasks,
    recentInvoices,
    // A widget whose query failed must say so. The hook never hides the error
    // behind an empty array: an empty list and a failed read look identical to
    // the user, and only one of them is worth retrying.
    tasksError: (tasksError as Error | null) ?? null,
    refetchTasks,
    recentInvoicesError: (recentInvoicesError as Error | null) ?? null,
    refetchRecentInvoices,
  };
}
