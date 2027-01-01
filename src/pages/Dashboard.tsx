import React, { forwardRef, lazy, Suspense, useCallback, useMemo } from "react";
import { useAuth } from "@/hooks/useAuth";
import { Button } from "@/components/ui/button";
import { Badge } from "@/components/ui/badge";
import {
  Plus,
  Building2,
  Rows3,
  Rows2,
  Minimize2,
  Maximize2,
} from "@/ui/icons";
import { useDashboardDensity } from "@/hooks/useDashboardDensity";
import { useQuickActionSize } from "@/hooks/useQuickActionSize";
import {
  Tooltip,
  TooltipContent,
  TooltipProvider,
  TooltipTrigger,
} from "@/components/ui/tooltip";
import { tooltips } from "@/lib/uiCopy";
import {
  allQuickActions,
  roleLabels,
  type QuickAction,
} from "@/config/dashboard.config";
import { useNavigate } from "@/lib/router-compat";
import { WidgetContainer } from "@/components/dashboard/WidgetContainer";
import { useDashboardSettings } from "@/hooks/useDashboardSettings";
import { WidgetConfig } from "@/components/dashboard/DraggableWidget";
import { useToast } from "@/hooks/use-toast";
import { useTenant } from "@/hooks/useTenant";
import { LowStockWidget } from "@/components/dashboard/LowStockWidget";
import { lazyWithRetry } from "@/lib/lazyWithRetry";
const TodayPerformanceWidget = lazyWithRetry(() =>
  import("@/components/dashboard/TodayPerformanceWidget").then((m) => ({
    default: m.TodayPerformanceWidget,
  })),
);
const CalendarWidget = lazyWithRetry(() =>
  import("@/components/dashboard/CalendarWidget").then((m) => ({
    default: m.CalendarWidget,
  })),
);
import { useBusinessInsights } from "@/hooks/useBusinessInsights";
import { useDashboardData } from "@/hooks/useDashboardData";
import { useDashboardRealtime } from "@/hooks/useDashboardRealtime";
import { FinancialKPIRow } from "@/components/dashboard/FinancialKPIRow";
import { DashboardSkeleton } from "@/components/dashboard/DashboardSkeleton";
import { DashboardErrorBanner } from "@/components/dashboard/DashboardErrorBanner";
import { AlertsBell } from "@/components/dashboard/AlertsBell";
import { WidgetErrorBoundary } from "@/components/dashboard/WidgetErrorBoundary";
import { cn } from "@/lib/utils";

import { StatsWidget } from "@/components/dashboard/StatsWidget";
import { QuickActionsWidget } from "@/components/dashboard/QuickActionsWidget";
const SalesChartWidget = lazy(() =>
  import("@/components/dashboard/SalesChartWidget").then((m) => ({
    default: m.SalesChartWidget,
  })),
);
import { TasksWidget } from "@/components/dashboard/TasksWidget";
import { RecentInvoicesWidget } from "@/components/dashboard/RecentInvoicesWidget";
import { InsightsWidget } from "@/components/dashboard/InsightsWidget";

const greetingText = () => {
  const hour = new Date().getHours();
  if (hour < 12) return "صباح الخير";
  if (hour < 18) return "مساء الخير";
  return "مساء النور";
};

const Dashboard = forwardRef<
  HTMLDivElement,
  React.HTMLAttributes<HTMLDivElement>
