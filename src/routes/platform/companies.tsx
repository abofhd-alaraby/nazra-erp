import { createFileRoute } from "@tanstack/react-router";
import { useQuery, useQueryClient } from "@tanstack/react-query";

import { supabase } from "@/integrations/supabase/client";
import { CompaniesScreen } from "@/pages/platform/companies/CompaniesScreen";
import {
  daysUntil,
  type CompanyRow,
  type SubscriptionState,
} from "@/pages/platform/companies/types";

export const Route = createFileRoute("/platform/companies")({
  component: CompaniesRoute,
});

/**
 * الشاشة الحقيقية — قراءة فقط، قراءتين بس:
 *   1. `platform_tenants_overview()` — الاسم، السلَج، الحالة الفعلية، التجربة،
 *      عدد المستخدمين، تاريخ الإنشاء. (الدالة محمية بـis_platform_admin).
 *   2. `tenants` — عمود `subscription_tier` بس، لأنه مش ضمن مخرجات الدالة.
 *
 * مفيش N+1: عدد المستخدمين جاي محسوب جوه الدالة.
 *
 * «حالة التجهيز» محسوبة قراءة: صفر مستخدمين = التجهيز مكتملش. التجهيز ذرّي،
 * فمفيش حالة «نص تجهيز» مخزّنة؛ لو الشركة طلعت صفر مستخدمين يبقى ده كشف،
 * وبيتعرض في عمود التجهيز. فحص الفترة المحاسبية ودليل الحسابات محتاج قراءتين
 * تجميعيتين إضافيتين على مستوى كل الشركات — بند تالي، مش في النسخة الأولى.
 */
interface OverviewRow {
  id: string;
  name: string;
  slug: string;
  is_active: boolean | null;
  subscription_status: string | null;
  effective_state: string | null;
  trial_ends_at: string | null;
  paid_until: string | null;
  user_count: number | string | null;
  created_at: string;
  archived_at: string | null;
}

function normalizeState(
  value: string | null,
  isActive: boolean | null,
): SubscriptionState {
  const v = (value ?? "").toLowerCase().replace(/_/g, "");
  if (v === "trial") return "trial";
  if (v === "active") return "active";
  if (v === "grace") return "grace";
  if (v === "readonly" || v === "expired") return "readonly";
  if (v === "suspended") return "suspended";
  if (isActive === false) return "suspended";
  return "unknown";
}

async function fetchCompanies(): Promise<CompanyRow[]> {
  const client = supabase as unknown as {
    rpc: (
      fn: string,
    ) => Promise<{ data: OverviewRow[] | null; error: unknown }>;
  };

  const [overview, tiers] = await Promise.all([
    client.rpc("platform_tenants_overview"),
    supabase.from("tenants").select("id, subscription_tier"),
  ]);

  if (overview.error) throw new Error("تعذّر تحميل الشركات");
  if (tiers.error) throw new Error("تعذّر تحميل الخطط");

  const tierById = new Map<string, string>(
    (tiers.data ?? []).map((t) => [
      t.id as string,
      (t.subscription_tier as string) ?? "free",
    ]),
  );

  return (overview.data ?? []).map((row): CompanyRow => {
    const userCount = row.user_count === null ? null : Number(row.user_count);
    return {
      id: row.id,
      name: row.name,
      slug: row.slug,
      planTier: tierById.get(row.id) ?? "free",
      subscription: normalizeState(
        row.effective_state ?? row.subscription_status,
        row.is_active,
      ),
      trialDaysLeft: row.trial_ends_at ? daysUntil(row.trial_ends_at) : null,
      provisioning: userCount && userCount > 0 ? "complete" : "failed",
      provisioningMissing: userCount && userCount > 0 ? [] : ["مستخدم"],
      userCount,
      createdAt: row.created_at,
      archivedAt: row.archived_at ?? null,
    };
  });
}

function CompaniesRoute() {
  const queryClient = useQueryClient();
  const { data, isLoading, error } = useQuery({
    queryKey: ["platform-companies"],
    queryFn: fetchCompanies,
  });

  return (
    <CompaniesScreen
      rows={data ?? []}
      loading={isLoading}
      error={
        error instanceof Error
          ? error.message
          : error
            ? "تعذّر تحميل الشركات"
            : null
      }
      onCreated={() =>
        queryClient.invalidateQueries({ queryKey: ["platform-companies"] })
      }
    />
  );
}
