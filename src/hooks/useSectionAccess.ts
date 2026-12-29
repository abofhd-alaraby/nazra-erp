import { useQuery } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { useAuth } from "@/hooks/useAuth";
import {
  handleAccountInactive,
  isAccountInactive,
} from "@/lib/accountInactive";
import {
  sectionAllowed,
  type SectionAccess,
  type SectionAction,
} from "@/lib/sectionAccess";

export type { SectionAccess, SectionAction };

/**
 * The caller's effective section permissions, resolved by the database
 * (check_section_permission: role grants + per-user overrides + admin).
 * This is the same source the permissions page and the RLS policies use, so a
 * page guard here and a query there can never disagree.
 *
 * The decision itself lives in `sectionAllowed`, where it is tested.
 */
export function useSectionAccess() {
  const { user, userRole } = useAuth();

  const { data, isLoading } = useQuery({
    queryKey: ["my-section-access", user?.id, userRole],
    queryFn: async (): Promise<SectionAccess[]> => {
      if (!user?.id) return [];
      const { data, error } = await supabase.rpc("my_section_access");
      if (error) {
        // A stopped account is not a permission problem: say so and end the session.
        if (isAccountInactive(error)) {
          void handleAccountInactive();
          return [];
        }
        console.error("[useSectionAccess] rpc error:", error);
        return [];
      }
      return (data || []) as SectionAccess[];
    },
    enabled: !!user?.id,
    staleTime: 60_000,
  });

  const rows = data || [];
  const isAdmin = userRole === "admin";

  const can = (section: string, action: SectionAction = "view"): boolean =>
    sectionAllowed({ rows, isAdmin, section, action });

  return { rows, loading: isLoading, isAdmin, can };
}
