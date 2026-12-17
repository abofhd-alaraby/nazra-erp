import {
  LayoutDashboard,
  Gauge,
  Users,
  Package,
  FileText,
  ShoppingCart,
  Warehouse,
  Truck,
  Receipt,
  CreditCard,
  FolderTree,
  ClipboardList,
  BarChart3,
  History,
  Settings,
  Bell,
  Shield,
  CheckSquare,
  BanknoteArrowUp,
  Briefcase,
  RefreshCw,
  Paperclip,
  Banknote,
  CircleDollarSign,
  BookOpen,
  BookOpenCheck,
  Building2,
  CheckCircle,
  Activity,
  AlertTriangle,
  ClipboardCheck,
} from '@/ui/icons';

export interface NavItem {
  title: string;
  icon: React.ElementType;
  href: string;
  roles?: string[];
  color?: string;
  children?: NavItem[];
}

export interface NavSection {
  title: string;
  color: string;
  colorClass: string;
  items: NavItem[];
}

// ألوان الأقسام
export const sectionColors = {
  inventory: {
    bg: 'bg-emerald-500/10',
    text: 'text-emerald-600',
    border: 'border-emerald-500/20',
    dark: {
      bg: 'dark:bg-emerald-500/20',
      text: 'dark:text-emerald-400',
    }
  },
  sales: {
    bg: 'bg-blue-500/10',
    text: 'text-blue-600',
    border: 'border-blue-500/20',
    dark: {
      bg: 'dark:bg-blue-500/20',
      text: 'dark:text-blue-400',
    }
  },
  reports: {
    bg: 'bg-slate-500/10',
    text: 'text-slate-600',
    border: 'border-slate-500/20',
    dark: {
      bg: 'dark:bg-slate-500/20',
      text: 'dark:text-slate-400',
    }
  },
  admin: {
    bg: 'bg-purple-500/10',
    text: 'text-purple-600',
    border: 'border-purple-500/20',
    dark: {
      bg: 'dark:bg-purple-500/20',
      text: 'dark:text-purple-400',
    }
  },
};