>(function Dashboard(props, ref) {
  const { user, userRole, loading: authLoading } = useAuth();
  const navigate = useNavigate();
  const { toast } = useToast();
  const {
    widgets,
    updateWidgets,
    isSaving,
    isLoading: widgetsLoading,
  } = useDashboardSettings();
  const { currentTenantName, tenantId } = useTenant();
  const { insights } = useBusinessInsights();
  const { density, toggle: toggleDensity, isCompact } = useDashboardDensity();
  const {
    size: qaSize,
    toggle: toggleQaSize,
    isSmall: isQaSmall,
  } = useQuickActionSize();
  const {
    dashboardStats,
    financialKPIs,
    isStatsLoading,
    moneyDenied,
    overviewError,
    isOverviewFetching,
    refetchOverview,
    monthlySalesData,
    tasks,
    recentInvoices,
    tasksError,
    refetchTasks,
    recentInvoicesError,
    refetchRecentInvoices,
  } = useDashboardData();

  useDashboardRealtime(tenantId);

  const quickActions = useMemo(
    () =>
      allQuickActions.filter((a) => !userRole || a.roles.includes(userRole)),
    [userRole],
  );

  const handleQuickAction = useCallback(
    (action: QuickAction) => {
      navigate(action.href + "?action=new");
    },
    [navigate],
  );

  const handleWidgetsChange = useCallback(
    (newWidgets: WidgetConfig[]) => {
      updateWidgets(newWidgets, {
        onSuccess: () => toast({ title: "تم حفظ ترتيب لوحة التحكم" }),
        onError: () =>
          toast({ title: "فشل في حفظ الترتيب", variant: "destructive" }),
      });
    },
    [updateWidgets, toast],
  );

  const handleRetry = useCallback(() => refetchOverview(), [refetchOverview]);

  const statsLoading = isStatsLoading && !dashboardStats;
  const userName = user?.user_metadata?.full_name || "المستخدم";

  // Shimmer skeleton with a fixed min-height matching the loaded widget,
  // so there's NO layout shift when data arrives. Heights are tuned per
  // widget across breakpoints (mobile / tablet / desktop).
  const skeleton = (cls: string) => (
    <div
      aria-busy="true"
      className={cn("rounded-lg bg-muted/40 animate-pulse", cls)}
    />
  );

  const renderWidget = useCallback(
    (widget: WidgetConfig) => {
      const wrap = (node: React.ReactNode) => (
        <WidgetErrorBoundary name={widget.id}>{node}</WidgetErrorBoundary>
      );
      switch (widget.id) {
        case "stats":
          if (statsLoading) {
            return wrap(
              <div
                className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4 min-h-[372px] sm:min-h-[184px] lg:min-h-[124px]"
                aria-busy="true"
              >
                {[0, 1, 2, 3].map((i) => (
                  <div
                    key={i}
                    className="rounded-lg border bg-card p-5 space-y-3 h-[124px]"
                  >
                    <div className="flex items-center justify-between">
                      <div className="h-4 w-24 bg-muted rounded animate-pulse" />
                      <div className="h-9 w-9 rounded-full bg-muted animate-pulse" />
                    </div>
                    <div className="h-8 w-20 bg-muted rounded animate-pulse" />
                    <div className="h-3 w-16 bg-muted rounded animate-pulse" />
                  </div>
                ))}
              </div>,
            );
          }
          return wrap(<StatsWidget dashboardStats={dashboardStats} />);
        case "quick_actions":
          return wrap(
            <QuickActionsWidget
              quickActions={quickActions}
              onAction={handleQuickAction}
            />,
          );
        case "chart":
          if (statsLoading) {
            return wrap(skeleton("h-[280px] sm:h-[320px] lg:h-[340px]"));
          }
          return wrap(
            <Suspense
              fallback={skeleton("h-[280px] sm:h-[320px] lg:h-[340px]")}
            >
              <SalesChartWidget data={monthlySalesData} />
            </Suspense>,
          );
        case "tasks":
          return wrap(
            <TasksWidget
              tasks={tasks}
              error={tasksError}
              onRetry={() => {
                void refetchTasks();
              }}
            />,
          );
        case "activities":
          return wrap(
            <RecentInvoicesWidget
              invoices={recentInvoices}
              error={recentInvoicesError}
              onRetry={() => {
                void refetchRecentInvoices();
              }}
            />,
          );
        case "today_performance":
          return wrap(
            <Suspense
              fallback={skeleton("h-[240px] sm:h-[220px] lg:h-[220px]")}
            >
              <TodayPerformanceWidget />
            </Suspense>,
          );
        case "low_stock":
          return wrap(<LowStockWidget />);
        case "calendar":
          return wrap(
            <Suspense
              fallback={skeleton("h-[300px] sm:h-[340px] lg:h-[360px]")}
            >
              <CalendarWidget />
            </Suspense>,
          );
        case "insights":
          return wrap(<InsightsWidget insights={insights} />);
        default:
          return null;
      }
    },
    [
      statsLoading,
      dashboardStats,
      quickActions,
      handleQuickAction,
      monthlySalesData,
      tasks,
      recentInvoices,
      insights,
      tasksError,
      refetchTasks,
      recentInvoicesError,
      refetchRecentInvoices,
    ],
  );

  // Block initial render only until auth + widget prefs are ready.
  if ((authLoading || widgetsLoading) && !dashboardStats) {
    return <DashboardSkeleton />;
  }

  return (
    <div
      ref={ref}
      data-density={density}
      className="space-y-3 sm:space-y-6 animate-fade-in"
      {...props}
    >
      {/* Mobile compact header (CustomerPageHeader pattern) */}
      <section className="sm:hidden flex items-center justify-between gap-2">
        <div className="flex items-center gap-2 min-w-0 flex-1">
          <h1 className="text-base font-bold truncate">
            {greetingText()}، {userName}
          </h1>
          {userRole && (
            <span className="text-3xs font-medium text-muted-foreground bg-muted px-2 py-0.5 rounded-full whitespace-nowrap">
              {roleLabels[userRole]}
            </span>
          )}
        </div>
        <div className="flex items-center gap-2 shrink-0">
          <AlertsBell insights={insights} />
          <TooltipProvider delayDuration={200}>
            <Tooltip>
              <TooltipTrigger asChild>
                <button
                  type="button"
                  onClick={toggleQaSize}
                  className="flex items-center justify-center h-10 w-10 rounded-xl border border-border bg-card text-foreground/80 hover:bg-accent transition-colors"
                  aria-label={
                    isQaSmall
                      ? tooltips.enlargeQuickActions
                      : tooltips.shrinkQuickActions
                  }
                  aria-pressed={isQaSmall}
                >
                  {isQaSmall ? (
                    <Maximize2 className="h-4 w-4" />
                  ) : (
                    <Minimize2 className="h-4 w-4" />
                  )}
                </button>
              </TooltipTrigger>
              <TooltipContent>
                {isQaSmall
                  ? tooltips.enlargeQuickActions
                  : tooltips.shrinkQuickActions}
              </TooltipContent>
            </Tooltip>
            <Tooltip>
              <TooltipTrigger asChild>
                <button
                  type="button"
                  onClick={toggleDensity}
                  className="flex items-center justify-center h-10 w-10 rounded-xl border border-border bg-card text-foreground/80 hover:bg-accent transition-colors"
                  aria-label={
                    isCompact ? tooltips.toNormalView : tooltips.toCompactView
                  }
                  aria-pressed={isCompact}
                >
                  {isCompact ? (
                    <Rows3 className="h-4 w-4" />
                  ) : (
                    <Rows2 className="h-4 w-4" />
                  )}
                </button>
              </TooltipTrigger>
              <TooltipContent>
                {isCompact ? tooltips.toNormalView : tooltips.toCompactView}
              </TooltipContent>
            </Tooltip>
            {quickActions.slice(0, 1).map((action) => (
              <Tooltip key={action.href}>
                <TooltipTrigger asChild>
                  <button
                    type="button"
                    onClick={() => handleQuickAction(action)}
                    className="flex items-center justify-center h-10 w-10 rounded-xl border border-border bg-card text-primary hover:bg-accent transition-colors"
                    aria-label={action.title}
                  >
                    <Plus className="h-4 w-4" />
                  </button>
                </TooltipTrigger>
                <TooltipContent>{action.title}</TooltipContent>
              </Tooltip>
            ))}
          </TooltipProvider>
        </div>
      </section>

      {/* Desktop hero (unchanged) */}
      <section className="hidden sm:block relative overflow-hidden rounded-2xl border border-primary/10 bg-gradient-to-l from-primary/10 via-accent/30 to-transparent p-6">
        <div className="flex items-center gap-4 flex-row justify-between">
          <div className="min-w-0 flex-1">
            <h1 className="text-2xl lg:text-3xl font-bold truncate leading-tight">
              {greetingText()}، {userName} 👋
            </h1>
            <div className="text-muted-foreground mt-1.5 flex items-center flex-wrap gap-2 text-sm">
              <span>مرحباً بك في لوحة التحكم</span>
              {currentTenantName && (
                <Badge variant="outline" className="gap-1 text-xs">
                  <Building2 className="h-3 w-3" />
                  <span className="truncate max-w-none">
                    {currentTenantName}
                  </span>
                </Badge>
              )}
              {userRole && (
                <Badge variant="secondary" className="text-xs">
                  {roleLabels[userRole]}
                </Badge>
              )}
            </div>
          </div>
          <div className="flex items-center gap-2 shrink-0">
            <AlertsBell insights={insights} />
            <TooltipProvider delayDuration={200}>
              <Tooltip>
                <TooltipTrigger asChild>
                  <Button
                    type="button"
                    variant="outline"
                    size="icon"
                    onClick={toggleQaSize}
                    aria-label={
                      isQaSmall
                        ? tooltips.enlargeQuickActions
                        : tooltips.shrinkQuickActions
                    }
                    aria-pressed={isQaSmall}
                  >
                    {isQaSmall ? (
                      <Maximize2 className="h-4 w-4" />
                    ) : (
                      <Minimize2 className="h-4 w-4" />
                    )}
                  </Button>
                </TooltipTrigger>
                <TooltipContent>
                  {isQaSmall
                    ? tooltips.enlargeQuickActions
                    : tooltips.shrinkQuickActions}
                </TooltipContent>
              </Tooltip>
              <Tooltip>
                <TooltipTrigger asChild>
                  <Button
                    type="button"
                    variant="outline"
                    size="icon"
                    onClick={toggleDensity}
                    aria-label={
                      isCompact ? tooltips.toNormalView : tooltips.toCompactView
                    }
                    aria-pressed={isCompact}
                  >
                    {isCompact ? (
                      <Rows3 className="h-4 w-4" />
                    ) : (
                      <Rows2 className="h-4 w-4" />
                    )}
                  </Button>
                </TooltipTrigger>
                <TooltipContent>
                  {isCompact ? tooltips.toNormalView : tooltips.toCompactView}
                </TooltipContent>
              </Tooltip>
            </TooltipProvider>
            <div className="flex items-center gap-2">
              {quickActions.slice(0, 2).map((action) => (
                <Button
                  key={action.href}
                  onClick={() => handleQuickAction(action)}
                  className="gap-2"
                  size="sm"
                >
                  <Plus className="h-4 w-4" />
                  <span>{action.title}</span>
                </Button>
              ))}
            </div>
          </div>
        </div>
      </section>

      {overviewError && (
        <DashboardErrorBanner
          error={overviewError}
          onRetry={handleRetry}
          isRetrying={isOverviewFetching}
        />
      )}

      {moneyDenied ? (
        <div className="rounded-lg border border-border bg-muted/40 px-4 py-3 text-sm text-muted-foreground">
          مش من حقك تشوف المبالغ
        </div>
      ) : (
        <FinancialKPIRow data={financialKPIs} isLoading={statsLoading} />
      )}

      <WidgetContainer
        widgets={widgets}
        onWidgetsChange={handleWidgetsChange}
        renderWidget={renderWidget}
        isSaving={isSaving}
      />
    </div>
  );
});

Dashboard.displayName = "Dashboard";

export default Dashboard;
