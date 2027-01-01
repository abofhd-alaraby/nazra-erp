import { CURRENCY_SUFFIX, formatDate, formatNumber } from "@/lib/format";
import React, { memo, useState, useCallback, useRef } from "react";
import {
  Phone,
  MapPin,
  Eye,
  FileText,
  CreditCard,
  ChevronDown,
  Crown,
  Calendar,
  Bell,
  ArrowDownCircle,
  ArrowUpCircle,
  MinusCircle,
  MessageSquare,
  MoreVertical,
} from "@/ui/icons";
import { Card } from "@/components/ui/card";
import { Button } from "@/components/ui/button";
import CustomerAvatar from "@/components/customers/shared/CustomerAvatar";
import { HighlightText } from "@/components/shared/HighlightText";
import { cn } from "@/lib/utils";
import {
  vipLabels,
  typeLabels,
  getBalanceColor,
} from "@/lib/customerConstants";
import type { Customer } from "@/lib/customerConstants";
import { useLongPress } from "@/hooks/useLongPress";
import { useCustomerSwipeActions } from "@/hooks/customers/useCustomerSwipeActions";
import { useIsMobile } from "@/hooks/use-mobile";
import { haptics } from "@/lib/haptics";
import { regions } from "@/lib/uiCopy";
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu";

interface CustomerListCardProps {
  customer: Customer;
  onNavigate: (id: string) => void;
  onEdit?: (customer: Customer) => void;
  onDelete?: (id: string) => void;
  onNewInvoice?: (id: string) => void;
  onNewPayment?: (id: string) => void;
  animationDelay?: number;
  isSelected?: boolean;
  onSelect?: (id: string) => void;
  selectionMode?: boolean;
  alertCount?: number;
  hasErrorAlert?: boolean;
  /** Visual-only highlight of the active search term (no query semantics). */
  searchQuery?: string;
}

const vipBorderAccent: Record<string, string> = {
  regular: "border-s-border",
  silver: "border-s-muted-foreground/40",
  gold: "border-s-warning",
  platinum: "border-s-primary",
};

const vipPillStyle: Record<string, string> = {
  silver: "bg-muted text-muted-foreground",
  gold: "bg-warning/15 text-warning-text",
  platinum: "bg-primary/15 text-primary-text",
};

