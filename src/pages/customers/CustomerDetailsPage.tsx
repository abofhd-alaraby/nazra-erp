import {
  useState,
  useRef,
  useEffect,
  useMemo,
  lazy,
  Suspense,
  useCallback,
} from "react";
import { useParams, useNavigate, useSearchParams } from "@/lib/router-compat";
import { useMutation, useQueryClient } from "@tanstack/react-query";

import { Button } from "@/components/ui/button";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";
import { ScrollArea, ScrollBar } from "@/components/ui/scroll-area";
import {
  Edit,
  MapPin,
  Paperclip,
  ShoppingCart,
  Activity,
  FileText,
  CreditCard,
  Bell,
  MessageSquare,
  BarChart3,
  Globe,
  Clock,
  Printer,
  Wallet,
  StickyNote,
  ChevronLeft,
} from "@/ui/icons";
import CustomerFormDialog from "@/components/customers/dialogs/CustomerFormDialog";
import CustomerAddressDialog from "@/components/customers/dialogs/CustomerAddressDialog";
import { DetailPageSkeleton } from "@/components/shared/DetailPageSkeleton";
import { LiveRegion } from "@/components/shared/LiveRegion";
import {
  useCustomerDetail,
  useCustomerNavigation,
  useUpcomingReminders,
} from "@/hooks/customers";
import { useSeo } from "@/hooks/useSeo";
import { buildOgImageUrl } from "@/lib/seo/ogImage";
import { useAnnouncer } from "@/hooks/useAnnouncer";
import CreditNoteFormDialog from "@/components/credit-notes/CreditNoteFormDialog";
import PaymentFormDialog from "@/components/payments/PaymentFormDialog";
import InvoiceFormDialog from "@/components/invoices/InvoiceFormDialog";
import { InvoicePrintView } from "@/components/print/InvoicePrintView";
import type { Database } from "@/integrations/supabase/types";
import { CustomerProfileDesktop } from "@/components/customers/profile/CustomerProfileDesktop";
import { CustomerSmartAlerts } from "@/components/customers/details/CustomerSmartAlerts";
import { CustomerPinnedNote } from "@/components/customers/details/CustomerPinnedNote";
import { CustomerKPICards } from "@/components/customers/details/CustomerKPICards";
import { CustomerHealthBadge } from "@/components/customers/details/CustomerHealthBadge";
import { CustomerMobileProfile } from "@/components/customers/mobile/CustomerMobileProfile";
import {
  CustomerIconStrip,
  PRIMARY_STRIP_IDS,
  SECONDARY_STRIP_IDS,
  STRIP_META,
} from "@/components/customers/mobile/CustomerIconStrip";
import type { MobileSectionId } from "@/components/customers/mobile/CustomerIconStrip";
import { CustomerCompressedHeader } from "@/components/customers/mobile/CustomerCompressedHeader";
import { CustomerQuickSuggestions } from "@/components/customers/mobile/CustomerQuickSuggestions";

import { CustomerSectionsSheet } from "@/components/customers/mobile/CustomerSectionsSheet";

import { CustomerSwipeHint } from "@/components/customers/mobile/CustomerSwipeHint";
import { WindowPullToRefresh } from "@/components/mobile/WindowPullToRefresh";
import { useLastVisitedSection } from "@/hooks/customers/useLastVisitedSection";
import { haptics } from "@/lib/haptics";
import { MobileDetailHeader } from "@/components/mobile/MobileDetailHeader";
import { PageWrapper } from "@/components/shared/PageWrapper";
import { ChartErrorBoundary } from "@/components/shared/ChartErrorBoundary";
import { LazyOnVisible } from "@/components/shared/LazyOnVisible";
import { ChartSkeleton } from "@/components/shared/ChartSkeleton";
import { useIsMobile } from "@/hooks/use-mobile";
import { cn } from "@/lib/utils";
import { useToast } from "@/hooks/use-toast";
import { tabGroups } from "@/lib/customerConstants";
import { customerRepository } from "@/application/queries/customers";
import { verifyPermissionOnServer } from "@/lib/api/secureOperations";
import type { CustomerAddress } from "@/lib/customerConstants";
import type { Customer } from "@/lib/customerConstants";

