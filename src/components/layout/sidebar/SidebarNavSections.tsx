import { memo, useMemo } from 'react';
import { useSidebarCounts } from '@/hooks/useSidebarCounts';
import {
  DndContext,
  closestCenter,
  KeyboardSensor,
  PointerSensor,
  useSensor,
  useSensors,
  DragEndEvent,
} from '@dnd-kit/core';
import {
  arrayMove,
  SortableContext,
  sortableKeyboardCoordinates,
  verticalListSortingStrategy,
} from '@dnd-kit/sortable';
import {
  Users,
  Package,
  PackageCheck,
  PackageMinus,
  BookOpen,
  FileText,
  Store,
  Warehouse,
  Truck,
  Settings,
  Receipt,
  BanknoteArrowDown,
  BanknoteArrowUp,
  FolderTree,
  ClipboardList,
  BarChart3,
  Bell,
  CheckSquare,
  Wallet,
  Briefcase,
  RefreshCw,
  RotateCcw,
  DollarSign,
  ArrowLeftRight,
  CalendarCheck,
  Landmark,
  TrendingUp,
} from '@/ui/icons';
import NavItemWithBadge from '@/components/sidebar/NavItemWithBadge';
import { useSectionAccess } from '@/hooks/useSectionAccess';
import { sectionForPath } from '@/lib/navSectionMap';
import DraggableNavSection from '@/components/sidebar/DraggableNavSection';
import { prefetchGroup } from '@/lib/prefetch';

// Sidebar section ids match the route-group keys defined in `prefetch.ts`,
// so we can hand the section id straight to `prefetchGroup` when the user
// opens it OR even hovers the section header. The 'sales' sidebar section
// maps to the daily-path 'sales-core' chunk; the affinity rule in
// prefetch.ts then quietly warms 'sales-ops' in a later idle slot.
const SECTION_TO_GROUP: Record<string, string> = {
  sales: 'sales-core',
  inventory: 'inventory',
  finance: 'finance',
  // The 'system' section spans both workspace + settings chunks.
  system: 'workspace',
};

interface NavItem {
  title: string;
  icon: React.ElementType;
  href: string;
  roles?: string[];
  countKey?: string;
  countColor?: 'default' | 'destructive' | 'warning' | 'success' | 'info';
  /** Sidebar group this item belongs to; used for permission-aware grouping. */
  section?: string;
}

export interface NavSection {
  id: string;
  title: string;
  icon: React.ElementType;
  color: string;
  bgColor: string;
  items: NavItem[];
}

// Section icon colors for visual distinction
export const sectionIconColors = {
  sales: { icon: 'text-blue-600 dark:text-blue-400', bg: 'bg-blue-500/10', hover: 'hover:bg-blue-500/20' },
  inventory: { icon: 'text-emerald-600 dark:text-emerald-400', bg: 'bg-emerald-500/10', hover: 'hover:bg-emerald-500/20' },
  finance: { icon: 'text-orange-600 dark:text-orange-400', bg: 'bg-orange-500/10', hover: 'hover:bg-orange-500/20' },
  system: { icon: 'text-slate-600 dark:text-slate-400', bg: 'bg-slate-500/10', hover: 'hover:bg-slate-500/20' },
};

