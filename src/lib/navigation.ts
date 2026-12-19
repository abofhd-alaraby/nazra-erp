export interface NavItem {
  title: string;
  icon: React.ElementType;
  href: string;
  roles?: string[];
  color?: string;
  children?: NavItem[];
}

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
