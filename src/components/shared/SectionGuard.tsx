import { ReactNode } from 'react';
import { useLocation } from '@/lib/router-compat';
import { ShieldAlert } from 'lucide-react';
import { useAuth } from '@/hooks/useAuth';
import { useSectionAccess } from '@/hooks/useSectionAccess';
import { ADMIN_ONLY_PREFIXES, sectionForPath } from '@/lib/navSectionMap';
import PageLoadingState from '@/components/shared/PageLoadingState';

interface SectionGuardProps {
  children: ReactNode;
}

/**
 * Blocks a page whose section the signed-in user has no view permission on.
 * The user gets an explicit "no access" card instead of an empty shell, and
 * the page component never mounts, so it cannot fire its queries at all.
 */
export default function SectionGuard({ children }: SectionGuardProps) {
  const location = useLocation();
  const { userRole, loading: authLoading } = useAuth();
  const { can, loading } = useSectionAccess();

  const path = location.pathname || '/';
  const isAdminOnly = ADMIN_ONLY_PREFIXES.some(
    (p) => path === p || path.startsWith(p + '/')
  );
  const section = sectionForPath(path);

  if (authLoading || (section && loading)) {
    return <PageLoadingState />;
  }

  const denied = isAdminOnly
    ? userRole !== 'admin'
    : !can(section, 'view');

  if (denied) {
    return (
      <div dir="rtl" className="mx-auto max-w-xl p-6">
        <div className="rounded-xl border bg-card p-8 text-center shadow-sm">
          <div className="mx-auto mb-4 flex h-14 w-14 items-center justify-center rounded-full bg-destructive/10">
            <ShieldAlert className="h-7 w-7 text-destructive" />
          </div>
          <h1 className="mb-2 text-xl font-bold">لا تملك صلاحية الوصول لهذا القسم</h1>
          <p className="text-sm text-muted-foreground">
            دورك الحالي لا يسمح بفتح هذه الصفحة. لو محتاجها، اطلب من مدير النظام
            تفعيل الصلاحية من صفحة صلاحيات المستخدمين.
          </p>
          <p className="mt-4 text-xs text-muted-foreground">
            القسم: {section ?? (isAdminOnly ? 'admin' : 'غير محدد')}
          </p>
        </div>
      </div>
    );
  }

  return <>{children}</>;
}
