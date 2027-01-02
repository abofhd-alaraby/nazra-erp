/**
 * (مراجعة ١٠١، البند ٣) الوصلة بين رد الخادم واللي الشاشة بتقراه.
 *
 * المشكلة اللي الملف ده بيقفلها: الاختبارات كانت بتقيس شكل رد الخادم لوحده،
 * والكارت لوحده بحمولة مكتوبة بالإيد — والخطأ اللي بيقع بينهم (اسم حقل، أو
 * حالة مش مترجَمة) ما كانش بيتقاس. الخريطة دي دالة نقية: بتاخد **رد الخادم
 * الفعلي** (snake_case) وبترجّعه للي الكارت بيقراه، فالاختبار بيقدر يمشي من
 * الحمولة الحقيقية للنص المعروض على الشاشة.
 */

import { computeDso, DSO_PERIOD_DAYS } from "@/lib/dashboard/dso";

/** الحقول اللي بترسلها `get_dashboard_overview` واللي اللوحة بتقراها. */
export interface DashboardOverviewPayload {
  customers_count?: number;
  products_count?: number;
  invoices_count?: number;
  quotations_count?: number;
  current_period_invoices?: number;
  previous_period_invoices?: number;
  monthly_sales?: { month: string; sales: number }[];
  today_revenue?: number;
  mtd_revenue?: number;
  outstanding_ar?: number;
  overdue_ar?: number;
  cash_balance?: number;
  pending_approvals?: number;
  dso_days?: number;
  gross_margin_value?: number | null;
  gross_margin_pct?: number | null;
  money_restricted?: boolean;
  integrity?: DashboardIntegrityPayload | null;
  error?: string;
}

export interface DashboardIntegrityPayload {
  suspect_rows?: number;
  basis_rows?: number;
  unknown_cost_rows?: number;
  margin_rows?: number;
  /** بنود الشهر اللي فواتيرها لسه مش معتمدة (مسودة/معلقة) */
  month_items_unapproved?: number;
  /**
   * حالة الهامش الصريحة من الخادم:
   * suspect_rows · pending_approval · no_rows · zero_revenue · estimated · complete
   */
  margin_state?: string | null;
  margin_basis?: string | null;
  partial_fields?: string[];
  estimated_fields?: string[];
  code?: string | null;
}

export interface FinancialKPIsMapped {
  todayRevenue: number;
  mtdRevenue: number;
  outstandingAR: number;
  overdueAR: number;
  cashBalance: number;
  pendingApprovals: number;
  dsoDays: number | null;
  grossMarginValue: number | null;
  grossMarginPct: number | null;
  moneyRestricted?: boolean;
  integrity?: DashboardIntegrityPayload | null;
}

/**
 * رد الخادم ⇒ أرقام الكارت. `?? 0` مسموح على العدادات بس: حقل الهامش المحجوب
 * لازم يفضل `null` لحد الكارت، لأن الصفر بيرسم هامشًا حقيقيًا.
 */
export function mapOverviewToFinancialKPIs(
  overview: DashboardOverviewPayload,
  periodSales90: number,
): FinancialKPIsMapped {
  return {
    todayRevenue: Number(overview.today_revenue ?? 0),
    mtdRevenue: Number(overview.mtd_revenue ?? 0),
    outstandingAR: Number(overview.outstanding_ar ?? 0),
    overdueAR: Number(overview.overdue_ar ?? 0),
    cashBalance: Number(overview.cash_balance ?? 0),
    pendingApprovals: Number(overview.pending_approvals ?? 0),
    dsoDays: computeDso({
      openReceivables: Number(overview.outstanding_ar ?? 0),
      periodSales: periodSales90,
      periodDays: DSO_PERIOD_DAYS,
    }),
    grossMarginValue:
      overview.gross_margin_value == null
        ? null
        : Number(overview.gross_margin_value),
    grossMarginPct:
      overview.gross_margin_pct == null
        ? null
        : Number(overview.gross_margin_pct),
    moneyRestricted: overview.money_restricted === true,
    integrity: overview.integrity ?? null,
  };
}