export const navSections: NavSection[] = [
  {
    title: 'المخزون والمشتريات',
    color: 'emerald',
    colorClass: 'text-emerald-600 dark:text-emerald-400',
    items: [
      {
        title: 'المنتجات',
        icon: Package,
        href: '/products',
        roles: ['admin', 'warehouse'],
        color: 'emerald',
      },
      {
        title: 'التصنيفات',
        icon: FolderTree,
        href: '/categories',
        roles: ['admin', 'warehouse'],
        color: 'emerald',
      },
      {
        title: 'المخزون',
        icon: Warehouse,
        href: '/inventory',
        roles: ['admin', 'warehouse'],
        color: 'emerald',
      },
      {
        title: 'الموردين',
        icon: Truck,
        href: '/suppliers',
        roles: ['admin', 'warehouse'],
        color: 'emerald',
      },
      {
        title: 'أوامر الشراء',
        icon: ClipboardList,
        href: '/purchase-orders',
        roles: ['admin', 'warehouse'],
        color: 'emerald',
      },
      {
        title: 'مدفوعات الموردين',
        icon: BanknoteArrowUp,
        href: '/supplier-payments',
        roles: ['admin', 'accountant'],
        color: 'emerald',
      },
    ],
  },
  {
    title: 'المبيعات والتحصيل',
    color: 'blue',
    colorClass: 'text-blue-600 dark:text-blue-400',
    items: [
      {
        title: 'العملاء',
        icon: Users,
        href: '/customers',
        roles: ['admin', 'sales'],
        color: 'blue',
      },
      {
        title: 'عروض الأسعار',
        icon: FileText,
        href: '/quotations',
        roles: ['admin', 'sales'],
        color: 'blue',
      },
      {
        title: 'أوامر البيع',
        icon: ShoppingCart,
        href: '/sales-orders',
        roles: ['admin', 'sales'],
        color: 'blue',
      },
      {
        title: 'الفواتير',
        icon: Receipt,
        href: '/invoices',
        roles: ['admin', 'sales', 'accountant'],
        color: 'blue',
      },
      {
        title: 'التحصيل',
        icon: CreditCard,
        href: '/payments',
        roles: ['admin', 'accountant'],
        color: 'blue',
      },
    ],
  },
  {
    title: 'الموارد البشرية',
    color: 'amber',
    colorClass: 'text-amber-600 dark:text-amber-400',
    items: [
      {
        title: 'الموظفين',
        icon: Briefcase,
        href: '/employees',
        roles: ['admin', 'hr'],
        color: 'amber',
      },
    ],
  },
  {
    title: 'المالية',
    color: 'violet',
    colorClass: 'text-violet-600 dark:text-violet-400',
    items: [
      {
        title: 'الخزينة',
        icon: Banknote,
        href: '/treasury',
        roles: ['admin', 'accountant'],
        color: 'violet',
      },
      {
        title: 'المصروفات',
        icon: CircleDollarSign,
        href: '/expenses',
        roles: ['admin', 'accountant'],
        color: 'violet',
      },
      {
        title: 'تصنيفات المصروفات',
        icon: FolderTree,
        href: '/expense-categories',
        roles: ['admin', 'accountant'],
        color: 'violet',
      },
      {
        title: 'شجرة الحسابات',
        icon: BookOpen,
        href: '/accounting/chart-of-accounts',
        roles: ['admin', 'accountant'],
        color: 'violet',
      },
      {
        title: 'القيود اليومية',
        icon: BookOpenCheck,
        href: '/accounting/journals',
        roles: ['admin', 'accountant'],
        color: 'violet',
      },
      {
        title: 'طلبات الموافقة',
        icon: ClipboardCheck,
        href: '/approvals',
        roles: ['admin', 'accountant'],
        color: 'violet',
      },
    ],
  },
  {
    title: 'التقارير والإعدادات',
    color: 'slate',
    colorClass: 'text-slate-600 dark:text-slate-400',
    items: [
      {
        title: 'التقارير',
        icon: BarChart3,
        href: '/reports',
        roles: ['admin', 'accountant'],
        color: 'slate',
      },
      {
        title: 'المهام',
        icon: CheckSquare,
        href: '/tasks',
        color: 'slate',
      },
      {
        title: 'الإشعارات',
        icon: Bell,
        href: '/notifications',
        color: 'slate',
      },
      {
        title: 'حالة المزامنة',
        icon: RefreshCw,
        href: '/sync',
        color: 'slate',
      },
      {
        title: 'الإعدادات',
        icon: Settings,
        href: '/settings',
        color: 'slate',
      },
    ],
  },
];

// عناصر التنقل السريع للموبايل
export const mobileQuickNavItems: NavItem[] = [
  {
    title: 'لوحة التحكم',
    icon: Gauge,
    href: '/',
  },
  {
    title: 'العملاء',
    icon: Users,
    href: '/customers',
    roles: ['admin', 'sales'],
  },
  {
    title: 'المنتجات',
    icon: Package,
    href: '/products',
    roles: ['admin', 'warehouse'],
  },
  {
    title: 'الفواتير',
    icon: Receipt,
    href: '/invoices',
    roles: ['admin', 'sales', 'accountant'],
  },
];

