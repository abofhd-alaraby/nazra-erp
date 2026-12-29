import { memo, useCallback, useEffect, useRef, useState } from "react";
import {
  FileText,
  CreditCard,
  Info,
  StickyNote,
  BarChart3,
  ShoppingCart,
  Printer,
  Clock,
  Bell,
  MessageSquare,
  Paperclip,
} from "@/ui/icons";
import { ScrollArea, ScrollBar } from "@/components/ui/scroll-area";
import { cn } from "@/lib/utils";
import { regions } from "@/lib/uiCopy";

export type MobileSectionId =
  | "none"
  | "invoices"
  | "payments"
  | "info"
  | "notes"
  | "analytics"
  | "sales"
  | "statement"
  | "aging"
  | "reminders"
  | "communications"
  | "attachments";

interface CustomerIconStripProps {
  activeSection: MobileSectionId;
  onSectionChange: (section: MobileSectionId) => void;
  /** Optional badge counts per section (e.g. overdue invoices, upcoming reminders) */
  badges?: Partial<Record<MobileSectionId, number>>;
  /** Optional slot rendered after the primary icons (used for the "More" sheet) */
  extraSlot?: React.ReactNode;
}

/** Top 6 most-used sections — secondary sections live in the "More" sheet. */
/** الترتيب مُجمَّع منطقياً: مالي → متابعة → مبيعات */
export const PRIMARY_STRIP_IDS = [
  "invoices",
  "payments",
  "statement",
  "reminders",
  "aging",
  "sales",
] as const;
export const SECONDARY_STRIP_IDS = [
  "analytics",
  "communications",
  "notes",
  "info",
  "attachments",
] as const;

type StripGroup = "finance" | "followup" | "sales";

const allStripIcons = [
  {
    id: "invoices" as const,
    label: "فواتير",
    icon: FileText,
    tone: "primary",
    group: "finance" as StripGroup,
  },
  {
    id: "payments" as const,
    label: "مدفوعات",
    icon: CreditCard,
    tone: "success",
    group: "finance" as StripGroup,
  },
  {
    id: "statement" as const,
    label: "كشف حساب",
    icon: Printer,
    tone: "primary",
    group: "finance" as StripGroup,
  },
  {
    id: "reminders" as const,
    label: "تذكيرات",
    icon: Bell,
    tone: "warning",
    group: "followup" as StripGroup,
  },
  {
    id: "aging" as const,
    label: "أعمار ديون",
    icon: Clock,
    tone: "destructive",
    group: "followup" as StripGroup,
  },
  {
    id: "sales" as const,
    label: "مبيعات",
    icon: ShoppingCart,
    tone: "primary",
    group: "sales" as StripGroup,
  },
  {
    id: "analytics" as const,
    label: "تحليلات",
    icon: BarChart3,
    tone: "primary",
    group: "sales" as StripGroup,
  },
  {
    id: "communications" as const,
    label: "تواصل",
    icon: MessageSquare,
    tone: "success",
    group: "followup" as StripGroup,
  },
  {
    id: "notes" as const,
    label: "ملاحظات",
    icon: StickyNote,
    tone: "warning",
    group: "followup" as StripGroup,
  },
  {
    id: "info" as const,
    label: "بيانات",
    icon: Info,
    tone: "primary",
    group: "sales" as StripGroup,
  },
  {
    id: "attachments" as const,
    label: "مرفقات",
    icon: Paperclip,
    tone: "muted",
    group: "sales" as StripGroup,
  },
] as const;

export const STRIP_META = allStripIcons;
const stripIcons = PRIMARY_STRIP_IDS.map((pid) =>
  allStripIcons.find((i) => i.id === pid)!,
);

type Tone = (typeof stripIcons)[number]["tone"];

// Higher contrast bg (/15) + bold fg for the active tab — meets WCAG AA on light/dark
const toneClass: Record<Tone, { fg: string; bg: string }> = {
  primary: { fg: "text-primary-text", bg: "bg-primary/15" },
  success: { fg: "text-success", bg: "bg-success/15" },
  warning: { fg: "text-warning", bg: "bg-warning/15" },
  destructive: { fg: "text-destructive", bg: "bg-destructive/15" },
  muted: { fg: "text-foreground", bg: "bg-muted" },
};

