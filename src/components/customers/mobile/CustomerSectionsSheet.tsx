import { memo, useState } from "react";
import {
  Sheet,
  SheetContent,
  SheetHeader,
  SheetTitle,
  SheetTrigger,
} from "@/components/ui/sheet";
import { MoreHorizontal } from "@/ui/icons";
import { cn } from "@/lib/utils";
import { tooltips } from "@/lib/uiCopy";
import type { MobileSectionId } from "./CustomerIconStrip";

export interface SheetSectionItem {
  id: MobileSectionId;
  label: string;
  icon: React.ElementType;
  badge?: number;
}

interface CustomerSectionsSheetProps {
  items: SheetSectionItem[];
  activeSection: MobileSectionId;
  onPick: (id: MobileSectionId) => void;
  /** سواء أحد الأقسام داخل الـ Sheet نشط حالياً (لإبراز زر "المزيد") */
  isAnyActive?: boolean;
  /** تحكم خارجي اختياري */
  open?: boolean;
  onOpenChange?: (open: boolean) => void;
}

export const CustomerSectionsSheet = memo(function CustomerSectionsSheet({
  items,
  activeSection,
  onPick,
  isAnyActive,
  open,
  onOpenChange,
}: CustomerSectionsSheetProps) {
  const totalBadge = items.reduce((sum, it) => sum + (it.badge ?? 0), 0);
  const [internalOpen, setInternalOpen] = useState(false);
  const isOpen = open !== undefined ? open : internalOpen;
  const setOpen = (v: boolean) => {
    if (onOpenChange) onOpenChange(v);
    else setInternalOpen(v);
  };

  const handlePick = (id: MobileSectionId) => {
    onPick(id);
    setOpen(false);
  };

  return (
    <Sheet open={isOpen} onOpenChange={setOpen}>
      <SheetTrigger asChild>
        <button
          type="button"
          aria-label={tooltips.moreSections}
          className={cn(
            "flex flex-col items-center justify-center gap-1 rounded-lg px-2 py-1.5 min-w-[56px] min-h-11 shrink-0",
            "transition-all focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring",
            isAnyActive && "bg-primary/10",
          )}
        >
          <div className="relative flex items-center justify-center w-8 h-8 rounded-lg">
            <MoreHorizontal
              className={cn(
                "h-[18px] w-[18px]",
                isAnyActive ? "text-primary" : "text-muted-foreground",
              )}
            />
            {totalBadge > 0 && (
              <span
                className="absolute -top-1 -right-1 min-w-[16px] h-4 px-1 rounded-full bg-destructive text-destructive-foreground text-3xs font-bold flex items-center justify-center leading-none shadow"
                aria-hidden
              >
                {totalBadge > 99 ? "99+" : totalBadge}
              </span>
            )}
          </div>
          <span
            className={cn(
              "text-3xs font-medium leading-none",
              isAnyActive ? "text-primary" : "text-muted-foreground",
            )}
          >
            المزيد
          </span>
        </button>
      </SheetTrigger>
      <SheetContent side="bottom" className="rounded-t-xl">
        <SheetHeader>
          <SheetTitle>المزيد من الأقسام</SheetTitle>
        </SheetHeader>
        <div className="grid grid-cols-3 gap-2 mt-4 pb-4">
          {items.map(({ id, label, icon: Icon, badge }) => {
            const active = activeSection === id;
            return (
              <button
                key={id}
                type="button"
                onClick={() => handlePick(id)}
                aria-label={badge ? `${label} (${badge})` : label}
                className={cn(
                  "relative flex flex-col items-center justify-center gap-1.5 h-20 rounded-xl border transition-all min-h-16",
                  "active:scale-[0.97] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring",
                  active
                    ? "bg-primary/10 border-primary/30 text-primary-text"
                    : "bg-card hover:bg-muted text-foreground",
                )}
              >
                <Icon className="h-5 w-5" aria-hidden />
                <span className="text-xs font-medium">{label}</span>
                {badge && badge > 0 ? (
                  <span className="absolute top-1 start-1 min-w-[18px] h-4 px-1 rounded-full bg-destructive text-destructive-foreground text-3xs font-bold flex items-center justify-center leading-none">
                    {badge > 99 ? "99+" : badge}
                  </span>
                ) : null}
              </button>
            );
          })}
        </div>
      </SheetContent>
    </Sheet>
  );
});