// Lazy-loaded tab components
const CustomerTabBasicInfo = lazy(() =>
  import("@/components/customers/tabs/CustomerTabBasicInfo").then((m) => ({
    default: m.CustomerTabBasicInfo,
  })),
);
const CustomerTabNotes = lazy(() =>
  import("@/components/customers/tabs/CustomerTabNotes").then((m) => ({
    default: m.CustomerTabNotes,
  })),
);
const CustomerTabInvoices = lazy(() =>
  import("@/components/customers/tabs/CustomerTabInvoices").then((m) => ({
    default: m.CustomerTabInvoices,
  })),
);
const CustomerTabPayments = lazy(() =>
  import("@/components/customers/tabs/CustomerTabPayments").then((m) => ({
    default: m.CustomerTabPayments,
  })),
);
const CustomerTabQuotations = lazy(() =>
  import("@/components/customers/tabs/CustomerTabQuotations").then((m) => ({
    default: m.CustomerTabQuotations,
  })),
);
const CustomerTabOrders = lazy(() =>
  import("@/components/customers/tabs/CustomerTabOrders").then((m) => ({
    default: m.CustomerTabOrders,
  })),
);
const CustomerTabActivity = lazy(() =>
  import("@/components/customers/tabs/CustomerTabActivity").then((m) => ({
    default: m.CustomerTabActivity,
  })),
);
const CustomerTabAttachments = lazy(() =>
  import("@/components/customers/tabs/CustomerTabAttachments").then((m) => ({
    default: m.CustomerTabAttachments,
  })),
);
const StatementOfAccount = lazy(
  () => import("@/components/customers/details/StatementOfAccount"),
);
const CustomerFinancialSummary = lazy(
  () => import("@/components/customers/details/CustomerFinancialSummary"),
);
const CustomerPurchaseChart = lazy(
  () => import("@/components/customers/details/CustomerPurchaseChart"),
);
const AgingDonutChart = lazy(() =>
  import("@/components/customers/charts/AgingDonutChart").then((m) => ({
    default: m.AgingDonutChart,
  })),
);
const CashFlowLineChart = lazy(() =>
  import("@/components/customers/charts/CashFlowLineChart").then((m) => ({
    default: m.CashFlowLineChart,
  })),
);
const TopProductsChart = lazy(() =>
  import("@/components/customers/charts/TopProductsChart").then((m) => ({
    default: m.TopProductsChart,
  })),
);
const CustomerAgingReport = lazy(
  () => import("@/components/customers/details/CustomerAgingReport"),
);
const CommunicationLogTab = lazy(
  () => import("@/components/customers/details/CommunicationLogTab"),
);
const CustomerReminderSection = lazy(
  () => import("@/components/customers/dialogs/CustomerReminderDialog"),
);
const CustomerTabCreditNotes = lazy(() =>
  import("@/components/customers/tabs/CustomerTabCreditNotes").then((m) => ({
    default: m.CustomerTabCreditNotes,
  })),
);
const CustomerSalesPipeline = lazy(() =>
  import("@/components/customers/details/CustomerSalesPipeline").then((m) => ({
    default: m.CustomerSalesPipeline,
  })),
);

import MobileDetailSection from "@/components/mobile/MobileDetailSection";
import { MobileListSkeleton } from "@/components/customers/mobile/MobileListSkeleton";
import { formatEGP } from "@/lib/format/money";

const tabIcons: Record<string, React.ElementType> = {
  "basic-info": MapPin,
  notes: StickyNote,
  attachments: Paperclip,
  reminders: Bell,
  invoices: FileText,
  quotations: Globe,
  orders: ShoppingCart,
  payments: CreditCard,
  "credit-notes": FileText,
  financial: Wallet,
  statement: Printer,
  aging: Clock,
  analytics: BarChart3,
  communications: MessageSquare,
  activity: Activity,
};

const TabSkeleton = () => (
  <div className="space-y-3 py-4 animate-pulse min-h-[280px]">
    <div className="h-10 bg-muted rounded-lg w-full" />
    <div className="h-24 bg-muted rounded-lg w-full" />
    <div className="h-16 bg-muted rounded-lg w-full" />
    <div className="h-16 bg-muted rounded-lg w-3/4" />
  </div>
);

/* ─── Section labels for mobile ─── */
const sectionLabels: Record<string, string> = {
  invoices: "الفواتير",
  payments: "المدفوعات",
  info: "البيانات الأساسية",
  notes: "الملاحظات",
  analytics: "التحليلات والمؤشرات",
  sales: "العروض والأوامر",
  statement: "كشف الحساب",
  aging: "أعمار الديون",
  reminders: "التذكيرات",
  communications: "سجل التواصل",
  attachments: "المرفقات",
};

function SectionHeader({
  sectionId,
  onBack,
}: {
  sectionId: MobileSectionId;
  onBack: () => void;
}) {
  const label = sectionLabels[sectionId];
  if (!label) return null;
  return (
    <div className="flex items-center justify-between mb-2 px-1">
      <h3 className="text-sm font-bold text-foreground">{label}</h3>
      <button
        type="button"
        onClick={onBack}
        className="inline-flex items-center gap-1 text-xs text-primary hover:underline focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring rounded px-1.5 py-0.5"
        aria-label="العودة للنظرة العامة"
      >
        <ChevronLeft className="h-3.5 w-3.5" />
        العودة للملخص
      </button>
    </div>
  );
}

/* ─── Mobile Customer View with scroll-based sticky header ─── */
interface MobileCustomerViewProps {
  customer: Customer;
  customerId: string;
  detail: ReturnType<typeof useCustomerDetail>;
  mobileSection: MobileSectionId;
  setMobileSection: (s: MobileSectionId) => void;
  onEdit: () => void;
  onNewInvoice: () => void;
  onNewPayment: () => void;
  onNewQuotation: () => void;
  onNewOrder: () => void;
  onNewCreditNote: () => void;
  onWhatsApp: () => void;
  onImageUpdate: (url: string | null) => void;
  onToggleActive: () => void;
  onChangeVip: (level: string) => void;
  onQuickPay: (invoiceId: string) => void;
  setSelectedAddress: (a: CustomerAddress | null) => void;
  setAddressDialogOpen: (v: boolean) => void;
  upcomingReminders: number;
  navProps: {
    hasPrev: boolean;
    hasNext: boolean;
    onPrev: () => void;
    onNext: () => void;
  };
  /** عناصر تُحشَر تحت بطاقة الملف مباشرةً (تنبيهات/شارة صحة/ملاحظة مثبّتة) */
  belowProfileSlot?: React.ReactNode;
}

