import React, { memo } from "react";
import { Card, CardContent } from "@/components/ui/card";
import { Skeleton } from "@/components/ui/skeleton";
import {
  TrendingUp,
  Wallet,
  Clock,
  AlertTriangle,
  Banknote,
  CheckCircle2,
  Hourglass,
  Percent,
  LucideIcon,
} from "@/ui/icons";
import { cn } from "@/lib/utils";
import { useNavigate } from "@/lib/router-compat";
import { prefetchByPath } from "@/lib/prefetch";
import { DashboardChip } from "./_shared/DashboardChip";
import { formatCompactEGP, formatEGP } from "@/lib/format/money";
import { BasisNote } from "@/components/reports/BasisNote";
import { useSectionAccess } from "@/hooks/useSectionAccess";
import type { DashboardIntegrity } from "@/hooks/useDashboardData";

export interface FinancialKPIData {
  todayRevenue: number;
  mtdRevenue: number;
  outstandingAR: number;
  overdueAR: number;
  cashBalance: number;
  pendingApprovals: number;
  dsoDays: number | null;
  /**
   * null = the server withheld the margin because the month's line items point at
   * another company's products. "Not available" is not zero, and must not be drawn
   * as one: an incomplete margin shown as 0% reads as a real, terrible margin.
   */
  grossMarginValue: number | null;
  grossMarginPct: number | null;
  /** The money gate answered: show the reason, never a zero standing in for an amount. */
  moneyRestricted?: boolean;
  /** The server's partial-answer marker (`code`, `partial_fields`, `suspect_rows`). */
  integrity?: DashboardIntegrity | null;
}

interface FinancialKPIRowProps {
  data: FinancialKPIData | undefined;
  isLoading: boolean;
}

interface KpiCard {
  label: string;
  value: string;
  /** exact amount shown on hover for compact money values */
  exact?: string;
  /** hover text when there is no amount to show (a reason, not a number) */
  title?: string;
  icon: LucideIcon;
  tone: "primary" | "success" | "warning" | "destructive" | "info";
  href?: string;
  hint?: string;
  /** the server's partial-answer code, carried so the withheld state is inspectable */
  integrityCode?: string;
  /** the amount is present but rests on an unknown cost — show it as an estimate */
  estimated?: boolean;
  /** short reason shown as a visible second line on the mobile chip (no hover there) */
  mobileNote?: string;
  /**
   * (مراجعة ١٠١، البند ٢) the chip's short badge. It names **the state**, so a phone
   * user sees which of the three reasons applies without hovering — «محجوب»,
   * «مش معتمد», «مفيش بنود», «تقديري» — instead of one generic «ناقص» for all of them.
   */
  marker?: string;
  /** the server's explicit margin state, carried for inspection in the DOM */
  marginState?: string;
}

const fmtCurrency = (n: number) => formatCompactEGP(n);

const toneClasses: Record<
  KpiCard["tone"],
  { ring: string; icon: string; bg: string }
> = {
  primary: {
    ring: "border-primary/20",
    icon: "text-primary-text",
    bg: "bg-primary/10",
  },
  success: {
    ring: "border-success/20",
    icon: "text-success",
    bg: "bg-success/10",
  },
  warning: {
    ring: "border-warning/20",
    icon: "text-warning",
    bg: "bg-warning/10",
  },
  destructive: {
    ring: "border-destructive/30",
    icon: "text-destructive",
    bg: "bg-destructive/10",
  },
  info: {
    ring: "border-accent/30",
    icon: "text-accent-foreground",
    bg: "bg-accent/40",
  },
};

const MONEY_RESTRICTED_LABEL = "مش من حقك تشوف المبالغ";

/**
 * Why a margin field is missing. The reason names the field the server withheld:
 * a withheld percentage with a valid amount is not "the number is incomplete".
 */
const MARGIN_BOTH_WITHHELD_REASON =
  "الهامش غير متاح: فيه بنود في الشهر مش من صفوف شركتنا (أو منتجها مش من شركتنا)، فالرقم مش كامل. ده مش صفر.";
