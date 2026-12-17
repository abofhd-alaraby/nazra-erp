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
