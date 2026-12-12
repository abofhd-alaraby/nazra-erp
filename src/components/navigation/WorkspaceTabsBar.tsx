import { useCallback, useEffect, useRef } from "react";
import { Pin, X } from "lucide-react";
import { useLocation, useNavigate } from "@/lib/router-compat";
import { useAuth } from "@/hooks/useAuth";
import { useTenant } from "@/hooks/useTenant";
import { useSectionAccess } from "@/hooks/useSectionAccess";
import { sectionForPath } from "@/lib/navSectionMap";
import { getRouteLabel, routeLabels } from "@/lib/navigation";
import { cn } from "@/lib/utils";
import { MAX_TABS, tabIdentity } from "@/lib/workspace/workspaceTabs";
import {
  closeScreen,
  hydrateTabs,
  registerScreen,
  setTabPermissionCheck,
  setTabsScope,
  useWorkspaceTabs,
} from "@/lib/workspace/workspaceTabsStore";

/**
 * Screen name for a tab. It comes from the shared route map and never from the
 * record, so nothing personal is written to storage.
 */
function labelForPath(pathname: string): string {
  const segments = pathname.split("/").filter(Boolean);
  if (segments.length === 0) return getRouteLabel("/");
  const base = getRouteLabel(`/${segments[0]}`);
  if (segments.length > 1) {
    const last = segments[segments.length - 1];
    return `${base} · ${routeLabels[`/${segments[0]}/${last}`] ?? routeLabels[last] ?? last}`;
  }
  return base;
}

/** Short record reference for the tab chip; long ids keep their tail only. */
function recordRef(recordId: string): string {
  return recordId.length <= 12 ? recordId : `…${recordId.slice(-4)}`;
}

/**
 * Top bar of open screens (decision 327 → unified tabs, phase 1).
 *
 * Mounted once by the shell above the page content, so every inner screen gets
 * the same bar at the same height and the list survives a browser restart.
 */
