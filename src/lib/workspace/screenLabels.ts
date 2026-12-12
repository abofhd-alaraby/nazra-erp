/**
 * Arabic screen names for the tabs bar (unified tabs plan, phase 2).
 *
 * The names come from the app's own wording, in this order: the shared route
 * map, the sidebar and admin navigation, and the page's own heading. A tab must
 * never show a raw path, so `screenLabel` always answers with a name.
 *
 * A new route without an entry here still gets a readable word (dashes become
 * spaces) and its parent screen's name for detail routes; the test walks every
 * route file so a missing name is caught instead of reaching the user.
 */
const ROUTE_LABELS: Record<string, string> = {
  "/": "لوحة التحكم",
  "/accounting": "المحاسبة",
  "/accounting/chart-of-accounts": "شجرة الحسابات",
  "/accounting/journals": "القيود اليومية",
  "/accounting/posting-log": "سجل الترحيل المحاسبي",
  "/admin": "الإدارة",
  "/admin/activity-log": "سجل النشاطات",
  "/admin/approval-chains": "سلسلة الموافقات",
  "/admin/audit-trail": "سجل التدقيق الشامل",
  "/admin/backup": "النسخ الاحتياطي",
  "/admin/customizations": "تخصيص الأقسام",
  "/admin/dashboard": "لوحة الإدارة",
  "/admin/dispatcher-batches": "مقاييس Event Dispatcher",
  "/admin/domain-events": "أحداث النظام (Domain Events)",
  "/admin/export-templates": "قوالب التصدير",
  "/admin/knowledge": "المعرفة الهندسية",
  "/admin/knowledge/integrity": "سلامة الروابط",
  "/admin/knowledge/matrix": "مصفوفة الحالات",
  "/admin/metrics": "مقاييس الأداء",
  "/admin/permissions": "إدارة الصلاحيات",
  "/admin/role-limits": "الحدود المالية",
  "/admin/roles": "إدارة الأدوار",
  "/admin/sod-rules": "قواعد فصل المهام",
  "/admin/tenants": "إدارة الشركات",
  "/admin/user-management": "إدارة المستخدمين والصلاحيات",
  "/admin/user-permissions/$userId": "صلاحيات المستخدم",
  "/admin/users": "إدارة المستخدمين",
  "/approvals": "طلبات الموافقة",
  "/attachments": "إدارة المرفقات",
  "/attendance": "الحضور والانصراف",
  "/categories": "التصنيفات",
  "/collections": "التحصيلات",
  "/credit-notes": "إشعارات دائنة",
  "/customers": "العملاء",
  "/dashboard": "لوحة التحكم",
  "/delivery-notes": "إذون التسليم",
  "/employees": "الموظفين",
  "/employees/$id": "ملف الموظف",
  "/expense-categories": "تصنيفات المصروفات",
  "/expenses": "المصروفات",
  "/goods-receipts": "إذون الاستلام",
  "/install": "تثبيت التطبيق",
  "/inventory": "المخزون",
  "/invoices": "الفواتير",
  "/kpis": "مؤشرات الأداء",
  "/notifications": "الإشعارات",
  "/open-file": "فتح ملف",
  "/payments": "التحصيل",
  "/price-lists": "قوائم الأسعار",
  "/products": "المنتجات",
  "/profile": "الإعدادات",
  "/protocol": "معالجة الروابط",
  "/purchase-invoices": "فواتير المشتريات",
  "/purchase-invoices/approvals": "اعتماد فواتير المشتريات",
  "/purchase-orders": "أوامر الشراء",
  "/quotations": "عروض الأسعار",
  "/quotes": "عروض الأسعار",
  "/quotes/new": "عرض سعر جديد",
  "/reports": "التقارير",
  "/reports/returns": "تقرير المرتجعات",
  "/reports/sales": "تقارير المبيعات",
  "/returns": "المرتجعات",
  "/sales-orders": "أوامر البيع",
  "/sales-pipeline": "مسار البيع",
  "/search": "البحث",
  "/settings": "الإعدادات",
  "/settings/alerts": "إعدادات التنبيهات",
  "/share-target": "محتوى مشارك",
  "/supplier-payments": "مدفوعات الموردين",
  "/suppliers": "الموردين",
  "/sync": "حالة المزامنة",
  "/tasks": "المهام",
  "/treasury": "الخزينة",
};

/** The screen name for a pathname; detail routes fall back to their parent screen. */
export function screenLabel(pathname: string): string {
  const clean = pathname.replace(/\/+$/, "") || "/";
  const direct = ROUTE_LABELS[clean];
  if (direct) return direct;

  let path = clean;
  while (path.includes("/", 1)) {
    path = path.slice(0, path.lastIndexOf("/")) || "/";
    const parent = ROUTE_LABELS[path];
    if (parent) return parent;
  }

  const last = clean.split("/").filter(Boolean).pop() ?? "";
  const word = last.replace(/[-_]+/g, " ").trim();
  return word && !word.startsWith("$") ? word : "شاشة";
}
