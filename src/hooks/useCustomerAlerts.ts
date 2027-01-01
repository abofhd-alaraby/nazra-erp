import { useMemo } from "react";
import { useQuery } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { useAlertSettings } from "./useAlertSettings";
import { formatNumber, formatMoney } from "@/lib/format";
import { useMoneyVisibility } from "@/hooks/useMoneyVisibility";

export type AlertType =
  | "credit_exceeded"
  | "overdue_payment"
  | "credit_approaching"
  | "upcoming_due"
  | "vip_no_contact"
  | "sales_decline"
  | "inactive"
  | "new_customer";

export type AlertSeverity = "error" | "warning" | "info" | "success";

export interface CustomerAlert {
  type: AlertType;
  severity: AlertSeverity;
  priority: number; // lower = more important
  customerId: string;
  customerName: string;
  customerPhone?: string | null;
  message: string;
  amount?: number;
}

// Priority map (fixed severity ordering)
const PRIORITY: Record<AlertType, number> = {
  credit_exceeded: 1,
  overdue_payment: 2,
  credit_approaching: 3,
  upcoming_due: 4,
  vip_no_contact: 5,
  sales_decline: 6,
  inactive: 7,
  new_customer: 8,
};

// The customer columns these alerts read. The two money fields are optional
// because a refused role never asks for them.
interface AlertCustomerRow {
  id: string;
  name: string;
  phone: string | null;
  current_balance?: number | null;
  credit_limit?: number | null;
  last_transaction_date: string | null;
  last_communication_at: string | null;
  last_activity_at: string | null;
  is_active: boolean;
  vip_level: string | null;
  created_at: string;
  invoice_count_cached: number | null;
}

// Typed joined invoice row
interface InvoiceWithCustomer {
  id: string;
  customer_id: string;
  invoice_number: string;
  // Absent for a role the money gate refuses: the columns are never requested.
  total_amount?: number | null;
  paid_amount?: number | null;
  due_date: string | null;
  created_at: string;
  customers: { name: string; phone: string | null } | null;
}

