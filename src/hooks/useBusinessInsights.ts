import { useMemo } from 'react';
import { useCustomerAlerts } from './useCustomerAlerts';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '@/integrations/supabase/client';
import { formatNumber, formatMoney } from '@/lib/format';
import { isMoneyDeniedError, markMoneyDenied } from '@/lib/invoices/moneyAccess';


export interface BusinessInsight {
  id: string;
  type: 'credit_exceeded' | 'overdue_payment' | 'inactive_customer' | 'low_stock' | 'cash_flow_risk' | 'all_clear';
  severity: 'error' | 'warning' | 'info' | 'success';
  title: string;
  message: string;
  action?: { label: string; href: string };
  count?: number;
}

export function useBusinessInsights() {
  const { errorAlerts, warningAlerts, infoAlerts } = useCustomerAlerts();

  // Low stock products — server-side aggregation (no full table scan on client)
  const { data: lowStockProducts, error: lowStockError } = useQuery({
    queryKey: ['insights-low-stock'],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('get_low_stock_products');
      if (error) throw error;
      return data ?? [];
    },
    staleTime: 300000,
  });

  // Unpaid invoices summary — server-side SUM/COUNT instead of fetching every row
  const { data: cashFlowData, error: cashFlowError } = useQuery({
    queryKey: ['insights-cash-flow'],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('get_unpaid_invoices_summary');
      if (isMoneyDeniedError(error)) { markMoneyDenied(); return null; }
      if (error) throw error;
      if (!data || data.length === 0) return { totalUnpaid: 0, count: 0 };
      const row = data[0] as { total_unpaid: number; invoice_count: number };
      return { totalUnpaid: Number(row.total_unpaid) || 0, count: Number(row.invoice_count) || 0 };
    },
    staleTime: 300000,
  });

  const insights = useMemo<BusinessInsight[]>(() => {
    const result: BusinessInsight[] = [];

    // Credit exceeded alerts (highest priority)
    if (errorAlerts.length > 0) {
      result.push({
        id: 'credit-exceeded',
        type: 'credit_exceeded',
        severity: 'error',
        title: 'تجاوز حد الائتمان',
        message: `${errorAlerts.length} عميل تجاوز حد الائتمان المسموح`,
        action: { label: 'عرض العملاء', href: '/customers' },
        count: errorAlerts.length,
      });
    }

    // Overdue payments
    const overdueAlerts = warningAlerts.filter(a => a.type === 'overdue_payment');
    if (overdueAlerts.length > 0) {
      result.push({
        id: 'overdue-payments',
        type: 'overdue_payment',
        severity: 'warning',
        title: 'فواتير متأخرة',
        message: `${overdueAlerts.length} فاتورة متأخرة عن موعد السداد`,
        action: { label: 'عرض الفواتير', href: '/invoices' },
        count: overdueAlerts.length,
      });
    }

    // Low stock
    if (lowStockProducts && lowStockProducts.length > 0) {
      result.push({
        id: 'low-stock',
        type: 'low_stock',
        severity: 'warning',
        title: 'مخزون منخفض',
        message: `${lowStockProducts.length} منتج تحت الحد الأدنى`,
        action: { label: 'عرض المنتجات', href: '/products' },
        count: lowStockProducts.length,
      });
    }

    // Cash flow risk
    if (cashFlowData && cashFlowData.totalUnpaid > 50000) {
      result.push({
        id: 'cash-flow',
        type: 'cash_flow_risk',
        severity: 'warning',
        title: 'مخاطر تدفق نقدي',
        message: `${formatMoney(cashFlowData.totalUnpaid)} مستحقات غير محصلة (${cashFlowData.count} فاتورة)`,
        action: { label: 'عرض المدفوعات', href: '/payments' },
      });
    }

    // Inactive customers
    if (infoAlerts.length > 0) {
      result.push({
        id: 'inactive-customers',
        type: 'inactive_customer',
        severity: 'info',
        title: 'عملاء غير نشطين',
        message: `${infoAlerts.length} عميل بدون نشاط منذ 90+ يوم`,
        action: { label: 'عرض العملاء', href: '/customers' },
        count: infoAlerts.length,
      });
    }

    // A read that failed is not "all clear". This list is the one place a busy
    // owner checks for trouble, so an unreadable section says so instead of
    // telling them everything is under control.
    const unreadable: string[] = [];
    if (lowStockError) unreadable.push('المخزون');
    if (cashFlowError) unreadable.push('المستحقات');
    if (unreadable.length > 0) {
      result.push({
        id: 'unreadable',
        type: 'cash_flow_risk',
        severity: 'warning',
        title: 'مقدرناش نقرا كل المؤشرات',
        message: `تعذّرت قراءة: ${unreadable.join(' · ')} — المؤشرات دي مش معروضة، مش إنها سليمة.`,
        action: { label: 'تحديث', href: '/' },
      });
    }

    // All clear
    if (result.length === 0) {
      result.push({
        id: 'all-clear',
        type: 'all_clear',
        severity: 'success',
        title: 'كل شيء تحت السيطرة',
        message: 'لا توجد تنبيهات تحتاج انتباهك حالياً',
      });
    }

    return result;
  }, [errorAlerts, warningAlerts, infoAlerts, lowStockProducts, cashFlowData, lowStockError, cashFlowError]);

  return {
    insights,
    hasAlerts: insights.length > 0 && insights[0].type !== 'all_clear',
    totalAlerts: insights.filter(i => i.type !== 'all_clear').length,
  };
}
