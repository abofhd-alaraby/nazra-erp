import { formatDate, formatNumber } from "@/lib/format";
import { memo, useMemo } from "react";
import {
  Drawer,
  DrawerContent,
  DrawerHeader,
  DrawerTitle,
} from "@/components/ui/drawer";
import { Sheet, SheetHeader, SheetTitle } from "@/components/ui/sheet";
import { Badge } from "@/components/ui/badge";
import { FileText, CreditCard, Target, TrendingUp } from "@/ui/icons";
import { useIsMobile } from "@/hooks/use-mobile";
import { cn } from "@/lib/utils";
import type { KPIFilter } from "./types";
import type { Database } from "@/integrations/supabase/types";
import { ResponsiveSheetContent } from "@/components/shared/ResponsiveSheetContent";
import { SURFACE_TONE_CLASS, FINANCIAL_TONE_CLASS } from "@/ui/composites";
// Timeline rows borrow the financial state tones; anything else is a warning.
const STATUS_TONE: Record<string, "success" | "destructive"> = {
  paid: "success",
  overdue: "destructive",
};

type Invoice = Database["public"]["Tables"]["invoices"]["Row"];
type Payment = Database["public"]["Tables"]["payments"]["Row"];

interface TimelineEvent {
  id: string;
  date: string;
  type: "invoice" | "payment";
  amount: number;
  label: string;
  status?: string;
  method?: string;
}

const filterTitles: Record<KPIFilter, string> = {
  balance: "تفاصيل الرصيد",
  outstanding: "الفواتير المستحقة",
  purchases: "سجل المشتريات",
};

const filterIcons: Record<KPIFilter, React.ElementType> = {
  balance: CreditCard,
  outstanding: Target,
  purchases: TrendingUp,
};

const statusLabels: Record<string, string> = {
  paid: "مدفوع",
  partial: "جزئي",
  unpaid: "غير مدفوع",
  overdue: "متأخر",
};

type CreditNote = Database["public"]["Tables"]["credit_notes"]["Row"];

interface CustomerTimelineDrawerProps {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  filter: KPIFilter;
  invoices: Invoice[];
  payments: Payment[];
  creditNotes?: CreditNote[];
}

export const CustomerTimelineDrawer = memo(function CustomerTimelineDrawer({
  open,
  onOpenChange,
  filter,
  invoices,
  payments,
  creditNotes = [],
}: CustomerTimelineDrawerProps) {
  const isMobile = useIsMobile();

  const events = useMemo(() => {
    const items: TimelineEvent[] = [];

    if (filter === "balance" || filter === "purchases") {
      invoices.forEach((inv) =>
        items.push({
          id: inv.id,
          date: inv.created_at,
          type: "invoice",
          amount: inv.total_amount,
          label: inv.invoice_number,
          status: inv.payment_status,
        }),
      );
      payments.forEach((pay) =>
        items.push({
          id: pay.id,
          date: pay.payment_date,
          type: "payment",
          amount: pay.amount,
          label: pay.payment_number,
          method: pay.payment_method,
        }),
      );
    } else if (filter === "outstanding") {
      // Build credit note totals per invoice
      const creditByInvoice: Record<string, number> = {};
      creditNotes.forEach((cn) => {
        creditByInvoice[cn.invoice_id] =
          (creditByInvoice[cn.invoice_id] || 0) + cn.amount;
      });
      invoices
        .filter((inv) => inv.payment_status !== "paid")
        .forEach((inv) => {
          const creditAmount = creditByInvoice[inv.id] || 0;
          const outstanding =
            inv.total_amount - (inv.paid_amount || 0) - creditAmount;
          if (outstanding > 0) {
            items.push({
              id: inv.id,
              date: inv.created_at,
              type: "invoice",
              amount: outstanding,
              label: inv.invoice_number,
              status: inv.payment_status,
            });
          }
        });
    }

    return items
      .sort((a, b) => new Date(b.date).getTime() - new Date(a.date).getTime())
      .slice(0, 30);
  }, [filter, invoices, payments]);

  const Icon = filterIcons[filter];

  const content = (
    <div className="px-4 pb-6 max-h-[60vh] overflow-y-auto">
      {events.length === 0 ? (
        <p className="text-center text-muted-foreground py-8 text-sm">
          لا توجد بيانات
        </p>
      ) : (
        <div className="relative pe-6">
          {/* Timeline line */}
          <div className="absolute start-2 top-0 bottom-0 w-0.5 bg-border" />

          {events.map((event, i) => (
            <div key={event.id} className="relative mb-4 last:mb-0">
              {/* Dot */}
              <div
                className={cn(
                  "absolute -right-[1.15rem] top-1 h-3 w-3 rounded-full border-2 border-background",
                  event.type === "invoice" ? "bg-primary" : "bg-success",
                )}
              />

              <div className="bg-card rounded-lg border p-3">
                <div className="flex items-center justify-between mb-1">
                  <div className="flex items-center gap-1.5">
                    {event.type === "invoice" ? (
                      <FileText
                        className={`h-3.5 w-3.5 ${SURFACE_TONE_CLASS.primary.text}`}
                      />
                    ) : (
                      <CreditCard
                        className={`h-3.5 w-3.5 ${SURFACE_TONE_CLASS.success.text}`}
                      />
                    )}
                    <span className="text-xs font-medium">{event.label}</span>
                  </div>
                  {event.status && (
                    <Badge
                      className={cn(
                        "text-3xs px-1.5",
                        FINANCIAL_TONE_CLASS[
                          STATUS_TONE[event.status] ?? "warning"
                        ].chip,
                      )}
                    >
                      {statusLabels[event.status] || event.status}
                    </Badge>
                  )}
                </div>
                <div className="flex items-center justify-between">
                  <span
                    className={cn(
                      "font-bold text-sm",
                      event.type === "payment"
                        ? `${SURFACE_TONE_CLASS.success.text}`
                        : "text-foreground",
                    )}
                  >
                    {event.type === "payment" ? "+" : ""}
                    {formatNumber(event.amount)}
                  </span>
                  <span className="text-3xs text-muted-foreground">
                    {formatDate(event.date, { day: "numeric", month: "short" })}
                  </span>
                </div>
              </div>
            </div>
          ))}
        </div>
      )}
    </div>
  );

  if (isMobile) {
    return (
      <Drawer open={open} onOpenChange={onOpenChange}>
        <DrawerContent>
          <DrawerHeader>
            <DrawerTitle className="flex items-center gap-2">
              <Icon className="h-5 w-5" />
              {filterTitles[filter]}
            </DrawerTitle>
          </DrawerHeader>
          {content}
        </DrawerContent>
      </Drawer>
    );
  }

  return (
    <Sheet open={open} onOpenChange={onOpenChange}>
      <ResponsiveSheetContent side="left" className="w-[400px] sm:w-[450px]">
        <SheetHeader>
          <SheetTitle className="flex items-center gap-2">
            <Icon className="h-5 w-5" />
            {filterTitles[filter]}
          </SheetTitle>
        </SheetHeader>
        <div className="mt-4">{content}</div>
      </ResponsiveSheetContent>
    </Sheet>
  );
});