function MobileCustomerView({
  customer,
  customerId,
  detail,
  mobileSection,
  setMobileSection,
  onEdit,
  onNewInvoice,
  onNewPayment,
  onNewQuotation,
  onNewOrder,
  onNewCreditNote,
  onWhatsApp,
  onImageUpdate,
  onToggleActive,
  onChangeVip,
  onQuickPay,
  setSelectedAddress,
  setAddressDialogOpen,
  upcomingReminders,
  navProps,
  belowProfileSlot,
}: MobileCustomerViewProps) {
  const heroRef = useRef<HTMLDivElement>(null);
  const sectionRef = useRef<HTMLDivElement>(null);
  const [showCompressed, setShowCompressed] = useState(false);
  const swipeStartX = useRef<number | null>(null);
  const swipeStartY = useRef<number | null>(null);

  /* ─── ARIA live announcements (deduplicated) ─── */
  const { message: liveMessage, announce } = useAnnouncer({
    dedupWindow: 3000,
    debounceMs: 150,
  });

  // Announce section changes
  useEffect(() => {
    if (mobileSection === "none") {
      announce("العودة إلى النظرة العامة");
    } else {
      const label = sectionLabels[mobileSection] ?? mobileSection;
      announce(`تم فتح قسم ${label}`);
    }
  }, [mobileSection, announce]);

  // Announce when invoices finish loading (with count)
  const prevInvoicesLoading = useRef(
    detail.paginatedInvoicesLoading || detail.invoicesLoading,
  );
  useEffect(() => {
    const wasLoading = prevInvoicesLoading.current;
    const nowLoading =
      detail.paginatedInvoicesLoading || detail.invoicesLoading;
    prevInvoicesLoading.current = nowLoading;
    if (wasLoading && !nowLoading && mobileSection === "invoices") {
      const count =
        detail.paginatedInvoices?.data?.length ?? detail.invoices?.length ?? 0;
      const label = count === 0 ? "لا توجد فواتير" : `تم تحميل ${count} فاتورة`;
      announce(label);
    }
  }, [
    detail.paginatedInvoicesLoading,
    detail.invoicesLoading,
    detail.paginatedInvoices,
    detail.invoices,
    mobileSection,
    announce,
  ]);

  // Announce when payments finish loading (with count)
  const prevPaymentsLoading = useRef(
    detail.paginatedPaymentsLoading || detail.paymentsLoading,
  );
  useEffect(() => {
    const wasLoading = prevPaymentsLoading.current;
    const nowLoading =
      detail.paginatedPaymentsLoading || detail.paymentsLoading;
    prevPaymentsLoading.current = nowLoading;
    if (wasLoading && !nowLoading && mobileSection === "payments") {
      const count =
        detail.paginatedPayments?.data?.length ?? detail.payments?.length ?? 0;
      const label =
        count === 0 ? "لا توجد مدفوعات" : `تم تحميل ${count} عملية دفع`;
      announce(label);
    }
  }, [
    detail.paginatedPaymentsLoading,
    detail.paymentsLoading,
    detail.paginatedPayments,
    detail.payments,
    mobileSection,
    announce,
  ]);

  // Section badges (overdue invoices, upcoming reminders, aging 60+, communications, sales)
  const sectionBadges = useMemo(() => {
    const now = Date.now();
    const DAY = 86400000;
    const overdueInvoices = detail.invoices.filter((inv) => {
      if (inv.payment_status === "paid") return false;
      const due = inv.due_date
        ? new Date(inv.due_date).getTime()
        : new Date(inv.created_at).getTime();
      return due < now;
    }).length;
    const aging60Plus = detail.invoices.filter((inv) => {
      if (inv.payment_status === "paid") return false;
      const due = inv.due_date
        ? new Date(inv.due_date).getTime()
        : new Date(inv.created_at).getTime();
      return now - due > 60 * DAY;
    }).length;
    const stale = (detail.quotations || []).filter(
      (q: { status?: string | null; created_at?: string | null }) => {
        const isPending =
          !q.status || ["draft", "sent", "pending"].includes(q.status);
        const created = q.created_at ? new Date(q.created_at).getTime() : now;
        return isPending && created < now - 7 * DAY;
      },
    ).length;
    const lastComm = customer.last_communication_at
      ? new Date(customer.last_communication_at).getTime()
      : null;
    const commStale = lastComm != null && now - lastComm > 30 * DAY ? 1 : 0;
    return {
      invoices: overdueInvoices,
      reminders: upcomingReminders,
      aging: aging60Plus,
      sales: stale,
      communications: commStale,
    } as Partial<Record<MobileSectionId, number>>;
  }, [
    detail.invoices,
    detail.quotations,
    upcomingReminders,
    customer.last_communication_at,
  ]);

  // Measure the actual MobileDetailHeader height for accurate sticky trigger
  useEffect(() => {
    const el = heroRef.current;
    if (!el) return;
    const headerEl = document.querySelector<HTMLElement>(
      "[data-mobile-detail-header]",
    );
    const offset = headerEl?.getBoundingClientRect().height ?? 56;
    const observer = new IntersectionObserver(
      ([entry]) => setShowCompressed(!entry.isIntersecting),
      { threshold: 0, rootMargin: `-${Math.round(offset)}px 0px 0px 0px` },
    );
    observer.observe(el);
    return () => observer.disconnect();
  }, []);

  // Save/restore scroll position per section
  const scrollKey = `customer-scroll-${customerId}-${mobileSection}`;
  useEffect(() => {
    if (mobileSection === "none") return;
    try {
      const saved = sessionStorage.getItem(scrollKey);
      if (saved) {
        requestAnimationFrame(() =>
          window.scrollTo({ top: parseInt(saved, 10), behavior: "auto" }),
        );
      }
    } catch {
      /* ignore */
    }
    const onScroll = () => {
      try {
        sessionStorage.setItem(scrollKey, String(window.scrollY));
      } catch {
        /* ignore */
      }
    };
    window.addEventListener("scroll", onScroll, { passive: true });
    return () => window.removeEventListener("scroll", onScroll);
  }, [scrollKey, mobileSection]);

  const selectSection = (s: MobileSectionId) => {
    setMobileSection(s);
    if (s !== "none") {
      // Only scroll-into-view if no saved position exists for this section
      try {
        const saved = sessionStorage.getItem(
          `customer-scroll-${customerId}-${s}`,
        );
        if (!saved) {
          requestAnimationFrame(() =>
            sectionRef.current?.scrollIntoView({
              behavior: "smooth",
              block: "start",
            }),
          );
        }
      } catch {
        requestAnimationFrame(() =>
          sectionRef.current?.scrollIntoView({
            behavior: "smooth",
            block: "start",
          }),
        );
      }
    }
  };

  // Swipe between sections — primary strip only (تجنّب الالتفاف عبر أقسام مخفية في "المزيد")
  const primaryOrderedSections = useMemo<MobileSectionId[]>(
    () => [...PRIMARY_STRIP_IDS] as MobileSectionId[],
    [],
  );
  const navigateBySwipe = (dir: 1 | -1) => {
    if (mobileSection === "none") return;
    const idx = primaryOrderedSections.indexOf(mobileSection);
    if (idx === -1) return; // قسم ثانوي — لا تدوير
    const nextIdx =
      (idx + dir + primaryOrderedSections.length) %
      primaryOrderedSections.length;
    haptics.light();
    selectSection(primaryOrderedSections[nextIdx]);
  };
  const onTouchStart = (e: React.TouchEvent) => {
    // استثناء العناصر القابلة للتمرير الأفقي/الجداول/الرسوم
    const target = e.target as HTMLElement | null;
    if (
      target?.closest(
        '[data-h-scroll], [data-no-swipe], table, .recharts-wrapper, [role="dialog"], input, textarea, select',
      )
    ) {
      swipeStartX.current = null;
      swipeStartY.current = null;
      return;
    }
    swipeStartX.current = e.touches[0].clientX;
    swipeStartY.current = e.touches[0].clientY;
  };
  const onTouchEnd = (e: React.TouchEvent) => {
    if (swipeStartX.current == null || swipeStartY.current == null) return;
    const dx = e.changedTouches[0].clientX - swipeStartX.current;
    const dy = e.changedTouches[0].clientY - swipeStartY.current;
    swipeStartX.current = null;
    swipeStartY.current = null;
    if (Math.abs(dx) < 60 || Math.abs(dy) > Math.abs(dx)) return;
    // RTL: swipe LEFT (dx<0) → next section
    navigateBySwipe(dx < 0 ? 1 : -1);
  };

  // Dynamic suggestion inputs
  const creditOverflow =
    (detail.creditLimit ?? 0) > 0
      ? Math.max(0, (detail.currentBalance ?? 0) - (detail.creditLimit ?? 0))
      : 0;
  const daysSinceContact = customer.last_communication_at
    ? Math.floor(
        (Date.now() - new Date(customer.last_communication_at).getTime()) /
          86400000,
      )
    : null;
  const staleQuotations = useMemo(() => {
    const cutoff = Date.now() - 7 * 86400000;
    return (detail.quotations || []).filter(
      (q: { status?: string | null; created_at?: string | null }) => {
        const isPending =
          !q.status || ["draft", "sent", "pending"].includes(q.status);
        const created = q.created_at
          ? new Date(q.created_at).getTime()
          : Date.now();
        return isPending && created < cutoff;
      },
    ).length;
  }, [detail.quotations]);

  // Sections shown inside the "More" sheet
  const sheetItems = useMemo(
    () =>
      SECONDARY_STRIP_IDS.map((id) => {
        const meta = STRIP_META.find((m) => m.id === id)!;
        return {
          id: id as MobileSectionId,
          label: meta.label,
          icon: meta.icon,
          badge: sectionBadges[id as MobileSectionId] ?? 0,
        };
      }),
    [sectionBadges],
  );
  const isSecondaryActive = (SECONDARY_STRIP_IDS as readonly string[]).includes(
    mobileSection,
  );

  return (
    <div
      className="space-y-3"
      onTouchStart={onTouchStart}
      onTouchEnd={onTouchEnd}
    >
      <LiveRegion message={liveMessage} />
      <div ref={heroRef}>
        <CustomerMobileProfile
          customer={customer}
          customerId={customerId}
          onEdit={onEdit}
          onNewInvoice={onNewInvoice}
          onStatement={() => selectSection("statement")}
          onWhatsApp={onWhatsApp}
          onImageUpdate={onImageUpdate}
          currentBalance={detail.currentBalance}
          balanceIsDebit={detail.balanceIsDebit}
          creditLimit={detail.creditLimit}
          creditUsagePercent={detail.creditUsagePercent}
          totalOutstanding={detail.totalOutstanding}
          paymentRatio={detail.paymentRatio}
          totalPurchases={detail.totalPurchases}
          invoices={detail.invoices}
          payments={detail.payments}
          onNewPayment={onNewPayment}
          onNewQuotation={onNewQuotation}
          onNewOrder={onNewOrder}
          onNewCreditNote={onNewCreditNote}
          onToggleActive={onToggleActive}
          onChangeVip={onChangeVip}
          overdueCount={sectionBadges.invoices ?? 0}
          onOpenReminders={() => selectSection("reminders")}
        />
      </div>

      {/* تنبيهات/شارة صحة/ملاحظة مثبّتة — تحت بطاقة الملف مباشرةً على الموبيل */}
      {belowProfileSlot}

      <div
        className={cn(
          "sticky top-0 z-30 -mx-3 px-3 bg-background/80 backdrop-blur-sm pb-1 transition-shadow",
          showCompressed && "shadow-[0_1px_0_0_hsl(var(--border))]",
        )}
      >
        {/* تبديل ناعم بين الهيدر المضغوط وشريط الأقسام */}
        <div className="relative">
          <div
            className={cn(
              "transition-all duration-200",
              showCompressed
                ? "opacity-100"
                : "opacity-0 pointer-events-none absolute inset-0",
            )}
          >
            <CustomerCompressedHeader
              customer={customer}
              currentBalance={detail.currentBalance}
              balanceIsDebit={detail.balanceIsDebit}
              onNewInvoice={onNewInvoice}
              onMoreActions={onEdit}
              sectionLabel={
                mobileSection !== "none"
                  ? sectionLabels[mobileSection]
                  : undefined
              }
              onPrevSection={
                mobileSection !== "none" ? () => navigateBySwipe(-1) : undefined
              }
              onNextSection={
                mobileSection !== "none" ? () => navigateBySwipe(1) : undefined
              }
              onPrevCustomer={undefined}
              onNextCustomer={undefined}
              hasPrevCustomer={false}
              hasNextCustomer={false}
            />
          </div>
          <div
            className={cn(
              "transition-all duration-200",
              !showCompressed
                ? "opacity-100"
                : "opacity-0 pointer-events-none absolute inset-0",
            )}
          >
            <CustomerIconStrip
              activeSection={mobileSection}
              onSectionChange={selectSection}
              badges={sectionBadges}
              extraSlot={
                <CustomerSectionsSheet
                  items={sheetItems}
                  activeSection={mobileSection}
                  onPick={selectSection}
                  isAnyActive={isSecondaryActive}
                />
              }
            />
          </div>
        </div>
      </div>

      <div ref={sectionRef} className="animate-fade-in">
        {mobileSection === "none" ? (
          <CustomerQuickSuggestions
            customerId={customerId}
            overdueCount={sectionBadges.invoices ?? 0}
            upcomingReminders={upcomingReminders}
            creditOverflow={creditOverflow}
            daysSinceContact={daysSinceContact}
            staleQuotations={staleQuotations}
            hasPhone={!!customer.phone}
            isActive={customer.is_active !== false}
            onPick={(id) => selectSection(id as MobileSectionId)}
            onWhatsApp={onWhatsApp}
          />
        ) : null}
        {mobileSection !== "none" && (
          <>
            <CustomerSwipeHint signal={mobileSection} />
            <SectionHeader
              sectionId={mobileSection}
              onBack={() => selectSection("none")}
            />
            <Suspense
              fallback={
                [
                  "invoices",
                  "payments",
                  "reminders",
                  "sales",
                  "credit-notes",
                ].includes(mobileSection) ? (
                  <MobileListSkeleton
                    rows={mobileSection === "reminders" ? 3 : 5}
                  />
                ) : (
                  <TabSkeleton />
                )
              }
            >
              {mobileSection === "invoices" &&
                (!detail.paginatedInvoices &&
                detail.invoices.length === 0 &&
                (detail.paginatedInvoicesLoading || detail.invoicesLoading) ? (
                  <MobileListSkeleton rows={5} ariaLabel="جارٍ تحميل الفواتير" />
                ) : (
                  <div className="space-y-4">
                    <CustomerTabInvoices
                      invoices={detail.invoices}
                      customerId={customerId}
                      totalPaymentsFromLedger={detail.totalPayments}
                      onQuickPay={onQuickPay}
                      creditNotes={detail.creditNotes}
                      currentBalance={detail.currentBalance}
                      paginatedData={detail.paginatedInvoices}
                      currentPage={detail.invoicePage}
                      pageSize={detail.invoicePageSize}
                      onPageChange={detail.goToInvoicePage}
                    />
                    <CustomerTabCreditNotes creditNotes={detail.creditNotes} />
                  </div>
                ))}
              {mobileSection === "payments" &&
                (!detail.paginatedPayments &&
                detail.payments.length === 0 &&
                (detail.paginatedPaymentsLoading || detail.paymentsLoading) ? (
                  <MobileListSkeleton
                    rows={5}
                    ariaLabel="جارٍ تحميل المدفوعات"
                  />
                ) : (
                  <CustomerTabPayments
                    payments={detail.payments}
                    customerId={customerId}
                    paginatedData={detail.paginatedPayments}
                    currentPage={detail.paymentPage}
                    pageSize={detail.paymentPageSize}
                    onPageChange={detail.goToPaymentPage}
                  />
                ))}
              {mobileSection === "info" && (
                <CustomerTabBasicInfo
                  customer={customer}
                  addresses={detail.addresses}
                  onAddAddress={() => {
                    setSelectedAddress(null);
                    setAddressDialogOpen(true);
                  }}
                  onEditAddress={(a) => {
                    setSelectedAddress(a);
                    setAddressDialogOpen(true);
                  }}
                  onDeleteAddress={(addrId) =>
                    detail.deleteAddressMutation.mutate(addrId)
                  }
                  onWhatsApp={onWhatsApp}
                />
              )}
              {mobileSection === "notes" && (
                <CustomerTabNotes customerId={customerId} />
              )}
              {mobileSection === "analytics" && (
                <div className="space-y-4">
                  <CustomerFinancialSummary
                    totalPurchases={detail.totalPurchases}
                    totalPayments={detail.totalPayments}
                    currentBalance={detail.currentBalance}
                    creditLimit={detail.creditLimit}
                    discountPercentage={Number(
                      customer.discount_percentage || 0,
                    )}
                    paymentTermsDays={Number(customer.payment_terms_days || 0)}
                    invoiceCount={detail.invoiceCount}
                    totalOutstanding={detail.totalOutstanding}
                    paymentRatio={detail.paymentRatio}
                    avgInvoiceValue={detail.avgInvoiceValue}
                    dso={detail.dso}
                    clv={detail.clv}
                  />
                  <LazyOnVisible
                    minHeight={280}
                    placeholder={<ChartSkeleton variant="bars" height={240} />}
                  >
                    <CustomerPurchaseChart
                      monthlyData={detail.chartData?.monthly_data}
                    />
                  </LazyOnVisible>
                  <LazyOnVisible
                    minHeight={300}
                    placeholder={<ChartSkeleton variant="donut" height={260} />}
                  >
                    <AgingDonutChart customerId={customerId} />
                  </LazyOnVisible>
                  <LazyOnVisible
                    minHeight={280}
                    placeholder={<ChartSkeleton variant="line" height={240} />}
                  >
                    <CashFlowLineChart
                      monthlyData={detail.chartData?.monthly_data}
                    />
                  </LazyOnVisible>
                  <LazyOnVisible
                    minHeight={280}
                    placeholder={<ChartSkeleton variant="bars" height={240} />}
                  >
                    <TopProductsChart
                      topProducts={detail.chartData?.top_products}
                    />
                  </LazyOnVisible>
                </div>
              )}
              {mobileSection === "sales" && (
                <div className="space-y-4">
                  <CustomerTabQuotations quotations={detail.quotations} />
                  <CustomerTabOrders salesOrders={detail.salesOrders} />
                </div>
              )}
              {mobileSection === "statement" && (
                <StatementOfAccount
                  customerName={customer.name}
                  customerId={customerId}
                />
              )}
              {mobileSection === "aging" && (
                <CustomerAgingReport customerId={customerId} />
              )}
              {mobileSection === "reminders" && (
                <CustomerReminderSection customerId={customerId} />
              )}
              {mobileSection === "communications" && (
                <CommunicationLogTab customerId={customerId} />
              )}
              {mobileSection === "attachments" && (
                <CustomerTabAttachments customerId={customerId} />
              )}
            </Suspense>
          </>
        )}
      </div>
    </div>
  );
}