/** رسائل الحالات اللي المستخدم بيفهمها بدل الخطأ التقني الخام. */
export const DASHBOARD_ERROR_MESSAGES = {
  inactive: "حسابك موقوف. اللوحة مش هتفتح لحد ما مدير النظام يرجّع الحساب نشط.",
  /**
   * (مراجعة الشريك، البند ٣) الخادم بيفرّق: صف موجود و`is_active` مش مضبوطة (NULL)
   * مش «موقوف». التطبيق بيسمّي اللي الخادم قاله، مش بيوحّد الاتنين تحت «موقوف».
   */
  inactiveUnset:
    "حسابك مش مفعّل: حالة التفعيل مش مضبوطة في ملفك. راجع مدير النظام — ده مش إيقاف.",
  noTenant: "مفيش شركة مربوطة بحسابك. اطلب من مدير النظام يضيفك لشركة.",
  /**
   * (مراجعة ٢ يناير، البند «الحالة المجهولة من الخادم») الخادم رجّع حالة مش في
   * القايمة اللي التطبيق يعرفها، أو مفيش حالة أصلًا. الرسالة القديمة كانت بتقول
   * «فيه عضوية ليك بس مش محددة كافتراضية» لأي حالة مجهولة — يعني العميل بيخترع
   * تشخيص مش مبني على حاجة الخادم قالها. بنقول إننا مش عارفين، والحالة الخام
   * بتتحفظ في `cause` عند النداء.
   */
  repairUnknown:
    "الخادم رجّع حالة إصلاح مش معروفة للتطبيق، فمش هنقول سبب مش متأكدين منه. حدّث الصفحة، ولو استمرت راجع مدير النظام.",
  /** (مراجعة الشريك، البند ٧) التعدد مش بيتحل بالاختيار: بيتوقف ويسأل. */
  ambiguousTenants:
    "حسابك متسجل على أكتر من شركة، والتطبيق مش هيختار شركة بدالك. اطلب من مدير النظام يحدد شركتك.",
  /** (مراجعة الشريك) ملف شخصي ناقص مش «حساب موقوف». */
  noProfile: "ملفك الشخصي مش موجود. راجع مدير النظام — حسابك نفسه مش موقوف.",
  /**
   * (مراجعة الشريك، البند ٣) فشل نداء الإصلاح مش «مفيش شركة»: ده فشل شبكة أو صلاحية
   * أو خطأ مؤقت، وليه رسالته. «مفيش شركة» حالة عمل، مش عطل.
   */
  repairUnavailable:
    "مقدرناش نتأكد من شركتك دلوقتي (مشكلة اتصال أو صلاحية). جرّب تحديث الصفحة، ولو استمرت راجع مدير النظام.",
  unauthenticated: "مش مسجل دخول. سجّل الدخول تاني.",
  generic: "اللوحة مش قادرة تحمّل بياناتها دلوقتي. جرّب تحديث الصفحة.",
} as const;

const rawMessage = (error: unknown): string => {
  if (!error) return "";
  if (typeof error === "string") return error;
  const e = error as {
    message?: string;
    details?: string;
    hint?: string;
    code?: string;
  };
  return [e.message, e.details, e.hint, e.code].filter(Boolean).join(" ");
};

/**
 * (مراجعة ١٠١، البند ٤) الحساب الموقوف: القاعدة بترمي `ACCOUNT_INACTIVE`، والرسالة
 * كانت بتوصل للمستخدم كنص تقني. هنا بتتحوّل لتفسير عربي مفهوم — والرسالة الأصلية
 * بتتحفظ في `cause` للتصحيح، مش على الشاشة.
 */
export function describeDashboardError(error: unknown): Error {
  const raw = rawMessage(error);
  if (/ACCOUNT_INACTIVE/i.test(raw)) {
    return new Error(DASHBOARD_ERROR_MESSAGES.inactive, { cause: error });
  }
  if (/NOT_AUTHENTICATED|JWT|invalid claim|missing sub/i.test(raw)) {
    return new Error(DASHBOARD_ERROR_MESSAGES.unauthenticated, {
      cause: error,
    });
  }
  const fallback = raw.trim() || DASHBOARD_ERROR_MESSAGES.generic;
  return new Error(fallback, { cause: error });
}

