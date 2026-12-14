import { useQuery } from '@tanstack/react-query';
import { supabase } from '@/integrations/supabase/client';
import { useAuth } from '@/hooks/useAuth';
import type { Database } from '@/integrations/supabase/types';

export interface SidebarCounts {
  pendingInvoices: number;
  pendingSalesOrders: number;
  unreadNotifications: number;
  lowStockAlerts: number;
  openTasks: number;
  pendingQuotations: number;
  pendingPurchaseOrders: number;
}

/**
 * Quote statuses that still need attention. Same definition the /quotes page
 * uses for its own counters.
 */
const OPEN_QUOTE_STATUSES: Database['public']['Enums']['quote_status'][] = [
  'draft',
  'sent',
];

/**
 * Counts open quotes in the canonical `quotes` table, the one /quotes lists.
 *
 * `get_sidebar_counts` still counts the retired legacy `quotations` table, while
 * `/quotations` redirects to `/quotes`, which reads `quotes`. That left the badge
 * showing rows the page could never show (badge 3, page empty). The badge reads
 * the same table the page reads, so the two always agree.
 */
function useOpenQuoteCount(userId: string | undefined, enabled: boolean) {
  return useQuery({
    queryKey: ['sidebar-counts-quotes', userId],
    queryFn: async (): Promise<number> => {
      const { count, error } = await supabase
        .from('quotes')
        .select('id', { count: 'exact', head: true })
        .in('status', OPEN_QUOTE_STATUSES);

      if (error) {
        console.error('[useSidebarCounts] quotes count error:', error.message);
        return 0;
      }

      return count ?? 0;
    },
    enabled: !!userId && enabled,
    refetchInterval: 120000,
    staleTime: 60000,
  });
}

/**
 * Fetches all sidebar badge counts via a single RPC call
 * instead of 7 separate queries.
 */
export function useSidebarCounts(enabled = true) {
  const { user } = useAuth();

  const counts = useQuery({
    queryKey: ['sidebar-counts', user?.id],
    queryFn: async (): Promise<SidebarCounts> => {
      const { data, error } = await supabase.rpc('get_sidebar_counts');

      if (error) {
        console.error('[useSidebarCounts] RPC error:', error.message);
        return {
          pendingInvoices: 0,
          pendingSalesOrders: 0,
          unreadNotifications: 0,
          lowStockAlerts: 0,
          openTasks: 0,
          pendingQuotations: 0,
          pendingPurchaseOrders: 0,
        };
      }

      const d = data as Record<string, number>;
      return {
        pendingInvoices: d.pending_invoices ?? 0,
        pendingSalesOrders: d.pending_sales_orders ?? 0,
        unreadNotifications: d.unread_notifications ?? 0,
        lowStockAlerts: d.low_stock_alerts ?? 0,
        openTasks: d.open_tasks ?? 0,
        pendingQuotations: d.pending_quotations ?? 0,
        pendingPurchaseOrders: d.pending_purchase_orders ?? 0,
      };
    },
    enabled: !!user?.id && enabled,
    refetchInterval: 120000,
    staleTime: 60000,
  });

  const openQuotes = useOpenQuoteCount(user?.id, enabled);

  // The quotation badge describes the canonical table, not the legacy one the
  // RPC still counts, so it is replaced here rather than added to.
  return {
    ...counts,
    data: counts.data
      ? { ...counts.data, pendingQuotations: openQuotes.data ?? 0 }
      : undefined,
  };
}