export function WorkspaceTabsBar() {
  const location = useLocation();
  const navigate = useNavigate();
  const { user, loading: authLoading } = useAuth();
  const { tenantId } = useTenant();
  const { can, loading: permissionsLoading } = useSectionAccess();
  const { tabs, overCeiling } = useWorkspaceTabs();

  const trackRef = useRef<HTMLDivElement | null>(null);
  const focusTarget = useRef<string | null>(null);

  const pathname = location.pathname;
  const search = location.search ?? "";
  const currentIdentity = tabIdentity(pathname, search);

  // Storage is scoped to user + company; a switch starts from a clean slate.
  useEffect(() => {
    setTabsScope({ userId: user?.id ?? null, tenantId: tenantId ?? null });
  }, [user?.id, tenantId]);

  // Restored tabs are checked against section permissions before they are shown.
  useEffect(() => {
    setTabPermissionCheck((path) => {
      const section = sectionForPath(path);
      return section ? can(section, "view") : true;
    });
  }, [can]);

  useEffect(() => {
    if (authLoading || permissionsLoading) return;
    hydrateTabs();
  }, [authLoading, permissionsLoading, tenantId, user?.id]);

  useEffect(() => {
    registerScreen(pathname, search, labelForPath(pathname));
  }, [pathname, search]);

  // Focus follows the tab after it closes, so keyboard use never gets stranded.
  useEffect(() => {
    const identity = focusTarget.current;
    if (!identity || typeof CSS === "undefined") return;
    const button = trackRef.current?.querySelector<HTMLButtonElement>(
      `[data-tab="${CSS.escape(identity)}"]`,
    );
    if (!button) return;
    button.focus();
    focusTarget.current = null;
  }, [tabs]);

  const close = useCallback(
    (identity: string, path: string) => {
      const remaining = closeScreen(identity);
      if (identity !== currentIdentity) return;
      const fallback = remaining[remaining.length - 1];
      focusTarget.current = fallback ? tabIdentity(fallback.path) : null;
      navigate(fallback ? fallback.path : "/dashboard");
    },
    [currentIdentity, navigate],
  );

  const onKeyDown = useCallback(
    (event: React.KeyboardEvent<HTMLDivElement>) => {
      const handled = [
        "ArrowLeft",
        "ArrowRight",
        "Home",
        "End",
        "Delete",
        "Backspace",
      ];
      if (!handled.includes(event.key)) return;
      const buttons = Array.from(
        trackRef.current?.querySelectorAll<HTMLButtonElement>("[data-tab]") ??
          [],
      );
      const index = buttons.findIndex(
        (button) => button === document.activeElement,
      );
      if (index < 0) return;
      event.preventDefault();

      if (event.key === "Delete" || event.key === "Backspace") {
        const tab = tabs.find(
          (item) => tabIdentity(item.path) === buttons[index].dataset.tab,
        );
        if (tab) close(tabIdentity(tab.path), tab.path);
        return;
      }

      const last = buttons.length - 1;
      // RTL: the visual "next" tab is to the left.
      let next = index;
      if (event.key === "ArrowLeft") next = index + 1;
      if (event.key === "ArrowRight") next = index - 1;
      if (event.key === "Home") next = 0;
      if (event.key === "End") next = last;
      buttons[Math.min(last, Math.max(0, next))]?.focus();
    },
    [close, tabs],
  );

  if (tabs.length === 0) return null;

  return (
    <nav
      aria-label="الشاشات المفتوحة"
      className="flex h-[42px] items-center border-b bg-background pe-2 ps-3"
    >
      <div
        ref={trackRef}
        role="tablist"
        aria-orientation="horizontal"
        onKeyDown={onKeyDown}
        className="flex min-w-0 flex-1 items-center gap-1 overflow-x-auto py-1"
      >
        {tabs.map((tab) => {
          const identity = tabIdentity(tab.path);
          const active = identity === currentIdentity;
          return (
            <div
              key={identity}
              className={cn(
                "group flex h-[30px] max-w-[230px] shrink-0 items-center gap-1.5 rounded-md border px-2.5 text-xs",
                active
                  ? "border-primary/30 bg-primary/10 font-semibold text-primary"
                  : tab.pinned
                    ? "border-border bg-muted text-foreground"
                    : "border-transparent text-muted-foreground hover:bg-muted hover:text-foreground",
              )}
            >
              {tab.pinned ? (
                <Pin
                  className="h-3 w-3 shrink-0 text-primary"
                  aria-label="مثبّت"
                />
              ) : null}
              <button
                type="button"
                role="tab"
                data-tab={identity}
                aria-selected={active}
                aria-current={active ? "page" : undefined}
                tabIndex={active ? 0 : -1}
                onClick={() => navigate(tab.path)}
                className="flex min-w-0 items-center gap-1.5"
              >
                <span className="truncate">{tab.label}</span>
                {tab.recordId ? (
                  <span
                    className="shrink-0 font-mono text-[10px] opacity-70"
                    dir="ltr"
                  >
                    {recordRef(tab.recordId)}
                  </span>
                ) : null}
              </button>
              {tab.dirty ? (
                <span
                  className="h-1.5 w-1.5 shrink-0 rounded-full bg-warning"
                  title="فيه تعديل غير محفوظ"
                />
              ) : null}
              <button
                type="button"
                aria-label={`إغلاق ${tab.label}`}
                onClick={() => close(identity, tab.path)}
                className={cn(
                  "shrink-0 rounded p-0.5 transition-opacity",
                  active
                    ? "opacity-60 hover:bg-primary/15 hover:opacity-100"
                    : "opacity-0 group-hover:opacity-70 hover:!opacity-100",
                )}
              >
                <X className="h-3 w-3" />
              </button>
            </div>
          );
        })}
      </div>
      <span
        className="shrink-0 border-s ps-2 text-[10px] tabular-nums text-muted-foreground"
        title={
          overCeiling
            ? "فيه تابات فيها تعديل غير محفوظ منعتها من القفل"
            : undefined
        }
      >
        {tabs.length}/{MAX_TABS}
      </span>
    </nav>
  );
}