/**
 * (مراجعة الشريك، البند ٣) فشل نداء `ensure_default_tenant` نفسه — مش نتيجته.
 *   • الدالة مش موجودة (الترحيل لسه ما اتطبقش) ⇒ رسالة «مفيش شركة» المفهومة.
 *   • أي فشل تاني (شبكة/صلاحية/خدمة) ⇒ رسالة عطل، **مش** «مفيش شركة».
 */
export function describeRepairFailure(error: unknown): Error {
  const raw = rawMessage(error);
  const missingFunction =
    /PGRST202|Could not find the function|function .* does not exist|404/i.test(
      raw,
    );
  if (missingFunction) {
    return new Error(DASHBOARD_ERROR_MESSAGES.noTenant, { cause: error });
  }
  return new Error(DASHBOARD_ERROR_MESSAGES.repairUnavailable, {
    cause: error,
  });
}

/**
 * (٢ يناير) **أرضية الأمان وقت التشغيل** لما الحارس النصي يفوت: الحارس في الاختبار
 * بيقرا الحالات المعلنة من الترحيل كنص، فأي حالة تطلع من متغيّر أو `format()` أو
 * `||` بتفوته. عشان كده القرار وقت التشغيل ما بيعتمدش على الحارس: أي حالة مش في
 * القايمة بتوصل للمستخدم كـ«مش معروفة»، والحالة الخام بتتحفظ في `cause` للتصحيح —
 * مش كتشخيص مخترع ومش كرسالة الخادم على الشاشة.
 */
export function describeTenantRepairError(
  status: string | null | undefined,
  details?: { profile_active_null?: boolean } | null,
): { retry: boolean; error?: Error } {
  const outcome = describeTenantRepair(status, details);
  if (outcome.retry) return { retry: true };
  return {
    retry: false,
    error: new Error(outcome.message ?? "", {
      // `details` هو رد الإصلاح **المتحلّل** اللي العميل قراه (الفلاج `profile_active_null`
      // والحالة)، مش رد الخادم الخام — الاسم بيقول اللي هو.
      cause: { status: status ?? null, details: details ?? null },
    }),
  };
}

/**
 * نتيجة إصلاح العضوية الافتراضية ⇒ هل نعيد المحاولة؟ (مراجعة ١٠١، البند ٧)
 * `repaired` و`ok` معناهم إن فيه شركة افتراضية دلوقتي. الباقي ليه رسالته.
 */
export function describeTenantRepair(
  status: string | null | undefined,
  details?: { profile_active_null?: boolean } | null,
): {
  retry: boolean;
  message: string | null;
} {
  switch (status) {
    case "repaired":
    case "ok":
      return { retry: true, message: null };
    case "inactive":
      // (البند ٣) نفس تسمية الخادم: قيمة غير مضبوطة ≠ إيقاف.
      return {
        retry: false,
        message: details?.profile_active_null
          ? DASHBOARD_ERROR_MESSAGES.inactiveUnset
          : DASHBOARD_ERROR_MESSAGES.inactive,
      };
    case "would_repair":
      // تشخيص بلا كتابة: الحالة كانت هتتصلّح، فبنكمل بالنداء العادي.
      return { retry: true, message: null };
    case "no_membership":
      return { retry: false, message: DASHBOARD_ERROR_MESSAGES.noTenant };
    case "ambiguous":
      return {
        retry: false,
        message: DASHBOARD_ERROR_MESSAGES.ambiguousTenants,
      };
    case "no_profile":
      return { retry: false, message: DASHBOARD_ERROR_MESSAGES.noProfile };
    case "unauthenticated":
      return {
        retry: false,
        message: DASHBOARD_ERROR_MESSAGES.unauthenticated,
      };
    default:
      // (البند «الحالة المجهولة من الخادم») أي حالة مش معلنة هنا = مش معروفة،
      // ومش «عضوية بلا افتراضية»: ده تشخيص كان بيتقال بلا دليل.
      return {
        retry: false,
        message: DASHBOARD_ERROR_MESSAGES.repairUnknown,
      };
  }
}
