import type { AlertType, AlertSeverity } from "@/hooks/useCustomerAlerts";
import { SURFACE_TONE_CLASS, type SurfaceTone } from "@/ui/composites";

/**
 * Alert severity borrows a surface tone. It is not a financial state: the
 * twelve document states stay in `financialStates`. Tailwind needs literal
 * class strings, so the tint map is written out rather than interpolated.
 */
const ALERT_TONE: Record<SurfaceTone, { color: string; tint: string }> = {
  destructive: {
    color: SURFACE_TONE_CLASS.destructive.text,
    tint: "bg-destructive/10",
  },
  warning: { color: SURFACE_TONE_CLASS.warning.text, tint: "bg-warning/10" },
  violet: { color: SURFACE_TONE_CLASS.violet.text, tint: "bg-violet/10" },
  primary: { color: SURFACE_TONE_CLASS.primary.text, tint: "bg-primary/10" },
  success: { color: SURFACE_TONE_CLASS.success.text, tint: "bg-success/10" },
  neutral: { color: SURFACE_TONE_CLASS.neutral.text, tint: "bg-muted" },
};

export interface AlertTypeInfo {
  type: AlertType;
  label: string;
  icon: string; // lucide icon name
  color: string; // tailwind text color for the icon
  bgColor: string; // light bg for badge
  severity: AlertSeverity;
}

export const ALERT_TYPE_CONFIG: Record<AlertType, AlertTypeInfo> = {
  credit_exceeded: {
    type: "credit_exceeded",
    label: "تجاوز ائتمان",
    icon: "AlertOctagon",
    color: ALERT_TONE.destructive.color,
    bgColor: ALERT_TONE.destructive.tint,
    severity: "error",
  },
  overdue_payment: {
    type: "overdue_payment",
    label: "فواتير متأخرة",
    icon: "Clock",
    color: ALERT_TONE.destructive.color,
    bgColor: ALERT_TONE.destructive.tint,
    severity: "error",
  },
  credit_approaching: {
    type: "credit_approaching",
    label: "اقتراب ائتمان",
    icon: "TrendingUp",
    color: ALERT_TONE.warning.color,
    bgColor: ALERT_TONE.warning.tint,
    severity: "warning",
  },
  upcoming_due: {
    type: "upcoming_due",
    label: "دفعات قريبة",
    icon: "CalendarClock",
    color: ALERT_TONE.warning.color,
    bgColor: ALERT_TONE.warning.tint,
    severity: "warning",
  },
  vip_no_contact: {
    type: "vip_no_contact",
    label: "VIP بدون تواصل",
    icon: "Crown",
    color: ALERT_TONE.violet.color,
    bgColor: ALERT_TONE.violet.tint,
    severity: "warning",
  },
  sales_decline: {
    type: "sales_decline",
    label: "انخفاض مبيعات",
    icon: "TrendingDown",
    color: ALERT_TONE.primary.color,
    bgColor: ALERT_TONE.primary.tint,
    severity: "info",
  },
  inactive: {
    type: "inactive",
    label: "عملاء خاملون",
    icon: "UserMinus",
    color: ALERT_TONE.neutral.color,
    bgColor: ALERT_TONE.neutral.tint,
    severity: "info",
  },
  new_customer: {
    type: "new_customer",
    label: "عملاء جدد",
    icon: "UserPlus",
    color: ALERT_TONE.success.color,
    bgColor: ALERT_TONE.success.tint,
    severity: "success",
  },
};

// Ordered by priority for display
export const ALERT_TYPE_ORDER: AlertType[] = [
  "credit_exceeded",
  "overdue_payment",
  "credit_approaching",
  "upcoming_due",
  "vip_no_contact",
  "sales_decline",
  "inactive",
  "new_customer",
];