// قائمة الأدمن
export const adminNavItems: NavItem[] = [
  {
    title: 'لوحة الإدارة',
    icon: LayoutDashboard,
    href: '/admin/dashboard',
    roles: ['admin'],
  },
  {
    title: 'إدارة المرفقات',
    icon: Paperclip,
    href: '/attachments',
    roles: ['admin'],
  },
  {
    title: 'إدارة الأدوار',
    icon: Shield,
    href: '/admin/roles',
    roles: ['admin'],
  },
  {
    title: 'إدارة الصلاحيات',
    icon: Shield,
    href: '/admin/permissions',
    roles: ['admin'],
  },
  {
    title: 'تخصيص الأقسام',
    icon: Settings,
    href: '/admin/customizations',
    roles: ['admin'],
  },
  {
    title: 'إدارة المستخدمين',
    icon: Users,
    href: '/admin/users',
    roles: ['admin'],
  },
  {
    title: 'سجل النشاطات',
    icon: History,
    href: '/admin/activity-log',
    roles: ['admin'],
  },
  {
    title: 'الحدود المالية',
    icon: CreditCard,
    href: '/admin/role-limits',
    roles: ['admin'],
  },
  {
    title: 'النسخ الاحتياطي',
    icon: Warehouse,
    href: '/settings?tab=backup',
    roles: ['admin'],
  },
  {
    title: 'إعدادات النظام',
    icon: Settings,
    href: '/settings?tab=company',
    roles: ['admin'],
  },
  {
    title: 'إدارة الشركات',
    icon: Building2,
    href: '/admin/tenants',
    roles: ['admin'],
  },
  {
    title: 'سلسلة الموافقات',
    icon: CheckCircle,
    href: '/admin/approval-chains',
    roles: ['admin'],
  },
  {
    title: 'مقاييس الأداء',
    icon: Activity,
    href: '/admin/metrics',
    roles: ['admin'],
  },
  {
    title: 'المعرفة الهندسية',
    icon: BookOpen,
    href: '/admin/knowledge',
    roles: ['admin'],
  },
  {
    title: 'قواعد فصل المهام',
    icon: AlertTriangle,
    href: '/admin/sod-rules',
    roles: ['admin'],
  },
];

// خريطة المسارات للـ Breadcrumb
export const routeLabels: Record<string, string> = {
  '/': 'لوحة التحكم',
  '/customers': 'العملاء',
  '/products': 'المنتجات',
  '/categories': 'التصنيفات',
  '/quotations': 'عروض الأسعار',
  '/sales-orders': 'أوامر البيع',
  '/invoices': 'الفواتير',
  '/payments': 'التحصيل',
  '/inventory': 'المخزون',
  '/suppliers': 'الموردين',
  '/supplier-payments': 'مدفوعات الموردين',
  '/purchase-orders': 'أوامر الشراء',
  '/employees': 'الموظفين',
  '/reports': 'التقارير',
  '/notifications': 'الإشعارات',
  '/tasks': 'المهام',
  '/sync': 'حالة المزامنة',
  '/settings': 'الإعدادات',
  '/search': 'البحث',
  '/attachments': 'إدارة المرفقات',
  '/treasury': 'الخزينة',
  '/expenses': 'المصروفات',
  '/expense-categories': 'تصنيفات المصروفات',
  '/accounting/chart-of-accounts': 'شجرة الحسابات',
  '/accounting/journals': 'القيود اليومية',
  '/admin/roles': 'إدارة الأدوار',
  '/admin/permissions': 'إدارة الصلاحيات',
  '/admin/customizations': 'تخصيص الأقسام',
  '/admin/users': 'إدارة المستخدمين',
  '/admin/dashboard': 'لوحة الإدارة',
  '/admin/activity-log': 'سجل النشاطات',
  '/admin/role-limits': 'الحدود المالية',
  '/admin/backup': 'النسخ الاحتياطي',
  '/admin/export-templates': 'قوالب التصدير',
  '/admin/approval-chains': 'سلسلة الموافقات',
  '/admin/metrics': 'مقاييس الأداء',
  '/admin/knowledge': 'المعرفة الهندسية',
  '/admin/knowledge/integrity': 'سلامة الروابط',
  '/admin/sod-rules': 'قواعد فصل المهام',
  '/admin/tenants': 'إدارة الشركات',
  '/approvals': 'طلبات الموافقة',
};

export function getRouteLabel(path: string): string {
  // Check exact match first
  if (routeLabels[path]) return routeLabels[path];
  
  // Check for dynamic routes
  const segments = path.split('/').filter(Boolean);
  if (segments.length >= 2) {
    const basePath = '/' + segments[0];
    if (routeLabels[basePath]) {
      return 'تفاصيل ' + routeLabels[basePath];
    }
  }
  
  return path;
}
