import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import type { LimitsView } from "./LimitsPanel";
import type { LimitKey } from "./limitInput";
import type { LimitsPayload } from "./LimitsPanel";

// the generated Supabase types do not know these functions yet
// eslint-disable-next-line @typescript-eslint/no-explicit-any
const db = supabase as any;

const num = (v: unknown): number | null =>
  v === null || v === undefined ? null : Number(v);

/** what the database refuses with, said in the panel's own words */
const REFUSALS: Array<[string, string]> = [
  ["NEGATIVE_LIMIT", "السقف مينفعش يكون أقل من صفر."],
  ["INVALID_LIMIT_VALUE", "قيمة السقف غير صالحة."],
  ["INVALID_LIMITS", "الصيغة المرسلة غير صالحة."],
  ["DISCOUNT_ABOVE_100", "نسبة الخصم مينفعش تعدّي 100%."],
  ["UNKNOWN_LIMIT_KEY", "فيه حقل مش معروف في الطلب، والحفظ اترفض. الحقول المسموحة: السقوف التلاتة ومفتاح الإيقاف."],
  ["USER_NOT_IN_TENANT", "المستخدم مش تابع للمستأجر ده."],
  ["USER_REQUIRED", "اختار مستخدم الأول."],
  ["PERMISSION_DENIED", "مش من حقك تعدّل سقوف المستخدم ده."],
  ["AUTH_REQUIRED", "الجلسة انتهت. سجّل دخول تاني."],
  ["NO_TENANT", "مفيش مستأجر محدد للحساب."],
];

export function limitErrorMessage(err: unknown): string {
  const raw = String((err as { message?: string } | null)?.message ?? "");
  for (const [code, text] of REFUSALS) {
    if (raw.includes(code)) return text;
  }
  return "تعذّر حفظ السقوف. جرّب تاني.";
}

export type LimitsStatus = "ready" | "loading" | "error" | "unavailable";

/**
 * The ceilings feature is not on the database yet.
 *
 * get_user_limits arrives with the user_limit_overrides migration. Until that is applied, the
 * function does not exist and PostgREST answers PGRST202 ("Could not find the function … in the
 * schema cache") or Postgres answers 42883 (undefined_function). That is not a load failure the
 * admin can fix, so the panel says the feature is not enabled instead of showing an error.
 */
export function limitsFeatureMissing(err: unknown): boolean {
  const e = err as { code?: string; message?: string } | null;
  const code = String(e?.code ?? "");
  if (code === "PGRST202" || code === "42883") return true;
  const message = String(e?.message ?? "");
  return (
    message.includes("get_user_limits") &&
    /(does not exist|Could not find the function|schema cache)/i.test(message)
  );
}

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

  // the panel sends all three ceilings every time; nothing depends on a missing key meaning
  // "leave this alone", because the body deployed on the published database is an older one
  const save = useMutation({
    mutationFn: async (v: LimitsPayload) => {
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

  const raw = q.data as
    | (Record<string, { override?: unknown; role?: unknown }> & { suspended?: unknown })
    | undefined;

  const view: LimitsView | null = raw
    ? {
        invoice: { override: num(raw.invoice?.override), role: num(raw.invoice?.role) },
        credit: { override: num(raw.credit?.override), role: num(raw.credit?.role) },
        discount: { override: num(raw.discount?.override), role: num(raw.discount?.role) },
        suspended: Boolean(raw.suspended),
        // an older revision of get_user_limits has no 'suspended' key at all, and that revision
        // cannot store a stop either: the panel must not offer a switch that would be a no-op
        supportsSuspend: raw.suspended !== undefined,
      }
    : null;

  const status: LimitsStatus = q.isLoading
    ? "loading"
    : q.isError && limitsFeatureMissing(q.error)
      ? "unavailable"
      : q.isError || !q.data
        ? "error"
        : "ready";

  const saveError = save.isError ? limitErrorMessage(save.error) : null;

  return { status, view, save, saveError };
}