export function useCustomerAlerts(enabled = true) {
  const { settings } = useAlertSettings();
  // Balance and credit alerts are money: a role the gate refuses gets neither the
  // columns nor the alerts built from them. The two flags are part of each query
  // key so a cached answer is never reused across two roles.
  const { canSeeCustomerMoney, canSeeInvoiceMoney } = useMoneyVisibility();

  const {
    data: customers,
    error: customersError,
    refetch: refetchCustomers,
  } = useQuery({
    queryKey: ["customer-alerts-data", canSeeCustomerMoney],
    queryFn: async () => {
      // total_purchases_cached was selected and never read: dropped for every role.
      // customers no longer returns the two money columns, and customers_safe has
      // neither last_communication_at nor invoice_count_cached, so the money comes
      // from the view and joins on id. The view masks the value for a role that may
      // not see it: NULL closes the alert quietly, with no error and no refusal.
      const base = supabase
        .from("customers")
        .select(
          "id, name, phone, last_transaction_date, last_communication_at, last_activity_at, is_active, vip_level, created_at, invoice_count_cached",
        )
        .eq("is_active", true);
      if (!canSeeCustomerMoney) {
        const { data, error } = await base;
        if (error) throw error;
        return (data ?? []).map((c) => ({
          ...c,
          current_balance: null,
          credit_limit: null,
        })) as AlertCustomerRow[];
      }
      const [
        { data: rows, error: rowsError },
        { data: money, error: moneyError },
      ] = await Promise.all([
        base,
        supabase
          .from("customers_safe")
          .select("id, current_balance, credit_limit")
          .eq("is_active", true),
      ]);
      if (rowsError) throw rowsError;
      if (moneyError) throw moneyError;
      const moneyById = new Map((money ?? []).map((m) => [m.id, m]));
      return (rows ?? []).map((c) => ({
        ...c,
        current_balance: moneyById.get(c.id)?.current_balance ?? null,
        credit_limit: moneyById.get(c.id)?.credit_limit ?? null,
      })) as AlertCustomerRow[];
    },
    staleTime: 300000,
    enabled,
  });

  const {
    data: overdueInvoices,
    error: overdueInvoicesError,
    refetch: refetchOverdueInvoices,
  } = useQuery({
    queryKey: ["overdue-invoices-alerts", canSeeInvoiceMoney],
    queryFn: async () => {
      if (!canSeeInvoiceMoney) {
        const { data, error } = await supabase
          .from("invoices")
          .select(
            "id, customer_id, invoice_number, due_date, created_at, customers(name, phone)",
          )
          .neq("payment_status", "paid")
          .not("due_date", "is", null)
          .lt("due_date", new Date().toISOString());
        if (error) throw error;
        return (data ?? []) as InvoiceWithCustomer[];
      }
      const { data, error } = await supabase
        .from("invoices")
        .select(
          "id, customer_id, invoice_number, total_amount, paid_amount, due_date, created_at, customers(name, phone)",
        )
        .neq("payment_status", "paid")
        .not("due_date", "is", null)
        .lt("due_date", new Date().toISOString());
      if (error) throw error;
      return (data ?? []) as InvoiceWithCustomer[];
    },
    staleTime: 300000,
    enabled,
  });

  const {
    data: upcomingInvoices,
    error: upcomingInvoicesError,
    refetch: refetchUpcomingInvoices,
  } = useQuery({
    queryKey: [
      "upcoming-due-invoices-alerts",
      settings.upcomingDueDays,
      canSeeInvoiceMoney,
    ],
    queryFn: async () => {
      const now = new Date();
      const futureDate = new Date(
        now.getTime() + settings.upcomingDueDays * 86400000,
      );
      if (!canSeeInvoiceMoney) {
        const { data, error } = await supabase
          .from("invoices")
          .select(
            "id, customer_id, invoice_number, due_date, created_at, customers(name, phone)",
          )
          .neq("payment_status", "paid")
          .not("due_date", "is", null)
          .gte("due_date", now.toISOString())
          .lte("due_date", futureDate.toISOString());
        if (error) throw error;
        return (data ?? []) as InvoiceWithCustomer[];
      }
      const { data, error } = await supabase
        .from("invoices")
        .select(
          "id, customer_id, invoice_number, total_amount, paid_amount, due_date, created_at, customers(name, phone)",
        )
        .neq("payment_status", "paid")
        .not("due_date", "is", null)
        .gte("due_date", now.toISOString())
        .lte("due_date", futureDate.toISOString());
      if (error) throw error;
      return (data ?? []) as InvoiceWithCustomer[];
    },
    staleTime: 300000,
    enabled: enabled && settings.enableUpcomingDue,
  });

  // Monthly sales comparison for decline detection — server-side aggregation
  // (replaces 60-day full invoice fetch + client-side bucketing)
  const {
    data: monthlySales,
    error: monthlySalesError,
    refetch: refetchMonthlySales,
  } = useQuery({
    queryKey: ["monthly-sales-alerts"],
    queryFn: async () => {
      const map = new Map<
        string,
        { recent: number; previous: number; name: string; phone: string | null }
      >();
      const { data, error } = await supabase.rpc("get_monthly_sales_decline");
      if (error) throw error;
      if (!data) return map;
      (
        data as Array<{
          customer_id: string;
          customer_name: string;
          customer_phone: string | null;
          recent_sales: number;
          previous_sales: number;
        }>
      ).forEach((row) => {
        map.set(row.customer_id, {
          recent: Number(row.recent_sales) || 0,
          previous: Number(row.previous_sales) || 0,
          name: row.customer_name,
          phone: row.customer_phone,
        });
      });
      return map;
    },
    staleTime: 300000,
    enabled: enabled && settings.enableSalesDecline,
  });

  const alerts = useMemo<CustomerAlert[]>(() => {
    const result: CustomerAlert[] = [];
    const severityOrder: AlertSeverity[] = [
      "error",
      "warning",
      "info",
      "success",
    ];
    const minIdx =
      settings.minSeverity === "error"
        ? 0
        : settings.minSeverity === "warning"
          ? 1
          : 3;

    const shouldInclude = (sev: AlertSeverity) =>
      severityOrder.indexOf(sev) <= minIdx;

    // 1. Credit exceeded
    if (settings.enableCreditExceeded && canSeeCustomerMoney) {
      customers?.forEach((c) => {
        // القيمتين مش في نتيجة الاستعلام (صلاحية مسحوبة): بترجع undefined،
        // فالتنبيه بيقفل بهدوء — لا خطأ ولا رسالة «مش من حقك».
        const balance = Number(
          (c as { current_balance?: number | null }).current_balance || 0,
        );
        const limit = Number(
          (c as { credit_limit?: number | null }).credit_limit || 0,
        );
        if (limit > 0 && balance >= limit && shouldInclude("error")) {
          result.push({
            type: "credit_exceeded",
            severity: "error",
            priority: PRIORITY.credit_exceeded,
            customerId: c.id,
            customerName: c.name,
            customerPhone: c.phone,
            amount: balance,
            message: `العميل "${c.name}" تجاوز حد الائتمان (${formatNumber(balance)} / ${formatMoney(limit)})`,
          });
        }
      });
    }

    // 2. Overdue invoices
    if (settings.enableOverduePayment) {
      overdueInvoices?.forEach((inv) => {
        const daysOverdue = Math.floor(
          (Date.now() - new Date(inv.due_date!).getTime()) / 86400000,
        );
        const customerName = inv.customers?.name || "عميل";
        const sev: AlertSeverity =
          daysOverdue > settings.overdueDaysThreshold ? "error" : "warning";
        if (shouldInclude(sev)) {
          result.push({
            type: "overdue_payment",
            severity: sev,
            priority: PRIORITY.overdue_payment,
            customerId: inv.customer_id,
            customerName,
            customerPhone: inv.customers?.phone,
            ...(canSeeInvoiceMoney
              ? {
                  amount:
                    Number(inv.total_amount || 0) -
                    Number(inv.paid_amount || 0),
                }
              : {}),
            message: `فاتورة ${inv.invoice_number} متأخرة ${daysOverdue} يوم — ${customerName}`,
          });
        }
      });
    }

    // 3. Credit approaching
    if (settings.enableCreditApproaching && canSeeCustomerMoney) {
      customers?.forEach((c) => {
        // القيمتين مش في نتيجة الاستعلام (صلاحية مسحوبة): بترجع undefined،
        // فالتنبيه بيقفل بهدوء — لا خطأ ولا رسالة «مش من حقك».
        const balance = Number(
          (c as { current_balance?: number | null }).current_balance || 0,
        );
        const limit = Number(
          (c as { credit_limit?: number | null }).credit_limit || 0,
        );
        const threshold = limit * (settings.creditWarningPercent / 100);
        if (
          limit > 0 &&
          balance >= threshold &&
          balance < limit &&
          shouldInclude("warning")
        ) {
          const pct = Math.round((balance / limit) * 100);
          result.push({
            type: "credit_approaching",
            severity: "warning",
            priority: PRIORITY.credit_approaching,
            customerId: c.id,
            customerName: c.name,
            customerPhone: c.phone,
            amount: balance,
            message: `العميل "${c.name}" وصل ${pct}% من حد الائتمان (${formatNumber(balance)} / ${formatMoney(limit)})`,
          });
        }
      });
    }

    // 4. Upcoming due invoices
    if (settings.enableUpcomingDue && shouldInclude("warning")) {
      upcomingInvoices?.forEach((inv) => {
        const daysUntil = Math.ceil(
          (new Date(inv.due_date!).getTime() - Date.now()) / 86400000,
        );
        const customerName = inv.customers?.name || "عميل";
        result.push({
          type: "upcoming_due",
          severity: "warning",
          priority: PRIORITY.upcoming_due,
          customerId: inv.customer_id,
          customerName,
          customerPhone: inv.customers?.phone,
          amount: Number(inv.total_amount || 0) - Number(inv.paid_amount || 0),
          message: `فاتورة ${inv.invoice_number} تستحق خلال ${daysUntil} يوم — ${customerName}`,
        });
      });
    }

    // 5. VIP without contact
    if (settings.enableVipNoContact && shouldInclude("warning")) {
      const threshold = Date.now() - settings.vipNoContactDays * 86400000;
      customers?.forEach((c) => {
        if (c.vip_level === "regular") return;
        const lastComm = c.last_communication_at
          ? new Date(c.last_communication_at).getTime()
          : 0;
        if (lastComm < threshold) {
          const days = lastComm
            ? Math.floor((Date.now() - lastComm) / 86400000)
            : settings.vipNoContactDays;
          result.push({
            type: "vip_no_contact",
            severity: "warning",
            priority: PRIORITY.vip_no_contact,
            customerId: c.id,
            customerName: c.name,
            customerPhone: c.phone,
            message: `عميل VIP "${c.name}" بدون تواصل منذ ${days} يوم`,
          });
        }
      });
    }

    // 6. Sales decline (monthly comparison)
    if (settings.enableSalesDecline && shouldInclude("info") && monthlySales) {
      monthlySales.forEach((data, customerId) => {
        if (data.previous > 0) {
          const declinePercent =
            ((data.previous - data.recent) / data.previous) * 100;
          if (declinePercent >= settings.salesDeclinePercent) {
            result.push({
              type: "sales_decline",
              severity: "info",
              priority: PRIORITY.sales_decline,
              customerId,
              customerName: data.name,
              customerPhone: data.phone,
              amount: data.recent,
              message: `انخفاض مبيعات "${data.name}" بنسبة ${Math.round(declinePercent)}% هذا الشهر`,
            });
          }
        }
      });
    }

    // 7. Inactive 90+ days
    if (settings.enableInactive && shouldInclude("info")) {
      const inactiveThreshold = Date.now() - settings.inactiveDays * 86400000;
      customers?.forEach((c) => {
        if (c.last_transaction_date) {
          const lastDate = new Date(c.last_transaction_date).getTime();
          if (lastDate < inactiveThreshold) {
            const days = Math.floor((Date.now() - lastDate) / 86400000);
            result.push({
              type: "inactive",
              severity: "info",
              priority: PRIORITY.inactive,
              customerId: c.id,
              customerName: c.name,
              customerPhone: c.phone,
              message: `العميل "${c.name}" غير نشط منذ ${days} يوم`,
            });
          }
        }
      });
    }

    // 8. New customers without invoices
    if (settings.enableNewCustomer && shouldInclude("success")) {
      customers?.forEach((c) => {
        if (Number(c.invoice_count_cached || 0) === 0) {
          result.push({
            type: "new_customer",
            severity: "success",
            priority: PRIORITY.new_customer,
            customerId: c.id,
            customerName: c.name,
            customerPhone: c.phone,
            message: `عميل جديد "${c.name}" — أنشئ أول فاتورة`,
          });
        }
      });
    }

    // Sort by priority (fixed severity ordering)
    result.sort((a, b) => a.priority - b.priority);
    return result;
  }, [
    customers,
    overdueInvoices,
    upcomingInvoices,
    monthlySales,
    settings,
    canSeeCustomerMoney,
    canSeeInvoiceMoney,
  ]);

  // Group by type
  const alertsByType = useMemo(() => {
    const map = new Map<AlertType, CustomerAlert[]>();
    alerts.forEach((a) => {
      const list = map.get(a.type) || [];
      list.push(a);
      map.set(a.type, list);
    });
    return map;
  }, [alerts]);

  // Build a set of customer IDs that have alerts (for highlighting)
  const alertedCustomerIds = useMemo(() => {
    const set = new Set<string>();
    alerts.forEach((a) => set.add(a.customerId));
    return set;
  }, [alerts]);

  // Count per customer
  const alertCountByCustomer = useMemo(() => {
    const map = new Map<string, number>();
    alerts.forEach((a) =>
      map.set(a.customerId, (map.get(a.customerId) || 0) + 1),
    );
    return map;
  }, [alerts]);

  // Severity-based error customers (for highlight)
  const errorCustomerIds = useMemo(() => {
    const set = new Set<string>();
    alerts
      .filter((a) => a.severity === "error")
      .forEach((a) => set.add(a.customerId));
    return set;
  }, [alerts]);

  const errorAlerts = alerts.filter((a) => a.severity === "error");
  const warningAlerts = alerts.filter((a) => a.severity === "warning");
  const infoAlerts = alerts.filter((a) => a.severity === "info");
  const successAlerts = alerts.filter((a) => a.severity === "success");

  // A failed read is reported, not swallowed into "no alerts". The banner that
  // renders this says the alerts could not be loaded and offers a retry: a
  // missing credit-limit warning must never look like a customer who is fine.
  const alertsError = (customersError ??
    overdueInvoicesError ??
    upcomingInvoicesError ??
    monthlySalesError) as Error | null;

  return {
    alerts,
    alertsByType,
    errorAlerts,
    warningAlerts,
    infoAlerts,
    successAlerts,
    totalAlerts: alerts.length,
    alertedCustomerIds,
    alertCountByCustomer,
    errorCustomerIds,
    alertsError: alertsError ?? null,
    refetchAlerts: () => {
      void refetchCustomers();
      void refetchOverdueInvoices();
      void refetchUpcomingInvoices();
      void refetchMonthlySales();
    },
  };
}