const MARGIN_PCT_WITHHELD_REASON =
  "النسبة غير متاحة: بسط النسبة ومقامها من مجموعتين مختلفتين. قيمة الهامش نفسها متاحة.";
const MARGIN_ESTIMATED_HINT = "تقديري — فيه تكلفة غير معروفة";
const MARGIN_NO_ROWS_REASON =
  "مفيش بنود في الشهر ده، فالنسبة مش محسوبة. ده مش صفر: صفر هامش معناه بنود موجودة وهامشها صفر.";
/** (مراجعة 101) فيه بنود، بس مش صالحة للحساب — مش «مفيش بنود»، ومش صفر. */
const MARGIN_INVALID_ROWS_REASON =
  "فيه بنود في الشهر غير صالحة للحساب (منتجاتها مش من صفوف شركتنا)، فالهامش محجوب. العدّاد بيقول عددها، والرقم مش صفر.";
/** (مراجعة 101، البند ٢) بنود موجودة، بس فواتيرها لسه مش معتمدة — الحالة التالتة. */
const MARGIN_PENDING_REASON =
  "فيه بنود في الشهر، بس فواتيرها لسه مش معتمدة (مسودة أو معلقة)، فمش داخلة حساب الهامش. الشهر مش فاضي، والرقم مش صفر.";
/** (مراجعة 101، البند ٤) بنود موجودة وإيرادها صفر: النسبة مش محسوبة أصلًا. */
const MARGIN_ZERO_REVENUE_REASON =
  "إيراد بنود الشهر صفر، فالنسبة مش محسوبة. النسبة مش ٠٪ — الصفر نسبة حقيقية لبنود ليها إيراد.";
/** (مراجعة ١٠١، البند ٣) شهر مختلط: بنود معتمدة (داخلة الحساب) وبنود لسه مش معتمدة. */
const MARGIN_PARTIAL_APPROVAL_REASON =
  "الهامش محسوب من البنود المعتمدة بس. فيه بنود تانية في الشهر فواتيرها لسه مش معتمدة، ومش داخلة الحساب — الرقم مش كامل للشهر.";
/** (مراجعة الشريك، البند ٦) كل بنود الشهر على فواتير ملغية — مش شهر فاضي. */
const MARGIN_CANCELLED_ONLY_REASON =
  "كل بنود الشهر على فواتير ملغية، فمفيش بند ساري يتحسب عليه نسبة. الشهر مش فاضي: فيه بنود، بس كلها ملغية.";
/** (مراجعة ١٠١، البند ٢) الخادم ما قالش السبب. السبب الغائب مش سبب: ممنوع نألّفه. */
const MARGIN_UNKNOWN_REASON =
  "الهامش محجوب، بس الرد مش حامل سبب الحجب. الرقم مش صفر، والسبب لازم ييجي من الخادم قبل ما نقول حاجة محددة.";

/**
 * (مراجعة ١٠١، البند ٢) حالة الهامش **واحدة**، والسبب والعلامة والسطر بيتولدوا منها
 * مرة واحدة. الشريحة المحمولة والكارت على المكتب بيقروا نفس الوصف، فمستحيل يقولوا
 * سببين مختلفين لنفس الحالة — وده اللي كان بيحصل قبل كده.
 */
type MarginState =
  | "complete"
  | "estimated"
  | "suspect_rows"
  | "pending_approval"
  | "partial_approval"
  | "cancelled_only"
  | "no_rows"
  | "zero_revenue"
  | "pct_withheld"
  | "unknown";

interface MarginView {
  marker?: string;
  /** short reason: visible second line on the phone chip **and** the desktop line */
  note?: string;
  /** full reason: tooltip + aria-label */
  title?: string;
}