const CustomerListCardInner = ({
  customer,
  onNavigate,
  onEdit,
  onDelete,
  onNewInvoice,
  onNewPayment,
  animationDelay = 0,
  isSelected,
  onSelect,
  selectionMode,
  alertCount,
  hasErrorAlert,
  searchQuery,
}: CustomerListCardProps) => {
  const [expanded, setExpanded] = useState(false);
  const [menuOpen, setMenuOpen] = useState(false);
  const menuTriggerRef = useRef<HTMLButtonElement>(null);
  const reactId = React.useId();
  const expandedPanelId = `customer-card-${reactId}-panel`;
  const menuContentId = `customer-card-${reactId}-menu`;

  const balance = Number(customer.current_balance || 0);
  const totalPurchases = Number(customer.total_purchases_cached || 0);
  const invoiceCount = Number(customer.invoice_count_cached || 0);
  const isActive = customer.is_active !== false;
  const balanceColor = getBalanceColor(balance);

  const handleToggle = useCallback(() => {
    if (selectionMode) {
      onSelect?.(customer.id);
      return;
    }
    setExpanded((prev) => !prev);
  }, [selectionMode, onSelect, customer.id]);

  const { isPressed: _isPressed, ...longPressHandlers } = useLongPress({
    onLongPress: () => {
      // Long press always toggles selection (enters selection mode if onSelect provided),
      // otherwise falls back to opening the contextual menu.
      if (onSelect) {
        haptics.medium();
        onSelect(customer.id);
      } else {
        setMenuOpen(true);
      }
    },
    onPress: handleToggle,
    delay: 500,
  });

  const isMobile = useIsMobile();
  const swipeEnabled = isMobile && !selectionMode && !expanded;
  const hasContact = !!customer.phone;

  const triggerNewInvoice = useCallback(
    () => onNewInvoice?.(customer.id),
    [onNewInvoice, customer.id],
  );
  const triggerNewPayment = useCallback(
    () => onNewPayment?.(customer.id),
    [onNewPayment, customer.id],
  );
  const triggerCall = useCallback(() => {
    if (customer.phone) window.location.href = `tel:${customer.phone}`;
  }, [customer.phone]);
  const swipe = useCustomerSwipeActions({
    enabled: swipeEnabled,
    onSwipeLeftRevealed: () => {
      if (onNewInvoice) triggerNewInvoice();
      else if (onNewPayment) triggerNewPayment();
    },
    onSwipeRightRevealed: () => {
      if (hasContact) triggerCall();
    },
  });

  const isSwiping = Math.abs(swipe.offset) > 6;
  const showPrimary = isSwiping && swipe.offset < 0;
  const showContact = isSwiping && swipe.offset > 0;

  const handleKeyDown = useCallback(
    (e: React.KeyboardEvent) => {
      if (e.key === "Enter" || e.key === " ") {
        e.preventDefault();
        handleToggle();
      } else if (e.key === "ArrowLeft" || e.key === "ArrowRight") {
        // Keyboard equivalents of swipe gestures (RTL-aware)
        const isRTL = document.documentElement.dir === "rtl";
        const wantsPrimary = isRTL
          ? e.key === "ArrowRight"
          : e.key === "ArrowLeft";
        if (wantsPrimary) {
          if (onNewInvoice) {
            e.preventDefault();
            triggerNewInvoice();
          } else if (onNewPayment) {
            e.preventDefault();
            triggerNewPayment();
          }
        } else if (hasContact) {
          e.preventDefault();
          triggerCall();
        }
      } else if (e.key === "ContextMenu" || (e.shiftKey && e.key === "F10")) {
        e.preventDefault();
        setMenuOpen(true);
      }
    },
    [
      handleToggle,
      onNewInvoice,
      onNewPayment,
      triggerNewInvoice,
      triggerNewPayment,
      hasContact,
      triggerCall,
    ],
  );

  const ariaLabel = `${customer.name}، ${typeLabels[customer.customer_type] || ""}${customer.vip_level !== "regular" ? "، " + (vipLabels[customer.vip_level] || "") : ""}، الرصيد ${formatNumber(Math.abs(balance))} جنيه ${balance > 0 ? "مدين" : balance < 0 ? "دائن" : "مسوّى"}${alertCount && alertCount > 0 ? `، ${alertCount} تنبيه` : ""}`;

  return (
    <div
      className="relative overflow-hidden rounded-lg"
      {...swipe.handlers}
      role="article"
      aria-label={ariaLabel}
    >
      {/* Action layer — primary (revealed on swipe toward inline-end visually) */}
      {swipeEnabled && (onNewInvoice || onNewPayment) && (
        <div
          className={cn(
            "absolute inset-y-0 end-0 flex items-center gap-1 pe-2 ps-3 pointer-events-none transition-opacity duration-150",
            showPrimary ? "opacity-100" : "opacity-0",
          )}
          aria-hidden={!showPrimary}
        >
          {onNewInvoice && (
            <div
              className={cn(
                "flex flex-col items-center justify-center rounded-lg bg-primary text-primary-foreground h-12 w-12 transition-transform",
                swipe.direction === "primary" ? "scale-105" : "scale-100",
              )}
            >
              <FileText className="h-4 w-4" />
              <span className="text-3xs mt-0.5">فاتورة</span>
            </div>
          )}
          {onNewPayment && (
            <div
              className={cn(
                "flex flex-col items-center justify-center rounded-lg bg-success text-success-foreground h-12 w-12 transition-transform",
                swipe.direction === "primary" ? "scale-105" : "scale-100",
              )}
            >
              <CreditCard className="h-4 w-4" />
              <span className="text-3xs mt-0.5">دفعة</span>
            </div>
          )}
        </div>
      )}
      {/* Action layer — contact (revealed on swipe toward inline-start visually) */}
      {swipeEnabled && hasContact && (
        <div
          className={cn(
            "absolute inset-y-0 start-0 flex items-center gap-1 ps-2 pe-3 pointer-events-none transition-opacity duration-150",
            showContact ? "opacity-100" : "opacity-0",
          )}
          aria-hidden={!showContact}
        >
          <div
            className={cn(
              "flex flex-col items-center justify-center rounded-lg bg-success text-success-foreground h-12 w-12 transition-transform",
              swipe.direction === "contact" ? "scale-105" : "scale-100",
            )}
          >
            <Phone className="h-4 w-4" />
            <span className="text-3xs mt-0.5">اتصال</span>
          </div>
          <div
            className={cn(
              "flex flex-col items-center justify-center rounded-lg bg-success/90 text-success-foreground h-12 w-12 transition-transform",
              swipe.direction === "contact" ? "scale-105" : "scale-100",
            )}
          >
            <MessageSquare className="h-4 w-4" />
            <span className="text-3xs mt-0.5">واتساب</span>
          </div>
        </div>
      )}

      <Card
        className={cn(
          "relative z-10 bg-card overflow-hidden border-s-[3px] transition-transform duration-200 motion-reduce:transition-none active:scale-[0.98] motion-reduce:active:scale-100 shadow-sm",
          vipBorderAccent[customer.vip_level] || vipBorderAccent.regular,
          !isActive && "opacity-60",
          isSelected && "ring-2 ring-primary bg-primary/5",
          hasErrorAlert && "bg-destructive/5",
        )}
        style={{
          animationDelay: `${animationDelay}ms`,
          transform:
            swipe.offset !== 0
              ? `translateX(${swipe.visualTranslateX}px)`
              : undefined,
          transition: swipe.offset === 0 ? "transform 200ms ease-out" : "none",
        }}
      >
        <DropdownMenu open={menuOpen} onOpenChange={setMenuOpen}>
          <DropdownMenuTrigger asChild>
            <Button
              ref={menuTriggerRef}
              type="button"
              variant="ghost"
              size="icon"
              id={`${menuContentId}-trigger`}
              aria-controls={menuOpen ? menuContentId : undefined}
              aria-expanded={menuOpen}
              aria-haspopup="menu"
              className="absolute end-1.5 top-1.5 z-20 h-11 w-11"
              aria-label={`إجراءات ${customer.name}`}
            >
              <MoreVertical className="h-4 w-4" />
            </Button>
          </DropdownMenuTrigger>
          <DropdownMenuContent
            id={menuContentId}
            align="start"
            className="min-w-[180px]"
          >
            <DropdownMenuItem onClick={() => onNavigate(customer.id)}>
              <Eye className="h-4 w-4 me-2" /> عرض التفاصيل
            </DropdownMenuItem>
            {onEdit && (
              <DropdownMenuItem onClick={() => onEdit(customer)}>
                <FileText className="h-4 w-4 me-2" /> تعديل
              </DropdownMenuItem>
            )}
            {onNewInvoice && (
              <DropdownMenuItem onClick={() => onNewInvoice(customer.id)}>
                <FileText className="h-4 w-4 me-2" /> فاتورة جديدة
              </DropdownMenuItem>
            )}
            {onNewPayment && (
              <DropdownMenuItem onClick={() => onNewPayment(customer.id)}>
                <CreditCard className="h-4 w-4 me-2" /> دفعة جديدة
              </DropdownMenuItem>
            )}
            {onDelete && (
              <DropdownMenuItem
                className="text-destructive-text"
                onClick={() => onDelete(customer.id)}
              >
                حذف
              </DropdownMenuItem>
            )}
          </DropdownMenuContent>
        </DropdownMenu>

        <div
          className="p-3.5 pe-12 cursor-pointer select-none focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary focus-visible:ring-offset-2 rounded-lg"
          {...longPressHandlers}
          role="button"
          tabIndex={0}
          aria-expanded={expanded}
          aria-controls={expandedPanelId}
          aria-haspopup="menu"
          aria-label={`${customer.name} — اضغط للتوسيع. أسهم اليمين/اليسار للإجراءات السريعة. Shift+F10 للقائمة.`}
          onKeyDown={handleKeyDown}
        >
          {/* Header row: Avatar + Name + Balance */}
          <div className="flex items-start gap-3">
            <CustomerAvatar
              name={customer.name}
              imageUrl={customer.image_url}
              customerType={customer.customer_type}
              size="sm"
              shape="rounded-square"
              vipBorder={customer.vip_level}
            />
            <div className="flex-1 min-w-0">
              <div className="flex items-start justify-between gap-2">
                <div className="min-w-0 flex-1">
                  <div className="flex items-center gap-1.5">
                    <h3 className="font-bold text-sm truncate">
                      <HighlightText text={customer.name} query={searchQuery} />
                    </h3>
                    <span
                      className={cn(
                        "shrink-0 rounded-full px-2 py-0.5 text-3xs font-medium",
                        isActive
                          ? "bg-success/10 text-success-text"
                          : "bg-muted text-muted-foreground",
                      )}
                    >
                      {isActive ? "نشط" : "غير نشط"}
                    </span>
                    {!hasErrorAlert && alertCount && alertCount > 0 && (
                      <span
                        className="inline-flex items-center gap-0.5 h-4 px-1.5 text-3xs font-bold rounded-full bg-destructive/15 text-destructive-text shrink-0"
                        title={`${alertCount} تنبيه نشط`}
                        aria-label={`${alertCount} تنبيه نشط`}
                      >
                        <Bell className="h-2.5 w-2.5" />
                        {alertCount}
                      </span>
                    )}
                  </div>
                  <div className="flex items-center gap-1.5 mt-1 flex-wrap">
                    <span className="text-2xs text-muted-foreground">
                      {typeLabels[customer.customer_type] ||
                        customer.customer_type}
                    </span>
                    {customer.vip_level !== "regular" && (
                      <span
                        className={cn(
                          "inline-flex items-center gap-0.5 text-3xs font-semibold px-2 py-0.5 rounded-full",
                          vipPillStyle[customer.vip_level],
                        )}
                      >
                        <Crown className="h-2.5 w-2.5" />
                        {vipLabels[customer.vip_level]}
                      </span>
                    )}
                  </div>
                </div>
                {/* Balance with semantic label */}
                <div className="text-start shrink-0">
                  <div className="flex items-center gap-1 justify-end">
                    {balance > 0 ? (
                      <ArrowUpCircle
                        className="h-3 w-3 text-destructive-text"
                        aria-hidden
                      />
                    ) : balance < 0 ? (
                      <ArrowDownCircle
                        className="h-3 w-3 text-success-text"
                        aria-hidden
                      />
                    ) : (
                      <MinusCircle
                        className="h-3 w-3 text-muted-foreground"
                        aria-hidden
                      />
                    )}
                    <p
                      className={cn(
                        "font-bold text-sm tabular-nums",
                        balanceColor,
                      )}
                    >
                      {formatNumber(Math.abs(balance))}
                    </p>
                  </div>
                  <p className="text-3xs text-muted-foreground">
                    {balance > 0 ? "مدين" : balance < 0 ? "دائن" : "مسوّى"} ·{" "}
                    {CURRENCY_SUFFIX}
                  </p>
                </div>
              </div>
              {/* Location & phone */}
              <div className="flex items-center gap-3 mt-1.5 text-2xs text-muted-foreground">
                {customer.governorate && (
                  <span className="flex items-center gap-1">
                    <MapPin className="h-3 w-3" />
                    {customer.governorate}
                  </span>
                )}
                {customer.phone && (
                  <span className="flex items-center gap-1" dir="ltr">
                    <Phone className="h-3 w-3" />
                    {customer.phone}
                  </span>
                )}
              </div>
            </div>
            <ChevronDown
              className={cn(
                "h-4 w-4 text-muted-foreground/50 transition-transform shrink-0 mt-1",
                expanded && "rotate-180",
              )}
            />
          </div>

          {/* Expanded content */}
          <div
            id={expandedPanelId}
            role="region"
            aria-label={`تفاصيل ${customer.name}`}
            aria-hidden={!expanded}
            className={cn(
              "overflow-hidden transition-all duration-300 ease-in-out motion-reduce:transition-none",
              expanded ? "max-h-[350px] opacity-100 mt-3" : "max-h-0 opacity-0",
            )}
          >
            <div className="border-t border-border/40 pt-3 animate-fade-in space-y-3">
              {/* KPIs */}
              <div className="grid grid-cols-2 gap-2">
                <div className="rounded-xl bg-gradient-to-br from-destructive/5 to-destructive/10 dark:from-destructive/10 dark:to-destructive/20 p-3 text-center">
                  <p
                    className={cn(
                      "text-base font-bold tabular-nums",
                      balanceColor,
                    )}
                  >
                    {formatNumber(balance)}
                  </p>
                  <p className="text-3xs text-muted-foreground mt-0.5">مستحق</p>
                </div>
                <div className="rounded-xl bg-gradient-to-br from-primary/5 to-primary/10 dark:from-primary/10 dark:to-primary/20 p-3 text-center">
                  <p className="text-base font-bold tabular-nums">
                    {formatNumber(totalPurchases)}
                  </p>
                  <p className="text-3xs text-muted-foreground mt-0.5">
                    مشتريات
                  </p>
                </div>
              </div>

              {/* Last activity */}
              {(customer.last_activity_at ||
                customer.last_transaction_date) && (
                <div className="flex items-center gap-2 text-2xs text-muted-foreground bg-muted/30 rounded-lg px-3 py-2">
                  <Calendar className="h-3 w-3 shrink-0" />
                  <span>
                    آخر نشاط:{" "}
                    {formatDate(
                      customer.last_activity_at ||
                        customer.last_transaction_date!,
                    )}
                  </span>
                  {invoiceCount > 0 && (
                    <span className="ms-auto flex items-center gap-1">
                      <FileText className="h-3 w-3" />
                      {invoiceCount} فاتورة
                    </span>
                  )}
                </div>
              )}

              {/* Quick actions — proper menu semantics */}
              <QuickActionsMenu
                customerId={customer.id}
                expanded={expanded}
                onNavigate={onNavigate}
                onNewInvoice={onNewInvoice}
                onNewPayment={onNewPayment}
              />
            </div>
          </div>
        </div>
      </Card>
    </div>
  );
};

