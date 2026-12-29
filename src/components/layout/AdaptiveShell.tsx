/**
 * @deprecated (UX3A Wave 1) — Do not add NEW imports of AdaptiveShell.
 * `PlatformShell` (`@/platform/shell`) is the single runtime entry point and
 * the ONLY module allowed to compose this shell. Removal is scheduled for a
 * later wave. Enforced by `check-no-new-adaptiveshell-imports.mjs`.
 */
import { Suspense, lazy, useEffect, useState } from "react";
import { Outlet, useLocation } from "@/lib/router-compat";
import { VatRateNotice } from "@/components/settings/VatRateNotice";
import SectionGuard from "@/components/shared/SectionGuard";
import { cn } from "@/lib/utils";
import { useUserPreferences } from "@/hooks/useUserPreferences";
import AppSidebar from "./AppSidebar";
import AppHeader from "./AppHeader";
import {
  WorkspaceTabsBar,
  useWorkspaceTabTracking,
} from "@/components/navigation/WorkspaceTabsBar";
import MobileHeader from "./MobileHeader";
import MobileBottomNav from "./MobileBottomNav";
import MobileDrawer from "./MobileDrawer";
import { FABMenu } from "@/components/mobile/FABMenu";
import { PageLoadingState } from "@/components/shared/PageLoadingState";
import { PageErrorBoundary } from "@/components/shared/PageErrorBoundary";
import { EnvironmentBadge } from "@/components/system/EnvironmentBadge";
import PageTransition from "@/components/transitions/PageTransition";

const ShortcutsModal = lazy(
  () => import("@/components/keyboard/ShortcutsModal"),
);
const CommandBar = lazy(() =>
  import("@/components/dashboard/CommandBar").then((m) => ({
    default: m.CommandBar,
  })),
);

interface AdaptiveShellProps {
  isDark: boolean;
  onThemeToggle: () => void;
  showShortcutsModal: boolean;
  setShowShortcutsModal: (v: boolean) => void;
}

/**
 * Unified adaptive shell — a single DOM tree whose layout adapts via Tailwind
 * responsive utilities instead of branching on `useIsMobile()`. Sidebar shows
 * on `lg+`, mobile chrome (header/bottom-nav/FAB) on `<lg`.
 */
export function AdaptiveShell({
  isDark,
  onThemeToggle,
  showShortcutsModal,
  setShowShortcutsModal,
}: AdaptiveShellProps) {
  const location = useLocation();
  // The bar of open screens is shell-level: one store feeds the desktop strip and
  // the compact phone strip, and both survive a browser or app restart.
  useWorkspaceTabTracking();
  const { preferences, updateSidebarCompact } = useUserPreferences();
  const [sidebarCollapsed, setSidebarCollapsed] = useState(
    preferences.sidebar_compact,
  );
  const [mobileMenuOpen, setMobileMenuOpen] = useState(false);

  useEffect(() => {
    setSidebarCollapsed(preferences.sidebar_compact);
  }, [preferences.sidebar_compact]);

  const toggleSidebar = () => {
    const next = !sidebarCollapsed;
    setSidebarCollapsed(next);
    updateSidebarCompact(next);
  };

  const pageContext = location.pathname.split("/")[1] || "dashboard";

  return (
    <>
      <div className="min-h-screen bg-background">
        <EnvironmentBadge />

        {/* Desktop sidebar — hidden on small screens */}
        <div className="hidden lg:block">
          <AppSidebar
            collapsed={sidebarCollapsed}
            onToggle={toggleSidebar}
            isDark={isDark}
            onThemeToggle={onThemeToggle}
          />
        </div>

        {/* Mobile header — visible below lg */}
        <div className="lg:hidden">
          <MobileHeader onMenuOpen={() => setMobileMenuOpen(true)} />
          <WorkspaceTabsBar variant="compact" />
        </div>

        {/* Main content — offset by the fixed sidebar width on desktop.
            The offsets must match AppSidebar's own widths (70px / 280px);
            arbitrary values are used because those sizes are not on the
            default spacing scale (OPA-UI-003 / DSP-001). */}
        <div
          className={cn(
            "min-w-0 overflow-x-hidden transition-all duration-300 pb-24 lg:pb-0",
            sidebarCollapsed ? "lg:ms-[70px]" : "lg:ms-[230px]",
          )}
        >
          <div className="hidden lg:block">
            <AppHeader />
            <WorkspaceTabsBar />
          </div>

          <main className="container-wide p-2.5 lg:p-6">
            <VatRateNotice />
            <PageErrorBoundary>
              <Suspense fallback={<PageLoadingState />}>
                <PageTransition direction="fade" duration="fast">
                  <SectionGuard>
                    <Outlet />
                  </SectionGuard>
                </PageTransition>
              </Suspense>
            </PageErrorBoundary>
          </main>
        </div>

        {/* Mobile chrome — bottom nav + FAB + drawer */}
        <div className="lg:hidden">
          <FABMenu pageContext={pageContext} />
          <MobileBottomNav onMenuOpen={() => setMobileMenuOpen(true)} />
          <MobileDrawer
            open={mobileMenuOpen}
            onOpenChange={setMobileMenuOpen}
            isDark={isDark}
            onThemeToggle={onThemeToggle}
          />
        </div>
      </div>

      <Suspense fallback={null}>
        <ShortcutsModal
          open={showShortcutsModal}
          onOpenChange={setShowShortcutsModal}
        />
        <CommandBar />
      </Suspense>
    </>
  );
}

export default AdaptiveShell;