// الهيكل الجديد: 4 أقسام رئيسية
export const defaultNavSections: NavSection[] = [
  {
    id: 'sales',
    title: 'المبيعات والعملاء',
    icon: Store,
    color: sectionIconColors.sales.icon,
    bgColor: sectionIconColors.sales.bg,
    items: [
      { title: 'العملاء', icon: Users, href: '/customers', section: 'customers', roles: ['admin', 'sales'] },
      { title: 'عروض الأسعار', icon: FileText, href: '/quotes', section: 'sales_orders', roles: ['admin', 'sales'], countKey: 'pendingQuotations', countColor: 'info' },
      { title: 'أوامر البيع', icon: Store, href: '/sales-orders', section: 'sales_orders', roles: ['admin', 'sales'], countKey: 'pendingSalesOrders', countColor: 'warning' },
      { title: 'الفواتير', icon: Receipt, href: '/invoices', section: 'invoices', roles: ['admin', 'sales', 'accountant'], countKey: 'pendingInvoices', countColor: 'destructive' },
      { title: 'المرتجعات', icon: RotateCcw, href: '/credit-notes', section: 'invoices', roles: ['admin', 'sales', 'accountant'] },
      { title: 'التحصيل', icon: BanknoteArrowDown, href: '/payments', section: 'payments', roles: ['admin', 'accountant'] },
      { title: 'مسار الدورة', icon: Truck, href: '/sales-pipeline', section: 'sales_orders', roles: ['admin', 'sales'] },
    ],
  },
  {
    id: 'inventory',
    title: 'المخزون والمشتريات',
    icon: Warehouse,
    color: sectionIconColors.inventory.icon,
    bgColor: sectionIconColors.inventory.bg,
    items: [
      { title: 'المنتجات', icon: Package, href: '/products', section: 'products', roles: ['admin', 'warehouse'] },
      { title: 'التصنيفات', icon: FolderTree, href: '/categories', section: 'inventory', roles: ['admin', 'warehouse'] },
      { title: 'قوائم الأسعار', icon: ArrowLeftRight, href: '/price-lists', section: 'products', roles: ['admin', 'sales'] },
      { title: 'المخزون', icon: Warehouse, href: '/inventory', section: 'inventory', roles: ['admin', 'warehouse'], countKey: 'lowStockAlerts', countColor: 'warning' },
      { title: 'الموردين', icon: Truck, href: '/suppliers', section: 'suppliers', roles: ['admin', 'warehouse'] },
      { title: 'أوامر الشراء', icon: ClipboardList, href: '/purchase-orders', section: 'purchase_orders', roles: ['admin', 'warehouse'], countKey: 'pendingPurchaseOrders', countColor: 'info' },
      { title: 'إيصالات استلام', icon: PackageCheck, href: '/goods-receipts', section: 'inventory', roles: ['admin', 'warehouse'] },
      { title: 'إذونات تسليم', icon: PackageMinus, href: '/delivery-notes', section: 'inventory', roles: ['admin', 'warehouse', 'sales'] },
      { title: 'فواتير المشتريات', icon: FileText, href: '/purchase-invoices', section: 'purchase_orders', roles: ['admin', 'warehouse', 'accountant'] },
    ],
  },
  {
    id: 'finance',
    title: 'المالية',
    icon: DollarSign,
    color: sectionIconColors.finance.icon,
    bgColor: sectionIconColors.finance.bg,
    items: [
      { title: 'الخزينة', icon: Wallet, href: '/treasury', section: 'treasury', roles: ['admin', 'accountant'] },
      { title: 'المصروفات', icon: Receipt, href: '/expenses', section: 'expenses', roles: ['admin', 'accountant'] },
      { title: 'مدفوعات الموردين', icon: BanknoteArrowUp, href: '/supplier-payments', section: 'suppliers', roles: ['admin', 'accountant'] },
      { title: 'التحصيلات', icon: Landmark, href: '/collections', section: 'payments', roles: ['admin', 'accountant'] },
      { title: 'دليل الحسابات', icon: BookOpen, href: '/accounting/chart-of-accounts', section: 'accounting', roles: ['admin', 'accountant'] },
      { title: 'القيود اليومية', icon: FileText, href: '/accounting/journals', section: 'accounting', roles: ['admin', 'accountant'] },
      { title: 'سجل الترحيل المحاسبي', icon: BookOpen, href: '/accounting/posting-log', section: 'accounting', roles: ['admin', 'accountant'] },
      { title: 'التقارير', icon: BarChart3, href: '/reports', section: 'reports', roles: ['admin', 'accountant'] },
      { title: 'تقارير المبيعات', icon: TrendingUp, href: '/reports/sales', roles: ['admin', 'accountant', 'sales'] },
      { title: 'تقرير المرتجعات', icon: RotateCcw, href: '/reports/returns', roles: ['admin', 'accountant', 'sales'] },
      { title: 'مؤشرات الأداء', icon: ArrowLeftRight, href: '/kpis', roles: ['admin', 'accountant'] },
    ],
  },
  {
    id: 'system',
    title: 'النظام',
    icon: Settings,
    color: sectionIconColors.system.icon,
    bgColor: sectionIconColors.system.bg,
    items: [
      { title: 'الموظفين', icon: Briefcase, href: '/employees', section: 'employees', roles: ['admin', 'hr'] },
      { title: 'الحضور والانصراف', icon: CalendarCheck, href: '/attendance', section: 'attendance', roles: ['admin', 'hr'] },
      { title: 'المهام', icon: CheckSquare, href: '/tasks', countKey: 'openTasks', countColor: 'success' },
      { title: 'الإشعارات', icon: Bell, href: '/notifications', countKey: 'unreadNotifications', countColor: 'info' },
      { title: 'حالة المزامنة', icon: RefreshCw, href: '/sync' },
      { title: 'الإعدادات', icon: Settings, href: '/settings' },
    ],
  },
];

