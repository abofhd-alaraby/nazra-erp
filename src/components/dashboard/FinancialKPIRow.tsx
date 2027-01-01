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
  const pctWithheld = data.grossMarginPct == null || partialFields.includes("gross_margin_pct");
  const valueWithheld = data.grossMarginValue == null || partialFields.includes("gross_margin_value");
  const marginEstimated = estimatedFields.includes("gross_margin_value");
  const basisRows = data.integrity?.basis_rows ?? 0;
  const marginRows = data.integrity?.margin_rows;
  const invalidRows = data.integrity?.suspect_rows ?? 0;
  // (مراجعة 101) «مفيش بنود» تقال بس لما يكون فيه صفر بنود فعلًا. وجود بنود مش صالحة
  // للحساب حالة تانية: العدّاد بيفضل صح، والسبب بيقول إنها غير صالحة.
  const noMarginRows = marginRows === 0 && invalidRows === 0;
  const marginRowsInvalid = invalidRows > 0;
  // (مراجعة 101) النسبة محسوبة على إيراد البنود، ورقم الإيراد المعروض على الشاشة
  // إجمالي فواتير. الفرق بيتقال مكتوب بدل ما الرقمين يبانوا من غير تفسير.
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
      ...(!pctWithheld
        ? {
            value: `${data.grossMarginPct}%`,
            hint: marginEstimated
              ? `${fmtCurrency(data.grossMarginValue as number)} · ${MARGIN_ESTIMATED_HINT}`
              : fmtCurrency(data.grossMarginValue as number),
            tone:
              (data.grossMarginPct as number) >= 20
                ? "success"
                : (data.grossMarginPct as number) >= 10
                  ? "warning"
                  : "destructive",
            estimated: marginEstimated,
            integrityCode: data.integrity?.code ?? undefined,
          }
        : !valueWithheld
          ? {
              value: fmtCurrency(data.grossMarginValue as number),
              title: MARGIN_PCT_WITHHELD_REASON,
              mobileNote: "النسبة غير متاحة — الرقم ده الهامش",
              hint: marginEstimated
                ? `النسبة غير متاحة — ده الهامش · ${MARGIN_ESTIMATED_HINT}`
                : "النسبة غير متاحة — ده الهامش",
              tone: "info",
              estimated: marginEstimated,
              integrityCode: data.integrity?.code ?? "DASHBOARD_DATA_INCOMPLETE",
            }
          : {
              value: "غير متاح",
              title: noMarginRows
                ? MARGIN_NO_ROWS_REASON
                : marginRowsInvalid
                  ? MARGIN_INVALID_ROWS_REASON
                  : MARGIN_BOTH_WITHHELD_REASON,
              mobileNote: noMarginRows
                ? "مفيش بنود الشهر — مش صفر"
                : marginRowsInvalid
                  ? `بنود غير صالحة للحساب (${invalidRows}) — مش صفر`
                  : "بنود مش من شركتنا — الرقم مش كامل",
              hint: "بيانات ناقصة — مش صفر",
              tone: "info",
              integrityCode: data.integrity?.code ?? "DASHBOARD_DATA_INCOMPLETE",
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
              c.estimated
                ? "تقديري"
                : c.integrityCode
                  ? "ناقص"
                  : undefined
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