const MARGIN_VIEWS: Record<MarginState, MarginView> = {
  complete: {},
  estimated: {
    marker: "تقديري",
    note: `الرقم تقديري — ${MARGIN_ESTIMATED_HINT}`,
    title: MARGIN_ESTIMATED_HINT,
  },
  suspect_rows: {
    marker: "محجوب",
    note: "بنود غير صالحة للحساب — مش صفر",
    title: MARGIN_INVALID_ROWS_REASON,
  },
  pending_approval: {
    marker: "مش معتمد",
    note: "فواتير الشهر لسه مش معتمدة — مش صفر",
    title: MARGIN_PENDING_REASON,
  },
  // (مراجعة ١٠١، البند ٣) شهر فيه بنود معتمدة **وغير معتمدة** مع بعض: الهامش بيتحسب
  // من المعتمدة بس، والباقي كان بيتشال بصمت والكارت يقول «كامل». الحالة دي بتعلن
  // إن فيه بنود مش داخلة الحساب، من غير ما تحجب الرقم السليم.
  partial_approval: {
    marker: "ناقص بنود",
    note: "فيه بنود فواتيرها مش معتمدة — مش داخلة الحساب",
    title: MARGIN_PARTIAL_APPROVAL_REASON,
  },
  // (مراجعة الشريك، البند ٦) شهر كل فواتيره ملغية: فيه بنود، بس مش على فواتير سارية.
  cancelled_only: {
    marker: "كلها ملغية",
    note: "بنود الشهر كلها على فواتير ملغية — مش شهر فاضي",
    title: MARGIN_CANCELLED_ONLY_REASON,
  },
  no_rows: {
    marker: "مفيش بنود",
    note: "مفيش بنود الشهر — مش صفر",
    title: MARGIN_NO_ROWS_REASON,
  },
  zero_revenue: {
    marker: "مش محسوبة",
    note: "إيراد البنود صفر — النسبة مش محسوبة",
    title: MARGIN_ZERO_REVENUE_REASON,
  },
  pct_withheld: {
    marker: "النسبة غير متاحة",
    note: "النسبة غير متاحة — الرقم ده الهامش",
    title: MARGIN_PCT_WITHHELD_REASON,
  },
  unknown: {
    marker: "ناقص",
    note: "سبب الحجب مش متاح — مش صفر",
    title: MARGIN_UNKNOWN_REASON,
  },
};

/**
 * (مراجعة ١٠١، البند ٢) كل الحالات اللي العرض بيعرف يرسمها. أي حالة من الخادم مش
 * موجودة هنا ⇒ «سبب غير متاح»، **مش** استنتاج من العدّادات.
 */
const KNOWN_MARGIN_STATES: MarginState[] = [
  "complete",
  "estimated",
  "suspect_rows",
  "pending_approval",
  "partial_approval",
  "cancelled_only",
  "no_rows",
  "zero_revenue",
  "pct_withheld",
];

const KpiCardView = memo(function KpiCardView({ card }: { card: KpiCard }) {
  const tone = toneClasses[card.tone];
  const Icon = card.icon;
  const navigate = useNavigate();
  const clickable = !!card.href;

  return (
    <Card
      className={cn(
        "border transition-all hover:shadow-md",
        tone.ring,
        clickable && "cursor-pointer hover:-translate-y-0.5",
      )}
      onClick={clickable ? () => navigate(card.href!) : undefined}
      onMouseEnter={
        clickable ? () => prefetchByPath(card.href!.split("?")[0]) : undefined
      }
      onTouchStart={
        clickable ? () => prefetchByPath(card.href!.split("?")[0]) : undefined
      }
      onFocus={
        clickable ? () => prefetchByPath(card.href!.split("?")[0]) : undefined
      }
      role={clickable ? "button" : undefined}
      tabIndex={clickable ? 0 : undefined}
    >
      <CardContent className="p-2 sm:p-4 flex items-start gap-2 sm:gap-3">
        <div className={cn("p-1.5 sm:p-2.5 rounded-lg shrink-0", tone.bg)}>
          <Icon className={cn("h-3.5 w-3.5 sm:h-5 sm:w-5", tone.icon)} />
        </div>
        <div className="min-w-0 flex-1">
          <p className="text-3xs sm:text-xs text-muted-foreground truncate leading-tight">
            {card.label}
          </p>
          <p
            data-amount={card.exact !== undefined ? "" : undefined}
            data-integrity={card.integrityCode}
            data-margin-state={card.marginState}
            data-estimated={card.estimated ? "" : undefined}
            title={card.title ?? card.exact}
            dir={card.exact && card.value !== "—" ? "ltr" : undefined}
            className="text-sm sm:text-lg xl:text-xl font-bold mt-0.5 whitespace-nowrap tabular-nums leading-tight"
          >
            {card.value}
          </p>
          {card.hint && (
            <p className="text-3xs sm:text-2xs text-muted-foreground mt-0.5 truncate leading-tight">
              {card.hint}
            </p>
          )}
        </div>
      </CardContent>
    </Card>
  );
});

