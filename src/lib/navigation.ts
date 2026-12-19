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

// ألوان الأقسام — كلها توكنز دلالية، فالقسم بيتبع الثيم زي أي عنصر تاني.
// (المفاتيح دي مش مستدعاة في أي شاشة دلوقتي؛ سايبين الشكل زي ما هو لحد ما تتشال أو تتستخدم.)
export const sectionColors = {
  inventory: {
    bg: 'bg-success/10',
    text: 'text-success-text',
    border: 'border-success/20',
    dark: {
      bg: 'dark:bg-success/20',
      text: 'dark:text-success-text',
    }
  },
  sales: {
    bg: 'bg-primary/10',
    text: 'text-primary-text',
    border: 'border-primary/20',
    dark: {
      bg: 'dark:bg-primary/20',
      text: 'dark:text-primary-text',
    }
  },
  reports: {
    bg: 'bg-muted-foreground/10',
    text: 'text-muted-foreground',
    border: 'border-muted-foreground/20',
    dark: {
      bg: 'dark:bg-muted-foreground/15',
      text: 'dark:text-muted-foreground',
    }
  },
  admin: {
    bg: 'bg-violet/10',
    text: 'text-violet-text',
    border: 'border-violet/20',
    dark: {
      bg: 'dark:bg-violet/20',
      text: 'dark:text-violet-text',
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
