import { useQuery } from '@tanstack/react-query';
import { supabase } from '@/integrations/supabase/client';
import { useAuth } from '@/hooks/useAuth';
import { handleAccountInactive, isAccountInactive } from '@/lib/accountInactive';

export interface SectionAccess {
  section: string;
  can_view: boolean;
  can_create: boolean;
  can_edit: boolean;
  can_delete: boolean;
}

export type SectionAction = 'view' | 'create' | 'edit' | 'delete';

/**
 * The caller's effective section permissions, resolved by the database
 * (check_section_permission: role grants + per-user overrides + admin).
 * This is the same source the permissions page and the RLS policies use, so a
 * page guard here and a query there can never disagree.
 */
export function useSectionAccess() {
  const { user, userRole } = useAuth();

  const { data, isLoading } = useQuery({
    queryKey: ['my-section-access', user?.id, userRole],
    queryFn: async (): Promise<SectionAccess[]> => {
      if (!user?.id) return [];
      const { data, error } = await supabase.rpc('my_section_access');
      if (error) {
        // A stopped account is not a permission problem: say so and end the session.
        if (isAccountInactive(error)) {
          void handleAccountInactive();
          return [];
        }
        console.error('[useSectionAccess] rpc error:', error);
        return [];
      }
      return (data || []) as SectionAccess[];
    },
    enabled: !!user?.id,
    staleTime: 60_000,
  });

  const rows = data || [];
  const isAdmin = userRole === 'admin';

  const can = (section: string | null, action: SectionAction = 'view'): boolean => {
    if (!section) return true;
    if (isAdmin) return true;
    const row = rows.find((r) => r.section === section);
    if (!row) return false;
    switch (action) {
      case 'view': return row.can_view === true;
      case 'create': return row.can_create === true;
      case 'edit': return row.can_edit === true;
      case 'delete': return row.can_delete === true;
      default: return false;
    }
  };

  return { rows, loading: isLoading, isAdmin, can };
}