export const CustomerIconStrip = memo(function CustomerIconStrip({
  activeSection,
  onSectionChange,
  badges,
  extraSlot,
}: CustomerIconStripProps) {
  const wrapperRef = useRef<HTMLDivElement>(null);
  const [edges, setEdges] = useState({ start: false, end: false });

  const updateEdges = useCallback(() => {
    const viewport = wrapperRef.current?.querySelector<HTMLDivElement>(
      "[data-radix-scroll-area-viewport]",
    );
    if (!viewport) return;
    const max = viewport.scrollWidth - viewport.clientWidth;
    const left = Math.abs(viewport.scrollLeft);
    setEdges({
      start: left < max - 4,
      end: left > 4,
    });
  }, []);

  useEffect(() => {
    updateEdges();
    const viewport = wrapperRef.current?.querySelector<HTMLDivElement>(
      "[data-radix-scroll-area-viewport]",
    );
    if (!viewport) return;
    viewport.addEventListener("scroll", updateEdges, { passive: true });
    window.addEventListener("resize", updateEdges);
    return () => {
      viewport.removeEventListener("scroll", updateEdges);
      window.removeEventListener("resize", updateEdges);
    };
  }, [updateEdges]);

  // Scroll the active button into view when section changes externally
  useEffect(() => {
    const viewport = wrapperRef.current?.querySelector<HTMLDivElement>(
      "[data-radix-scroll-area-viewport]",
    );
    if (!viewport) return;
    const active = viewport.querySelector<HTMLButtonElement>(
      '[role="tab"][aria-selected="true"]',
    );
    if (active) {
      active.scrollIntoView({
        behavior: "smooth",
        inline: "center",
        block: "nearest",
      });
    }
  }, [activeSection]);

  const handleKeyDown = (
    e: React.KeyboardEvent<HTMLButtonElement>,
    index: number,
  ) => {
    const last = stripIcons.length - 1;
    let nextIndex: number | null = null;

    if (e.key === "ArrowRight" || e.key === "ArrowLeft") {
      // RTL: ArrowRight = previous, ArrowLeft = next
      const dir = e.key === "ArrowLeft" ? 1 : -1;
      nextIndex = (index + dir + stripIcons.length) % stripIcons.length;
    } else if (e.key === "Home") {
      nextIndex = 0;
    } else if (e.key === "End") {
      nextIndex = last;
    }

    if (nextIndex === null) return;
    e.preventDefault();
    const buttons =
      e.currentTarget.parentElement?.querySelectorAll<HTMLButtonElement>(
        '[role="tab"]',
      );
    buttons?.[nextIndex]?.focus();
  };

  return (
    <div
      ref={wrapperRef}
      className="relative bg-card border rounded-xl shadow-sm py-2"
    >
      {/* Edge fade hints for horizontal scroll */}
      <div
        aria-hidden
        className={cn(
          "pointer-events-none absolute top-0 bottom-0 start-0 w-6 rounded-s-xl",
          "bg-gradient-to-l from-card to-transparent transition-opacity",
          edges.start ? "opacity-100" : "opacity-0",
        )}
      />
      <div
        aria-hidden
        className={cn(
          "pointer-events-none absolute top-0 bottom-0 end-0 w-6 rounded-e-xl",
          "bg-gradient-to-r from-card to-transparent transition-opacity",
          edges.end ? "opacity-100" : "opacity-0",
        )}
      />

      <ScrollArea className="w-full">
        <div
          className="flex items-center gap-1.5 px-2"
          role="tablist"
          aria-orientation="horizontal"
          aria-label={regions.customerSections}
        >
          {stripIcons.map((item, index) => {
            const Icon = item.icon;
            const isActive = activeSection === item.id;
            const badge = badges?.[item.id] ?? 0;
            const tone = toneClass[item.tone];
            const prevGroup = index > 0 ? stripIcons[index - 1].group : null;
            const showSeparator =
              prevGroup !== null && prevGroup !== item.group;

            return (
              <div key={item.id} className="flex items-center gap-1.5 shrink-0">
                {showSeparator && (
                  <span
                    aria-hidden
                    className="h-8 w-px bg-border/60 mx-1 shrink-0"
                  />
                )}
                <button
                  role="tab"
                  aria-selected={isActive}
                  aria-current={isActive ? "page" : undefined}
                  aria-label={
                    badge > 0
                      ? `${item.label} — ${badge} عنصر بحاجة لانتباه`
                      : item.label
                  }
                  tabIndex={isActive ? 0 : -1}
                  onKeyDown={(e) => handleKeyDown(e, index)}
                  onClick={() =>
                    onSectionChange(
                      activeSection === item.id ? "none" : item.id,
                    )
                  }
                  className={cn(
                    "flex flex-col items-center justify-center gap-1 rounded-lg px-2 py-1.5 min-w-[64px] min-h-11 shrink-0",
                    "transition-all focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 focus-visible:ring-offset-card",
                    isActive && tone.bg,
                  )}
                >
                  <div
                    className={cn(
                      "relative flex items-center justify-center w-8 h-8 rounded-lg transition-all",
                      isActive ? tone.bg : "bg-transparent",
                    )}
                  >
                    <Icon
                      aria-hidden
                      className={cn(
                        "h-[18px] w-[18px]",
                        isActive ? tone.fg : "text-foreground/70",
                      )}
                    />
                    {badge > 0 && (
                      <span
                        className="absolute -top-1 -right-1 min-w-[16px] h-4 px-1 rounded-full bg-destructive text-destructive-foreground text-3xs font-bold flex items-center justify-center leading-none shadow ring-2 ring-card"
                        aria-hidden
                      >
                        {badge > 99 ? "99+" : badge}
                      </span>
                    )}
                  </div>
                  <span
                    className={cn(
                      "text-3xs leading-none whitespace-nowrap",
                      isActive
                        ? `${tone.fg} font-bold`
                        : "text-foreground/80 font-medium",
                    )}
                  >
                    {item.label}
                  </span>
                </button>
              </div>
            );
          })}
          {extraSlot}
        </div>
        <ScrollBar orientation="horizontal" />
      </ScrollArea>
    </div>
  );
});