interface QuickActionsMenuProps {
  customerId: string;
  expanded: boolean;
  onNavigate: (id: string) => void;
  onNewInvoice?: (id: string) => void;
  onNewPayment?: (id: string) => void;
}

function QuickActionsMenu({
  customerId,
  expanded,
  onNavigate,
  onNewInvoice,
  onNewPayment,
}: QuickActionsMenuProps) {
  const items = React.useMemo(() => {
    const list: Array<{
      id: string;
      label: string;
      icon: React.ElementType;
      variant: "default" | "outline";
      onSelect: () => void;
    }> = [
      {
        id: "view",
        label: "عرض التفاصيل",
        icon: Eye,
        variant: "default",
        onSelect: () => onNavigate(customerId),
      },
    ];
    if (onNewInvoice)
      list.push({
        id: "invoice",
        label: "فاتورة",
        icon: FileText,
        variant: "outline",
        onSelect: () => onNewInvoice(customerId),
      });
    if (onNewPayment)
      list.push({
        id: "payment",
        label: "دفعة",
        icon: CreditCard,
        variant: "outline",
        onSelect: () => onNewPayment(customerId),
      });
    return list;
  }, [customerId, onNavigate, onNewInvoice, onNewPayment]);

  const menuId = React.useId();
  const itemId = (id: string) => `${menuId}-${id}`;
  const [activeIdx, setActiveIdx] = React.useState(0);
  const itemRefs = React.useRef<Array<HTMLButtonElement | null>>([]);

  // Reset active item when collapsed/expanded or items change
  React.useEffect(() => {
    setActiveIdx(0);
  }, [expanded, items.length]);

  const focusItem = useCallback(
    (idx: number) => {
      const clamped = (idx + items.length) % items.length;
      setActiveIdx(clamped);
      itemRefs.current[clamped]?.focus();
    },
    [items.length],
  );

  const handleKey = (e: React.KeyboardEvent<HTMLDivElement>) => {
    const isRTL = document.documentElement.dir === "rtl";
    const next = isRTL ? "ArrowLeft" : "ArrowRight";
    const prev = isRTL ? "ArrowRight" : "ArrowLeft";
    if (e.key === next) {
      e.preventDefault();
      focusItem(activeIdx + 1);
    } else if (e.key === prev) {
      e.preventDefault();
      focusItem(activeIdx - 1);
    } else if (e.key === "Home") {
      e.preventDefault();
      focusItem(0);
    } else if (e.key === "End") {
      e.preventDefault();
      focusItem(items.length - 1);
    } else if (e.key === "Enter" || e.key === " ") {
      e.preventDefault();
      items[activeIdx]?.onSelect();
    }
  };

  return (
    <div
      role="menu"
      aria-orientation="horizontal"
      aria-label={regions.customerQuickActions}
      aria-activedescendant={
        items[activeIdx] ? itemId(items[activeIdx].id) : undefined
      }
      tabIndex={-1}
      onKeyDown={handleKey}
      className="flex items-center gap-2 focus-visible:outline-none"
    >
      {items.map((it, idx) => {
        const Icon = it.icon;
        const active = idx === activeIdx;
        return (
          <Button
            key={it.id}
            id={itemId(it.id)}
            ref={(el) => {
              itemRefs.current[idx] = el;
            }}
            role="menuitem"
            tabIndex={active ? 0 : -1}
            data-active={active || undefined}
            variant={it.variant}
            className={cn(
              "flex-1 min-h-11 text-xs font-medium",
              it.variant === "default" && "shadow-sm",
              active && "ring-2 ring-ring ring-offset-1",
            )}
            onFocus={() => setActiveIdx(idx)}
            onClick={(e) => {
              e.stopPropagation();
              it.onSelect();
            }}
          >
            <Icon className="h-4 w-4 me-1.5" /> {it.label}
          </Button>
        );
      })}
    </div>
  );
}

const CustomerListCard = memo(CustomerListCardInner);
export default CustomerListCard;
