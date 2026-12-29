import { Users, Building2 } from "@/ui/icons";
import { SURFACE_TONE_CLASS } from "@/ui/composites";
import type { Database } from "@/integrations/supabase/types";

export type Customer = Database["public"]["Tables"]["customers"]["Row"];
export type CustomerAddress =
  Database["public"]["Tables"]["customer_addresses"]["Row"];

/**
 * Membership tiers are not financial states: they borrow a surface tone.
 * Measured contrast of the tone text on its own /10 tint: neutral 16.31 /
 * 12.86, warning 6.21 / 8.02, violet 7.38 / 6.46 (light / dark).
 */
export const vipColors: Record<string, string> = {
  regular: SURFACE_TONE_CLASS.neutral.badge,
  silver: SURFACE_TONE_CLASS.neutral.badge,
  gold: SURFACE_TONE_CLASS.warning.badge,
  platinum: SURFACE_TONE_CLASS.violet.badge,
};

export const vipLabels: Record<string, string> = {
  regular: "عادي",
  silver: "فضي",
  gold: "ذهبي",
  platinum: "بلاتيني",
};

export const typeLabels: Record<string, string> = {
  individual: "فرد",
  company: "شركة",
  farm: "مزرعة",
};

export const typeIcons = {
  individual: Users,
  company: Building2,
  farm: Users,
};

/**
 * A positive balance is money owed to us, so it carries the warning tone.
 * Zero and credit balances are neutral. This is a tone use, not a financial
 * state: documents own the twelve states, a customer row owns one tone.
 */
export const getBalanceColor = (balance: number): string =>
  balance > 0
    ? SURFACE_TONE_CLASS.warning.text
    : SURFACE_TONE_CLASS.neutral.text;

export const vipOptions = [
  { value: "regular", label: "عادي" },
  { value: "silver", label: "فضي" },
  { value: "gold", label: "ذهبي" },
  { value: "platinum", label: "بلاتيني" },
];

export const statusOptions = [
  { value: "active", label: "نشط" },
  { value: "inactive", label: "غير نشط" },
];

// Tab group definitions for details page
export const tabGroups = [
  {
    id: "basic",
    label: "الأساسي",
    tabs: [
      {
        value: "basic-info",
        label: "البيانات الأساسية",
        iconName: "MapPin" as const,
      },
      { value: "notes", label: "الملاحظات", iconName: "StickyNote" as const },
      {
        value: "attachments",
        label: "المرفقات",
        iconName: "Paperclip" as const,
      },
      { value: "reminders", label: "التذكيرات", iconName: "Bell" as const },
    ],
  },
  {
    id: "sales",
    label: "المبيعات",
    tabs: [
      { value: "invoices", label: "الفواتير", iconName: "FileText" as const },
      {
        value: "quotations",
        label: "عروض الأسعار",
        iconName: "Globe" as const,
      },
      {
        value: "orders",
        label: "أوامر البيع",
        iconName: "ShoppingCart" as const,
      },
    ],
  },
  {
    id: "financial",
    label: "المالي",
    tabs: [
      {
        value: "payments",
        label: "المدفوعات",
        iconName: "CreditCard" as const,
      },
      {
        value: "credit-notes",
        label: "إشعارات دائنة",
        iconName: "FileText" as const,
      },
      {
        value: "financial",
        label: "الملخص المالي",
        iconName: "Wallet" as const,
      },
      { value: "statement", label: "كشف الحساب", iconName: "Printer" as const },
      { value: "aging", label: "أعمار الديون", iconName: "Clock" as const },
    ],
  },
  {
    id: "analytics",
    label: "التحليلات",
    tabs: [
      {
        value: "analytics",
        label: "التحليلات",
        iconName: "BarChart3" as const,
      },
      {
        value: "communications",
        label: "التواصل",
        iconName: "MessageSquare" as const,
      },
      { value: "activity", label: "النشاط", iconName: "Activity" as const },
    ],
  },
];