export const FinancialKPIRow = memo(function FinancialKPIRow({
  data,
  isLoading,
}: FinancialKPIRowProps) {
  // The dashboard used to show every money card to every role, which handed a sales
  // user the treasury balance, revenue, receivables and the profit margin even after
  // the treasury page itself was closed. Each card now follows the same effective
  // permission source as the page guards.
  const { can, isAdmin } = useSectionAccess();
  const canFinancials = can("accounting", "view") || can("reports", "view");
  const canTreasury = can("treasury", "view");
  const canMargin = isAdmin || can("accounting", "view");
  const FINANCIAL_LABELS = new Set([
    "إيرادات اليوم",
    "إيرادات الشهر",
    "مستحقات العملاء",
    "متأخرات",
    "DSO (متوسط التحصيل)",
  ]);
  const cardAllowed = (label: string) => {
    if (label === "رصيد الخزينة") return canTreasury;
    if (label === "هامش الربح (شهري)") return canMargin;
    if (FINANCIAL_LABELS.has(label)) return canFinancials;
    return true;
  };
  if (isLoading && !data) {
    return (
      <>
        {/* Mobile: chip strip skeleton */}
        <div className="md:hidden flex gap-2 overflow-x-auto pb-1 scrollbar-hide -mx-2.5 px-2.5">
          {Array.from({ length: 6 }).map((_, i) => (
            <Skeleton key={i} className="h-9 w-[120px] rounded-lg shrink-0" />
          ))}
        </div>
        {/* Desktop: card grid skeleton */}
        <div className="hidden md:grid md:grid-cols-[repeat(auto-fit,minmax(11rem,1fr))] gap-3">
          {Array.from({ length: 8 }).map((_, i) => (
            <Skeleton key={i} className="h-[92px] rounded-lg" />
          ))}
        </div>
      </>
    );
  }

  if (!data) return null;

  // (مراجعة 101، البند ٧) القرار **لكل حقل**، مش للكارت كله: الخادم بيسمّي الحقول
  // المحجوبة في `partial_fields`، فحجب النسبة لوحدها مش سبب لإخفاء قيمة الهامش
  // السليمة ولا لقول إن الرقم ناقص وهو كامل.
  const partialFields = data.integrity?.partial_fields ?? [];
  const estimatedFields = data.integrity?.estimated_fields ?? [];
  const pctWithheld =
    data.grossMarginPct == null || partialFields.includes("gross_margin_pct");
  const valueWithheld =
    data.grossMarginValue == null ||
    partialFields.includes("gross_margin_value");
  const marginEstimated = estimatedFields.includes("gross_margin_value");
  const basisRows = data.integrity?.basis_rows ?? 0;
  const marginRows = data.integrity?.margin_rows;
  const invalidRows = data.integrity?.suspect_rows ?? 0;
  const unapprovedRows = data.integrity?.month_items_unapproved ?? 0;
  const cancelledRows = data.integrity?.month_items_cancelled ?? 0;
  const approvalState = data.integrity?.approval_state ?? null;
  // (مراجعة ١٠١، البنود ١ و٢) الحالة **من الخادم بس**. مفيش استنتاج من العدّادات:
  //   • `integrity` موجودة وحالتها غايبة أو مش في القايمة ⇒ «سبب غير متاح».
  //     (قبل كده كانت بتستنتج «صفوف مشتبهة» — سبب محدّد مُختلق مع عدّاد صفر.)
  //   • `integrity` غايبة خالص ومفيش حقل ناقص ⇒ مفيش سبب يتقال، والرقم كامل.
  //   • حالة «كاملة/تقديرية/ناقصة بنود» مع نسبة محجوبة ⇒ السبب بيظهر (البند ٤):
  //     ممنوع كارت يعرض مبلغ بلا سبب وهو ناقص.
  const explicitState = data.integrity?.margin_state;
  const marginState: MarginState = (() => {
    if (!data.integrity) {
      return pctWithheld || valueWithheld ? "unknown" : "complete";
    }
    if (
      typeof explicitState !== "string" ||
      !KNOWN_MARGIN_STATES.includes(explicitState as MarginState)
    ) {
      // فيه سلامة بيانات بس الخادم ما قالش حالة نعرفها: بنقول «مش متاح»،
      // إلا لو مفيش حقل ناقص أصلًا فمفيش سبب محتاج يتقال.
      return pctWithheld || valueWithheld ? "unknown" : "complete";
    }
    const state = explicitState as MarginState;
    if (
      state === "complete" ||
      state === "estimated" ||
      state === "partial_approval"
    ) {
      if (pctWithheld && !valueWithheld) return "pct_withheld";
      if (valueWithheld) return "unknown";
    }
    return state;
  })();
  const marginView = MARGIN_VIEWS[marginState];
  const marginNote = (() => {
    if (marginState === "suspect_rows" && invalidRows > 0) {
      return `بنود غير صالحة للحساب (${invalidRows}) — مش صفر`;
    }
    if (marginState === "pending_approval" && unapprovedRows > 0) {
      return `${unapprovedRows} بند فواتيره لسه مش معتمدة — مش صفر`;
    }
    if (marginState === "partial_approval" && unapprovedRows > 0) {
      return `${unapprovedRows} بند فواتيره مش معتمدة — مش داخل الحساب`;
    }
    // (مراجعة الشريك، البند ٤) تغطية الاعتماد محور مستقل: لو الحالة الأساسية حاجة
    // تانية (إيراد صفري مثلًا)، بنضيف سطر الاعتماد بدل ما يتغطى.
    if (
      approvalState === "partial" &&
      unapprovedRows > 0 &&
      marginState !== "partial_approval" &&
      marginState !== "pending_approval"
    ) {
      return `${marginView.note ?? ""} وفيه ${unapprovedRows} بند مش معتمد`;
    }
    return marginView.note;
  })();
  // (مراجعة 101) النسبة محسوبة على إيراد البنود، ورقم الإيراد المعروض على الشاشة
  // إجمالي فواتير. الفرق بيتقال مكتوب بدل ما الرقمين يبانوا من غير تفسير.
  // (مراجعة الشريك، البند ٤) الملغية معلنة كحالة مستقلة، مش مدموجة في «غير معتمدة».
  // (قرار المراجع) البنود اللي اتستبعدت بفلتر الشركة بتتعلن، مش تتشال بصمت.
  const crossTenantRows = data.integrity?.cross_tenant_rows ?? 0;
  const crossTenantNote =
    crossTenantRows > 0
      ? `${crossTenantRows} بند على شركة تانية — مستبعد من حساب الشهر.`
      : null;
  const cancelledNote =
    cancelledRows > 0
      ? `${cancelledRows} بند على فواتير ملغية — مستبعد من الحساب، ومش بند معلّق.`
      : null;
  const marginBasisNote =
    data.integrity?.margin_basis === "line_items"
      ? `نسبة الهامش على إيراد البنود (سعر البند × الكمية)، مش على إجمالي الفواتير${
          basisRows > 0
            ? ` — و${basisRows} فاتورة إجماليها مختلف عن مجموع بنودها (خصم أو ضريبة أو بنود ناقصة)`
            : ""
        }.`
      : null;

  const cards: KpiCard[] = [
    {
      label: "إيرادات اليوم",
      value: fmtCurrency(data.todayRevenue),
      exact: formatEGP(data.todayRevenue),
      icon: TrendingUp,
      tone: "primary",
      href: "/invoices",
    },
    {
      label: "إيرادات الشهر",
      value: fmtCurrency(data.mtdRevenue),
      exact: formatEGP(data.mtdRevenue),
      icon: Banknote,
      tone: "success",
      href: "/reports",
    },
    {
      // Three states, decided per field:
      //  • both present  → the percentage, with the amount as the hint;
      //  • only the pct withheld → show the **valid amount**, and say the percentage
      //    is what is missing (not that the number is incomplete);
      //  • both withheld → "غير متاح" with the reason. Never 0, never "destructive"
      //    from a null falling through the comparisons.
      label: "هامش الربح (شهري)",
      // (مراجعة ١٠١، البند ٢) كل الحالات بتقرا من وصف واحد: العلامة والسبب المختصر
      // والسبب الكامل. الشريحة على الموبايل والكارت على المكتب ما بيقدروش يختلفوا.
      ...(!pctWithheld
        ? {
            value: `${data.grossMarginPct}%`,
            tone:
              (data.grossMarginPct as number) >= 20
                ? "success"
                : (data.grossMarginPct as number) >= 10
                  ? "warning"
                  : "destructive",
            estimated: marginEstimated,
            integrityCode: data.integrity?.code ?? undefined,
            marker: marginView.marker,
            // (البند ٤ و٥) السبب بيظهر مع الرقم على المكتب والموبايل: على الموبايل
            // السبب الكامل كنص ظاهر، وعلى المكتب سطر مختصر تحت الرقم.
            mobileNote: marginView.title ?? marginNote,
            hint: marginNote
              ? `${fmtCurrency(data.grossMarginValue as number)} · ${marginNote}`
              : fmtCurrency(data.grossMarginValue as number),
            marginState,
          }
        : !valueWithheld
          ? {
              value: fmtCurrency(data.grossMarginValue as number),
              title: marginView.title,
              mobileNote: marginView.title ?? marginNote,
              hint: marginNote,
              tone: "info",
              estimated: marginEstimated,
              integrityCode:
                data.integrity?.code ?? "DASHBOARD_DATA_INCOMPLETE",
              marker: marginView.marker,
              marginState,
            }
          : {
              value: "غير متاح",
              title: marginView.title ?? MARGIN_BOTH_WITHHELD_REASON,
              mobileNote: marginView.title ?? marginNote,
              hint: marginNote ?? "بيانات ناقصة — مش صفر",
              tone: "info",
              integrityCode:
                data.integrity?.code ?? "DASHBOARD_DATA_INCOMPLETE",
              marker: marginView.marker,
              marginState,
            }),
      icon: Percent,
      href: "/reports",
    },
    {
      label: "مستحقات العملاء",
      value: fmtCurrency(data.outstandingAR),
      exact: formatEGP(data.outstandingAR),
      icon: Wallet,
      tone: "info",
      href: "/invoices?filter=unpaid",
    },
    {
      label: "متأخرات",
      value: fmtCurrency(data.overdueAR),
      exact: formatEGP(data.overdueAR),
      icon: AlertTriangle,
      tone: data.overdueAR > 0 ? "destructive" : "success",
      href: "/invoices?filter=overdue",
      hint: data.overdueAR > 0 ? "يحتاج متابعة" : "لا توجد متأخرات",
    },
    {
      label: "DSO (متوسط التحصيل)",
      value: data.dsoDays == null ? "—" : `${Math.round(data.dsoDays)} يوم`,
      ...(data.dsoDays == null
        ? { exact: "لا توجد مبيعات كافية في آخر 90 يوم لحساب متوسط التحصيل" }
        : {}),
      icon: Hourglass,
      tone:
        data.dsoDays == null
          ? "info"
          : data.dsoDays <= 30
            ? "success"
            : data.dsoDays <= 60
              ? "warning"
              : "destructive",
      href: "/reports",
      hint: "آخر 90 يوم",
    },
    {
      label: "رصيد الخزينة",
      value: fmtCurrency(data.cashBalance),
      exact: formatEGP(data.cashBalance),
      icon: Wallet,
      tone: "success",
      href: "/treasury",
    },
    {
      label: "بانتظار الاعتماد",
      value: String(data.pendingApprovals),
      icon: data.pendingApprovals > 0 ? Clock : CheckCircle2,
      tone: data.pendingApprovals > 0 ? "warning" : "success",
      href: "/invoices?approval=pending",
      hint: data.pendingApprovals > 0 ? "فواتير تنتظر" : "كل شيء معتمد",
    },
  ];

  // A restricted caller keeps the counts (بانتظار الاعتماد) and loses every amount:
  // the card says why instead of showing 0, which would read as a real balance.
  const withRestriction: KpiCard[] = data.moneyRestricted
    ? cards.map((c) =>
        c.label === "بانتظار الاعتماد"
          ? c
          : {
              label: c.label,
              value: MONEY_RESTRICTED_LABEL,
              icon: c.icon,
              tone: c.tone,
              href: c.href,
            },
      )
    : cards;

  // Mobile labels (shorter) for chip strip
  const mobileLabels: Record<string, string> = {
    "إيرادات اليوم": "اليوم",
    "إيرادات الشهر": "الشهر",
    "هامش الربح (شهري)": "الهامش",
    "مستحقات العملاء": "مستحقات",
    متأخرات: "متأخرات",
    "DSO (متوسط التحصيل)": "DSO",
    "رصيد الخزينة": "الخزينة",
    "بانتظار الاعتماد": "اعتمادات",
  };

  const visibleCards = withRestriction.filter((c) => cardAllowed(c.label));

  return (
    <>
      {/* Mobile: chip strip — matches CustomerStatsBar pattern */}
      <div className="md:hidden flex gap-2 overflow-x-auto pb-1 scrollbar-hide -mx-2.5 px-2.5">
        {visibleCards.map((c) => (
          <DashboardChip
            key={c.label}
            label={mobileLabels[c.label] || c.label}
            value={c.value}
            icon={c.icon}
            tone={c.tone}
            href={c.href}
            // (مراجعة 101) تلميح النقص/التقدير لازم يبان على الموبايل كمان:
            // علامة قصيرة في الشريحة + السبب الكامل في title/aria-label.
            marker={
              c.marker ??
              (c.estimated ? "تقديري" : c.integrityCode ? "ناقص" : undefined)
            }
            hint={c.title ?? c.hint}
            note={c.mobileNote}
          />
        ))}
      </div>

      {/* Desktop: original card grid */}
      {/* Cards keep a floor width of 11rem, so a card never squeezes its amount
          into an ellipsis: the row wraps to a second line instead. */}
      <div className="hidden md:grid md:grid-cols-[repeat(auto-fit,minmax(11rem,1fr))] gap-3">
        {visibleCards.map((c) => (
          <KpiCardView key={c.label} card={c} />
        ))}
      </div>
      {crossTenantNote && (
        <p
          data-cross-tenant-rows={crossTenantRows}
          className="mt-1 text-2xs text-muted-foreground"
        >
          {crossTenantNote}
        </p>
      )}
      {cancelledNote && (
        <p
          data-cancelled-rows={cancelledRows}
          className="mt-1 text-2xs text-muted-foreground"
        >
          {cancelledNote}
        </p>
      )}
      {marginBasisNote && (
        <p
          data-margin-basis={data.integrity?.margin_basis ?? undefined}
          className="mt-1 text-3xs text-muted-foreground"
        >
          {marginBasisNote}
        </p>
      )}
      <BasisNote figure="salesOutstanding" className="hidden md:block mt-1" />
    </>
  );
});