interface SidebarNavSectionsProps {
  orderedSections: NavSection[];
  visibleSections: NavSection[];
  openSections: string[];
  collapsed: boolean;
  userRole: string | null;
  isSearching: boolean;
  isFavorite: (href: string) => boolean;
  toggleFavorite: (href: string, title: string) => void;
  toggleSection: (id: string) => void;
  onSectionDragEnd: (event: DragEndEvent) => void;
}

function SidebarNavSections({
  orderedSections,
  visibleSections,
  openSections,
  collapsed,
  userRole,
  isSearching,
  isFavorite,
  toggleFavorite,
  toggleSection,
  onSectionDragEnd,
}: SidebarNavSectionsProps) {
  const { data: counts } = useSidebarCounts();
  const { can: canSection } = useSectionAccess();

  const sensors = useSensors(
    useSensor(PointerSensor, { activationConstraint: { distance: 8 } }),
    useSensor(KeyboardSensor, { coordinateGetter: sortableKeyboardCoordinates })
  );

  // Two independent filters: the legacy role list, and the effective section
  // permission resolved by the database. A user only sees an item when both allow it.
  const filterItems = (items: NavItem[]) => {
    return items.filter(item => {
      if (item.roles) {
        if (!userRole) return false;
        if (!item.roles.includes(userRole)) return false;
      }
      return canSection(sectionForPath(item.href), 'view');
    });
  };

  const getCount = (item: NavItem) => {
    if (!item.countKey || !counts) return undefined;
    return counts[item.countKey as keyof typeof counts];
  };

  // Declarative match: handles `/accounting/journals/123` activating `/accounting/journals`.
  const isItemActive = (href: string) => {
    const path = typeof window !== 'undefined' ? window.location.pathname : '';
    if (path === href) return true;
    if (href !== '/' && path.startsWith(href + '/')) return true;
    return false;
  };
  const isSectionActive = (items: NavItem[]) => items.some((item) => isItemActive(item.href));

  return (
    <DndContext
      sensors={sensors}
      collisionDetection={closestCenter}
      onDragEnd={onSectionDragEnd}
    >
      <SortableContext
        items={visibleSections.map(s => s.id)}
        strategy={verticalListSortingStrategy}
      >
        <nav className="space-y-2">
          {visibleSections.map((section) => {
            const filteredSectionItems = filterItems(section.items);
            if (filteredSectionItems.length === 0) return null;

            const isOpen = openSections.includes(section.id);
            const hasActiveItem = isSectionActive(filteredSectionItems);

            if (collapsed) {
              return (
                <div key={section.id} className="space-y-1">
                  {filteredSectionItems.map((item) => (
                    <NavItemWithBadge
                      key={item.href}
                      title={item.title}
                      href={item.href}
                      icon={item.icon}
                      count={getCount(item)}
                      countColor={item.countColor}
                      sectionColor={section.color}
                      sectionBgColor={section.bgColor}
                      collapsed={collapsed}
                      isFavorite={isFavorite(item.href)}
                      onToggleFavorite={toggleFavorite}
                    />
                  ))}
                </div>
              );
            }

            return (
              <DraggableNavSection
                key={section.id}
                id={section.id}
                title={section.title}
                icon={section.icon}
                color={section.color}
                bgColor={section.bgColor}
                isOpen={isOpen}
                onToggle={() => {
                  // Opening a section is a strong intent signal — warm the
                  // whole route group in the background so the FIRST click
                  // inside it is instant.
                  const group = SECTION_TO_GROUP[section.id];
                  if (group && !isOpen) prefetchGroup(group);
                  toggleSection(section.id);
                }}
                hasActiveItem={hasActiveItem}
                isDraggable={!isSearching}
              >
                {filteredSectionItems.map((item) => (
                  <NavItemWithBadge
                    key={item.href}
                    title={item.title}
                    href={item.href}
                    icon={item.icon}
                    count={getCount(item)}
                    countColor={item.countColor}
                    sectionColor={section.color}
                    sectionBgColor={section.bgColor}
                    collapsed={collapsed}
                    isFavorite={isFavorite(item.href)}
                    onToggleFavorite={toggleFavorite}
                  />
                ))}
              </DraggableNavSection>
            );
          })}
        </nav>
      </SortableContext>
    </DndContext>
  );
}

export default memo(SidebarNavSections);
