import React, { memo } from "react";
import { useNavigate } from "@/lib/router-compat";
import { cn } from "@/lib/utils";
import { TrendingUp, TrendingDown, type LucideIcon } from "@/ui/icons";
import { prefetchByPath } from "@/lib/prefetch";

import { formatPercent } from "@/lib/format";
export type ChipTone =
  | "primary"
  | "success"
  | "warning"
  | "destructive"
  | "info"
  | "muted";

const toneClasses: Record<
  ChipTone,
  { icon: string; count: string; bg: string }
> = {
  primary: {
    icon: "text-primary-text",
    count: "bg-primary/15 text-primary-text",
    bg: "bg-primary/5 border-primary/20 hover:bg-primary/10",
  },
  success: {
    icon: "text-success",
    count: "bg-success/15 text-success",
    bg: "bg-success/5 border-success/20 hover:bg-success/10",
  },
  warning: {
    icon: "text-warning",
    count: "bg-warning/15 text-warning",
    bg: "bg-warning/5 border-warning/20 hover:bg-warning/10",
  },
  destructive: {
    icon: "text-destructive",
    count: "bg-destructive/15 text-destructive",
    bg: "bg-destructive/5 border-destructive/25 hover:bg-destructive/10",
  },
  info: {
    icon: "text-accent-foreground",
    count: "bg-accent text-accent-foreground",
    bg: "bg-accent/30 border-accent/40 hover:bg-accent/50",
  },
  muted: {
    icon: "text-muted-foreground",
    count: "bg-muted text-foreground",
    bg: "bg-card border-border hover:bg-accent",
  },
};

interface DashboardChipProps {
  label: string;
  value: string | number;
  icon: LucideIcon;
  tone?: ChipTone;
  href?: string;
  trend?: number | null;
  /** short state badge shown in the chip itself (e.g. «تقديري» / «ناقص») */
  marker?: string;
  /** full reason, carried as title + aria-label (tooltip + screen readers) */
  hint?: string;
  /** short reason rendered as a **visible second line** — a phone has no hover */
  note?: string;
}

/**
 * Compact chip matching CustomerStatsBar pattern.
 * h-9 px-3 rounded-lg, icon h-3.5, value pill h-[18px] text-3xs.
 */
export const DashboardChip = memo(function DashboardChip({
  label,
  value,
  icon: Icon,
  tone = "primary",
  href,
  trend,
  marker,
  hint,
  note,
}: DashboardChipProps) {
  const navigate = useNavigate();
  const t = toneClasses[tone];
  const onClick = href ? () => navigate(href) : undefined;
  const onHover = href ? () => prefetchByPath(href.split("?")[0]) : undefined;

  return (
    <button
      type="button"
      onClick={onClick}
      onMouseEnter={onHover}
      onTouchStart={onHover}
      className={cn(
        "shrink-0 inline-flex px-3 rounded-lg text-xs font-medium border",
        "text-foreground transition-all duration-200 active:scale-95",
        // (مراجعة الشريك على PR 101، البند ٥) الشريحة اللي بتحمل سببًا مكتوبًا ليها
        // **حد أقصى للعرض** والنص بيلفّ جوّاها. قبل كده الشريحة كانت بتتمدد على عرض
        // النص، فسبب واحد طويل بيوسّع الشريط ويدفن باقي الشرائح برّه الشاشة.
        note
          ? "flex-col items-start justify-center gap-1 py-1.5 max-w-[16rem]"
          : "items-center gap-1.5 h-9",
        t.bg,
      )}
      title={hint}
      aria-label={`${label}: ${value}${marker ? ` (${marker})` : ""}${hint ? ` — ${hint}` : ""}`}
    >
      <span className="inline-flex items-center gap-1.5 min-w-0 max-w-full flex-wrap">
        <Icon className={cn("h-3.5 w-3.5 shrink-0", t.icon)} />
        <span className="truncate max-w-[110px]">{label}</span>
        <span
          className={cn(
            "text-3xs font-bold rounded-full min-w-[18px] h-[18px] flex items-center justify-center px-1.5 tabular-nums",
            t.count,
          )}
        >
          {value}
        </span>
        {marker && (
          <span className="text-3xs font-bold text-muted-foreground shrink-0">
            {marker}
          </span>
        )}
        {trend !== null && trend !== undefined && (
          <span
            className={cn(
              "inline-flex items-center gap-0.5 text-3xs tabular-nums",
              trend >= 0 ? "text-success" : "text-destructive",
            )}
          >
            {trend >= 0 ? (
              <TrendingUp className="h-2.5 w-2.5" />
            ) : (
              <TrendingDown className="h-2.5 w-2.5" />
            )}
            {formatPercent(Math.abs(trend) / 100, 0)}
          </span>
        )}
      </span>
      {note && (
        // (البند ٥) السبب **نص ظاهر** بيلفّ على كذا سطر — مش تلميح محتاج وقوف مؤشر
        // (الموبايل ماعندهوش hover)، وبخط ١١px مش ١٠px.
        <span className="text-2xs text-muted-foreground leading-snug text-start whitespace-normal break-words max-w-full">
          {note}
        </span>
      )}
    </button>
  );
});
