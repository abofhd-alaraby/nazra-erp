import { ReactNode } from "react";
import { useLocation } from "@/lib/router-compat";
import { ShieldAlert } from "@/ui/icons";
import { useAuth } from "@/hooks/useAuth";
import { useSectionAccess } from "@/hooks/useSectionAccess";
import { resolveRouteAccess } from "@/lib/navSectionMap";
import PageLoadingState from "@/components/shared/PageLoadingState";
import NotFound from "@/pages/NotFound";

interface SectionGuardProps {
  children: ReactNode;
}

/**
 * Blocks a page the signed-in user may not open.
 *
 * The decision comes from the route inventory (`src/lib/navSectionMap.ts`), so
 * this guard and the sidebar can never disagree about who sees what:
 *  - a section page needs the section's view permission;
 *  - an admin page needs the admin role;
 *  - an open page is for any signed-in user;
 *  - a page nobody classified is treated as not found — fail closed — instead
 *    of being handed to every signed-in user the way it used to be.
 *
 * The page component never mounts behind a refusal, so it cannot fire its
 * queries at all.
 */
export default function SectionGuard({ children }: SectionGuardProps) {
  const location = useLocation();
  const { userRole, loading: authLoading } = useAuth();
  const { can, loading } = useSectionAccess();

  const path = location.pathname || "/";
  const access = resolveRouteAccess({
    path,
    userRole,
    permissionsLoading: loading,
    canView: (section) => can(section, "view"),
  });

  if (authLoading || access.state === "loading") {
    return <PageLoadingState />;
  }

  if (access.state === "unmapped") {
    // An unclassified route is a bug in the inventory, not a permission
    // problem: the visitor gets the app's own "not found" page, and the warning
    // is for whoever added the route, in a dev build only.
    if (import.meta.env.DEV) {
      console.error(
        "[SectionGuard] route is not classified in src/lib/navSectionMap.ts:",
        path,
      );
    }
    return <NotFound />;
  }

  if (access.state === "forbidden") {
    const section =
      access.classification.kind === "section"
        ? access.classification.section
        : "admin";
    return (
      <div dir="rtl" className="mx-auto max-w-xl p-6">
        <div className="rounded-xl border bg-card p-8 text-center shadow-sm">
          <div className="mx-auto mb-4 flex h-14 w-14 items-center justify-center rounded-full bg-destructive/10">
            <ShieldAlert className="h-7 w-7 text-destructive" />
          </div>
          <h1 className="mb-2 text-xl font-bold">
            لا تملك صلاحية الوصول لهذا القسم
          </h1>
          <p className="text-sm text-muted-foreground">
            دورك الحالي لا يسمح بفتح هذه الصفحة. لو محتاجها، اطلب من مدير النظام
            تفعيل الصلاحية من صفحة صلاحيات المستخدمين.
          </p>
          <p className="mt-4 text-xs text-muted-foreground">القسم: {section}</p>
        </div>
      </div>
    );
  }

  return <>{children}</>;
}
