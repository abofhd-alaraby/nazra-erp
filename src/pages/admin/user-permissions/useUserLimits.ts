import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import type { LimitsView } from "./LimitsPanel";

// the generated Supabase types do not know these functions yet
// eslint-disable-next-line @typescript-eslint/no-explicit-any
const db = supabase as any;

type LimitKey = "invoice" | "credit" | "discount";

const num = (v: unknown): number | null =>
  v === null || v === undefined ? null : Number(v);

/** reads get_user_limits and writes through save_user_limits (audited in the database) */
export function useUserLimits(userId: string) {
  const qc = useQueryClient();

  const q = useQuery({
    queryKey: ["user_limits", userId],
    enabled: Boolean(userId),
    queryFn: async () => {
      const { data, error } = await db.rpc("get_user_limits", {
        _user_id: userId,
      });
      if (error) throw error;
      return data as Record<string, { override: unknown; role: unknown }>;
    },
  });

  const save = useMutation({
    mutationFn: async (v: Record<LimitKey, number | null>) => {
      const { data, error } = await db.rpc("save_user_limits", {
        _user_id: userId,
        _limits: v,
      });
      if (error) throw error;
      return data;
    },
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: ["user_limits", userId] });
    },
  });

  const view: LimitsView | null = q.data
    ? {
        invoice: {
          override: num(q.data.invoice?.override),
          role: num(q.data.invoice?.role),
        },
        credit: {
          override: num(q.data.credit?.override),
          role: num(q.data.credit?.role),
        },
        discount: {
          override: num(q.data.discount?.override),
          role: num(q.data.discount?.role),
        },
      }
    : null;

  const status: "ready" | "loading" | "error" = q.isLoading
    ? "loading"
    : q.isError || !q.data
      ? "error"
      : "ready";

  return { status, view, save };
}
