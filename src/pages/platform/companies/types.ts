/**
 * شاشة الشركات — نموذج العرض.
 *
 * كل ما تعرضه الشاشة يمر من هنا، عشان مصدر البيانات يتغيّر من غير ما الشكل
 * يتغيّر: النسخة الأولى بتقرا من `platform_tenants_overview()` + جدول
 * `tenants`، ومسار الديمو بياخد نفس الشكل من بيانات تجريبية.
 *
 * ملاحظة مقاسة: مفيش عمود «آخر نشاط» في القاعدة، فمفيش عمود في الشاشة.
 */

export type SubscriptionState =
  | "trial"
  | "active"
  | "grace"
  | "readonly"
  | "suspended"
  | "unknown";

/**
 * حالة التجهيز. التجهيز ذرّي في القاعدة (`provision_tenant`)، فالحالات
 * الممكنة عمليًا: مكتمل أو فاشل. «ناقص» تظهر بس لو حساب القراءة لقى شركة
 * فعلًا ناقصة (مستخدم موجود وفترة أو دليل غايب) — وده بند، مش حالة عادية.
 */
export type ProvisioningState =
  | "complete"
  | "incomplete"
  | "failed"
  | "unknown";

export interface CompanyRow {
  id: string;
  name: string;
  slug: string;
  /** اسم الخطة الخام من `tenants.subscription_tier` */
  planTier: string;
  subscription: SubscriptionState;
  /** أيام التجربة المتبقية، تُحسب من trial_ends_at. null لو مش تجربة. */
  trialDaysLeft: number | null;
  provisioning: ProvisioningState;
  /** الناقص بالاسم لو الحالة incomplete */
  provisioningMissing: string[];
  /** عدد المستخدمين الفعلي. null = مش متاح من قراءة واحدة، وبيتعرض «—». */
  userCount: number | null;
  createdAt: string;
  /** وقت الأرشفة. null/غائب = مش مؤرشفة. */
  archivedAt?: string | null;
}

export const SUBSCRIPTION_LABEL: Record<SubscriptionState, string> = {
  trial: "تجريبية",
  active: "نشطة",
  grace: "سماح",
  readonly: "قراءة فقط",
  suspended: "موقوفة",
  unknown: "غير معروفة",
};

export const PLAN_LABEL: Record<string, string> = {
  free: "مجانية",
  basic: "أساسية",
  standard: "متقدمة",
  premium: "احترافية",
  pro: "احترافية",
  enterprise: "مؤسسات",
};

export function planLabel(tier: string): string {
  return PLAN_LABEL[tier] ?? tier;
}

/** أرقام لاتينية، بدون كسور — قرار محمد. */
export function formatDate(iso: string): string {
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "—";
  const y = d.getFullYear();
  const m = String(d.getMonth() + 1).padStart(2, "0");
  const day = String(d.getDate()).padStart(2, "0");
  return `${y}/${m}/${day}`;
}

export function daysUntil(iso: string | null | undefined): number | null {
  if (!iso) return null;
  const d = new Date(iso).getTime();
  if (Number.isNaN(d)) return null;
  const diff = Math.ceil((d - Date.now()) / 86_400_000);
  return diff > 0 ? diff : 0;
}

/** ألوان الحالة دلالية، والكلمة معاها دايمًا — مش لون لوحده. */
export function subscriptionTone(
  s: SubscriptionState,
): "success" | "warning" | "destructive" | "neutral" | "primary" {
  switch (s) {
    case "active":
      return "success";
    case "trial":
    case "grace":
      return "warning";
    case "suspended":
      return "destructive";
    case "readonly":
      return "neutral";
    default:
      return "neutral";
  }
}