const CustomerDetailsPage = () => {
  const { id } = useParams<{ id: string }>();
  const navigate = useNavigate();
  const { toast } = useToast();
  const queryClient = useQueryClient();
  const [searchParams, setSearchParams] = useSearchParams();

  const isMobile = useIsMobile();
  const [editDialogOpen, setEditDialogOpen] = useState(false);
  const [addressDialogOpen, setAddressDialogOpen] = useState(false);
  const [selectedAddress, setSelectedAddress] =
    useState<CustomerAddress | null>(null);
  const [creditNoteDialogOpen, setCreditNoteDialogOpen] = useState(false);
  const [returnInvoiceId, setReturnInvoiceId] = useState<string | undefined>();
  const [payDialog, setPayDialog] = useState<{
    open: boolean;
    invoiceId?: string;
  }>({ open: false });
  const [invoiceDialog, setInvoiceDialog] = useState<{
    open: boolean;
    invoice: Database["public"]["Tables"]["invoices"]["Row"] | null;
  }>({ open: false, invoice: null });
  const [printInvoiceId, setPrintInvoiceId] = useState<string | null>(null);
  const { data: upcomingReminders = 0 } = useUpcomingReminders(id);

  // ── Cross-device URL ↔ tab/section mapping ───────────────────────────
  // Single source of truth: `tab` (desktop value). `section` mirrors it for mobile.
  const tabToSection = (tab: string): MobileSectionId => {
    const map: Record<string, MobileSectionId> = {
      "basic-info": "info",
      notes: "notes",
      attachments: "attachments",
      reminders: "reminders",
      invoices: "invoices",
      "credit-notes": "invoices",
      quotations: "sales",
      orders: "sales",
      payments: "payments",
      financial: "analytics",
      statement: "statement",
      aging: "aging",
      analytics: "analytics",
      communications: "communications",
      activity: "none",
    };
    return map[tab] ?? "none";
  };
  const sectionToTab = (s: MobileSectionId): string | null => {
    const map: Partial<Record<MobileSectionId, string>> = {
      info: "basic-info",
      notes: "notes",
      attachments: "attachments",
      reminders: "reminders",
      invoices: "invoices",
      payments: "payments",
      sales: "orders",
      analytics: "analytics",
      statement: "statement",
      aging: "aging",
      communications: "communications",
    };
    return map[s] ?? null;
  };

  const urlTab = searchParams.get("tab");
  const urlSection = searchParams.get("section") as MobileSectionId | null;
  const lastVisited = useLastVisitedSection(id);
  const initialSection: MobileSectionId =
    urlSection ||
    (urlTab ? tabToSection(urlTab) : null) ||
    (isMobile ? (lastVisited.read() ?? "none") : "none");
  const [mobileSection, setMobileSectionState] =
    useState<MobileSectionId>(initialSection);

  const detail = useCustomerDetail(id);
  const { prevId, nextId, goNext, goPrev } = useCustomerNavigation(id);

  // Per-customer SEO: dynamic title/description and og:image generated
  // from the customer's name and current balance.
  const seoCustomer = detail.customer;
  const seoBalance = detail.currentBalance ?? 0;
  useSeo(
    seoCustomer
      ? {
          title: `العميل ${seoCustomer.name} - نظرة`,
          description: `ملف العميل ${seoCustomer.name}${
            seoBalance
              ? ` — الرصيد الحالي ${formatEGP(Number(seoBalance))}`
              : ""
          }.`,
          image: buildOgImageUrl({
            title: seoCustomer.name,
            subtitle: "ملف العميل",
            meta: seoBalance
              ? `الرصيد: ${formatEGP(Number(seoBalance))}`
              : undefined,
            variant: "customer",
          }),
          noindex: true,
        }
      : undefined,
  );

  // Sync URL tab → desktop active tab
  useEffect(() => {
    if (urlTab && !isMobile) detail.setActiveTab(urlTab);
  }, [urlTab, isMobile, detail]);

  // Sync URL section → mobile section (back/forward navigation)
  useEffect(() => {
    if (urlSection && urlSection !== mobileSection)
      setMobileSectionState(urlSection);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [urlSection]);

  const writeParams = (
    tab: string | null,
    section: MobileSectionId | null,
    opts?: { replace?: boolean },
  ) => {
    const next = new URLSearchParams(searchParams);
    if (tab) next.set("tab", tab);
    else next.delete("tab");
    if (section && section !== "none") next.set("section", section);
    else next.delete("section");
    // افتراضياً: ادفع للسجل لكي يعمل زر "العودة" بين الأقسام
    setSearchParams(next, { replace: opts?.replace ?? false });
  };

  const handleTabChange = (tab: string) => {
    detail.setActiveTab(tab);
    writeParams(tab, tabToSection(tab));
  };

  const setMobileSection = (s: MobileSectionId) => {
    setMobileSectionState(s);
    writeParams(sectionToTab(s), s);
    lastVisited.write(s);
  };

  const updateFieldMutation = useMutation({
    mutationFn: async (updates: Record<string, unknown>) => {
      const hasPermission = await verifyPermissionOnServer("customers", "edit");
      if (!hasPermission) throw new Error("ليس لديك صلاحية تعديل العملاء");
      return customerRepository.update(id!, updates);
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ["customer", id] });
    },
    onError: (err) => {
      toast({
        title: err instanceof Error ? err.message : "حدث خطأ أثناء التحديث",
        variant: "destructive",
      });
    },
  });

  const handleToggleActive = () => {
    if (!detail.customer) return;
    updateFieldMutation.mutate({ is_active: !detail.customer.is_active });
  };
  const handleChangeVip = (level: string) => {
    updateFieldMutation.mutate({ vip_level: level });
  };
  const handleWhatsApp = () => {
    const phone = detail.customer?.phone?.replace(/\D/g, "");
    if (!phone) {
      toast({
        title: "لا يوجد رقم هاتف",
        description: "أضف رقم هاتف للعميل أولاً",
        variant: "destructive",
      });
      return;
    }
    window.open(`https://wa.me/${phone}`, "_blank");
  };

  if (detail.isLoading)
    return <DetailPageSkeleton variant="customer" tabCount={6} />;
  if (!detail.customer) {
    return (
      <div className="text-center py-12">
        <p className="text-muted-foreground">العميل غير موجود</p>
        <Button variant="link" onClick={() => navigate("/customers")}>
          العودة للعملاء
        </Button>
      </div>
    );
  }

  const customer = detail.customer;

  const refreshProfile = () => {
    for (const k of [
      "customer",
      "customer-invoices",
      "customer-invoices-paginated",
      "customer-payments",
      "customer-payments-paginated",
      "customer-financial-summary",
      "customer-credit-notes",
      "customer-activities",
      "customer-chart-data",
    ]) {
      queryClient.invalidateQueries({ queryKey: [k, id] });
    }
  };

  const handleQuickPay = (invoiceId: string) => {
    navigate("/payments", {
      state: { prefillCustomerId: id, prefillInvoiceId: invoiceId },
    });
  };

  return (
    <PageWrapper title={customer.name}>
      <div className="space-y-6">
        <MobileDetailHeader title={customer.name} backTo="/customers" />

        {isMobile ? (
          <MobileCustomerView
            customer={customer}
            customerId={id!}
            detail={detail}
            mobileSection={mobileSection}
            setMobileSection={setMobileSection}
            onEdit={() => setEditDialogOpen(true)}
            onNewInvoice={() =>
              navigate("/invoices", { state: { prefillCustomerId: id } })
            }
            onNewPayment={() =>
              navigate("/payments", { state: { prefillCustomerId: id } })
            }
            onNewQuotation={() =>
              navigate("/quotations", { state: { prefillCustomerId: id } })
            }
            onNewOrder={() =>
              navigate("/sales-orders", { state: { prefillCustomerId: id } })
            }
            onNewCreditNote={() => setCreditNoteDialogOpen(true)}
            upcomingReminders={upcomingReminders}
            onWhatsApp={handleWhatsApp}
            onImageUpdate={(url) => detail.updateImageMutation.mutate(url)}
            onToggleActive={handleToggleActive}
            onChangeVip={handleChangeVip}
            onQuickPay={handleQuickPay}
            setSelectedAddress={setSelectedAddress}
            setAddressDialogOpen={setAddressDialogOpen}
            navProps={{
              hasPrev: !!prevId,
              hasNext: !!nextId,
              onPrev: goPrev,
              onNext: goNext,
            }}
            belowProfileSlot={
              <div className="space-y-3">
                <div className="flex items-center gap-2 flex-wrap">
                  <CustomerSmartAlerts
                    currentBalance={detail.currentBalance}
                    creditLimit={detail.creditLimit}
                    invoices={detail.invoices}
                    lastPurchaseDate={detail.lastPurchaseDate}
                    lastCommunicationAt={customer.last_communication_at}
                    onEditCreditLimit={() => setEditDialogOpen(true)}
                    onSendReminder={() => setMobileSection("reminders")}
                    onNewInvoice={() =>
                      navigate("/invoices", {
                        state: { prefillCustomerId: id },
                      })
                    }
                    onContact={handleWhatsApp}
                    persistKey={id}
                  />
                  <CustomerHealthBadge customerId={id!} />
                </div>
                <CustomerPinnedNote
                  customerId={id!}
                  onViewAllNotes={() => setMobileSection("notes")}
                />
              </div>
            }
          />
        ) : (
          <CustomerProfileDesktop
            customer={customer}
            customerId={id!}
            detail={detail}
            tab={detail.activeTab}
            onTabChange={handleTabChange}
            onEdit={() => setEditDialogOpen(true)}
            onPay={(invoiceId) => setPayDialog({ open: true, invoiceId })}
            onNewInvoice={() => setInvoiceDialog({ open: true, invoice: null })}
            onWhatsApp={handleWhatsApp}
            onPrintInvoice={setPrintInvoiceId}
            onEditInvoice={(inv) =>
              setInvoiceDialog({ open: true, invoice: inv })
            }
            onReturn={(invoiceId) => {
              setReturnInvoiceId(invoiceId);
              setCreditNoteDialogOpen(true);
            }}
          />
        )}

        <CustomerFormDialog
          open={editDialogOpen}
          onOpenChange={setEditDialogOpen}
          customer={customer}
        />
        <CustomerAddressDialog
          open={addressDialogOpen}
          onOpenChange={setAddressDialogOpen}
          customerId={id!}
          address={selectedAddress}
        />
        <CreditNoteFormDialog
          open={creditNoteDialogOpen}
          onOpenChange={(v) => {
            setCreditNoteDialogOpen(v);
            if (!v) setReturnInvoiceId(undefined);
          }}
          prefillCustomerId={id}
          prefillInvoiceId={returnInvoiceId}
          onSuccess={() => {
            setCreditNoteDialogOpen(false);
            refreshProfile();
            queryClient.invalidateQueries({
              queryKey: ["customer-credit-notes", id],
            });
            queryClient.invalidateQueries({
              queryKey: ["customer-financial-summary", id],
            });
            toast({ title: "تم إنشاء إشعار الإرجاع بنجاح" });
          }}
        />

        {!isMobile && (
          <>
            <PaymentFormDialog
              open={payDialog.open}
              prefillCustomerId={id}
              prefillInvoiceId={payDialog.invoiceId}
              onOpenChange={(v) => {
                setPayDialog((s) => ({ ...s, open: v }));
                if (!v) refreshProfile();
              }}
            />
            <InvoiceFormDialog
              open={invoiceDialog.open}
              invoice={invoiceDialog.invoice}
              prefillCustomerId={id}
              onOpenChange={(v) => {
                setInvoiceDialog((s) => ({ ...s, open: v }));
                if (!v) refreshProfile();
              }}
            />
            {printInvoiceId && (
              <InvoicePrintView
                invoiceId={printInvoiceId}
                open
                onOpenChange={(v) => {
                  if (!v) setPrintInvoiceId(null);
                }}
              />
            )}
          </>
        )}

        {/* Pull-to-refresh على الموبايل */}
        {isMobile && (
          <WindowPullToRefresh
            onRefresh={async () => {
              await Promise.all([
                queryClient.invalidateQueries({ queryKey: ["customer", id] }),
                queryClient.invalidateQueries({
                  queryKey: ["customer-invoices", id],
                }),
                queryClient.invalidateQueries({
                  queryKey: ["customer-payments", id],
                }),
                queryClient.invalidateQueries({
                  queryKey: ["customer-financial-summary", id],
                }),
                queryClient.invalidateQueries({
                  queryKey: ["customer-credit-notes", id],
                }),
              ]);
            }}
          />
        )}
      </div>
    </PageWrapper>
  );
};

import { CustomerErrorBoundary } from "@/components/customers/details/CustomerErrorBoundary";

function CustomerDetailsPageWrapped() {
  return (
    <CustomerErrorBoundary>
      <CustomerDetailsPage />
    </CustomerErrorBoundary>
  );
}

export default CustomerDetailsPageWrapped;
