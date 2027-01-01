import { memo } from "react";
import {
  Info,
  CreditCard,
  BarChart3,
  ShoppingCart,
  Package,
  Star,
  Activity,
  Paperclip,
  Printer,
  StickyNote,
} from "@/ui/icons";
import { ScrollArea, ScrollBar } from "@/components/ui/scroll-area";
import { cn } from "@/lib/utils";
import { SURFACE_TONE_CLASS } from "@/ui/composites";

export type SupplierMobileSectionId =
  | "none"
  | "info"
  | "financial"
  | "orders"
  | "payments"
  | "analytics"
  | "products"
  | "rating"
  | "activity"
  | "attachments"
  | "statement"
  | "notes";

interface SupplierIconStripProps {
  activeSection: SupplierMobileSectionId;
  onSectionChange: (section: SupplierMobileSectionId) => void;
}

// Navigation is not data: the strip uses the one accent tone for the active
// section instead of eleven different hues. The label and the icon carry which
// section it is, so colour is never the only signal.
const stripIcons = [
  { id: "info" as const, label: "بيانات", icon: Info },
  { id: "financial" as const, label: "مالي", icon: CreditCard },
  { id: "orders" as const, label: "طلبات", icon: ShoppingCart },
  { id: "payments" as const, label: "مدفوعات", icon: CreditCard },
  { id: "analytics" as const, label: "تحليلات", icon: BarChart3 },
  { id: "products" as const, label: "منتجات", icon: Package },
  { id: "rating" as const, label: "تقييم", icon: Star },
  { id: "activity" as const, label: "نشاطات", icon: Activity },
  { id: "attachments" as const, label: "مرفقات", icon: Paperclip },
  { id: "statement" as const, label: "كشف حساب", icon: Printer },
  { id: "notes" as const, label: "ملاحظات", icon: StickyNote },
] as const;

export const SupplierIconStrip = memo(function SupplierIconStrip({
  activeSection,
  onSectionChange,
}: SupplierIconStripProps) {
  return (
    <div className="bg-card border rounded-xl shadow-sm py-2">
      <ScrollArea className="w-full">
        <div className="flex items-center gap-1 px-2">
          {stripIcons.map((item) => {
            const Icon = item.icon;
            const isActive = activeSection === item.id;
            return (
              <button
                key={item.id}
                onClick={() =>
                  onSectionChange(activeSection === item.id ? "none" : item.id)
                }
                className={cn(
                  "flex flex-col items-center justify-center gap-1 rounded-lg px-2 py-1.5 min-w-[52px] shrink-0 transition-all",
                  isActive && SURFACE_TONE_CLASS.primary.soft,
                )}
              >
                <div
                  className={cn(
                    "flex items-center justify-center w-8 h-8 rounded-lg transition-all",
                    isActive
                      ? SURFACE_TONE_CLASS.primary.soft
                      : "bg-transparent",
                  )}
                >
                  <Icon
                    className={cn(
                      "h-4.5 w-4.5",
                      isActive
                        ? SURFACE_TONE_CLASS.primary.text
                        : "text-muted-foreground",
                    )}
                  />
                </div>
                <span
                  className={cn(
                    "text-3xs font-medium leading-none whitespace-nowrap",
                    isActive
                      ? SURFACE_TONE_CLASS.primary.text
                      : "text-muted-foreground",
                  )}
                >
                  {item.label}
                </span>
              </button>
            );
          })}
        </div>
        <ScrollBar orientation="horizontal" />
      </ScrollArea>
    </div>
  );
});
