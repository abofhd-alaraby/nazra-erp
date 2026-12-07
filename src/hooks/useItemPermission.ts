import { useQuery } from '@tanstack/react-query';
import { supabase } from '@/integrations/supabase/client';
import { useAuth } from '@/hooks/useAuth';
import { logErrorSafely } from '@/lib/errorHandler';

/**
 * A single permission item from the permission catalog, read from the same function the
 * database enforces with (check_permission_item) — the UI does not keep its own copy of the rule.
 *
 * For display only: the authoritative check is the one inside the function that performs the
 * action (approve_invoice_posted, save_invoice_with_items, …).
 */
export function useItemPermission(itemKey: string) {
  const { user } = useAuth();

  const { data, isLoading } = useQuery({
    queryKey: ['item-permission', itemKey, user?.id],
    enabled: !!user?.id,
    staleTime: 60_000,
    queryFn: async (): Promise<boolean> => {
      const { data, error } = await supabase.rpc('check_permission_item', { _item_key: itemKey });
      if (error) {
        logErrorSafely(`useItemPermission.${itemKey}`, error);
        return false;
      }
      return data === true;
    },
  });

  return { allowed: data === true, isLoading };
}
