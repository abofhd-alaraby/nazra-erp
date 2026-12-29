import {
  Store,
  ShoppingCart,
  Users,
  FileText,
  Receipt,
  RotateCcw,
  BanknoteArrowDown,
  Truck,
  Package,
  FolderTree,
  ArrowLeftRight,
  Warehouse,
  ClipboardList,
  PackageCheck,
  PackageMinus,
  DollarSign,
  Wallet,
  Landmark,
  BookOpen,
  TrendingUp,
  Briefcase,
  CalendarCheck,
  CheckSquare,
  Bell,
  BarChart3,
  RefreshCw,
  Settings,
  BanknoteArrowUp,
} from "@/ui/icons";

/**
 * The one navigation tree for the app shell.
 *
 * The desktop sidebar and the mobile drawer both read this file, so an item is
 * added, renamed, re-ordered or re-iconed in exactly one place. Anything that
 * genuinely differs between the two surfaces today is carried as an explicit
 * override on the item (`desktopOnly`, `hrefMobile`, `iconMobile`) instead of a
 * second copy of the tree.
 *
 * Two things stay per-surface on purpose, because they are presentation and not
 * structure: the badge colour for a `countKey` (the sidebar speaks semantic
 * tokens, the drawer speaks Tailwind classes) and the permission filter (the
 * sidebar resolves `section` through the database, the drawer filters by role).
 */

export type NavPlatform = "desktop" | "mobile";

export interface NavLeaf {
  title: string;
  icon: React.ElementType;
  href: string;
  /** Where the mobile drawer points, when it differs from the sidebar. */
  hrefMobile?: string;
  /** What the mobile drawer draws, when it differs from the sidebar. */
  iconMobile?: React.ElementType;
  roles?: string[];
  /** Permission section key; the sidebar resolves it through useSectionAccess. */
  section?: string;
  countKey?: string;
  /** Present on the desktop sidebar only, as it is today. */
  desktopOnly?: boolean;
}

export interface NavGroup {
  id: string;
  title: string;
  icon: React.ElementType;
  iconMobile?: React.ElementType;
  color: string;
  bgColor: string;
  items: NavLeaf[];
}

// Section icon colours for visual distinction
export const sectionIconColors = {
  sales: {
    icon: "text-blue-600 dark:text-blue-400",
    bg: "bg-blue-500/10",
    hover: "hover:bg-blue-500/20",
  },
  inventory: {
    icon: "text-emerald-600 dark:text-emerald-400",
    bg: "bg-emerald-500/10",
    hover: "hover:bg-emerald-500/20",
  },
  finance: {
    icon: "text-orange-600 dark:text-orange-400",
    bg: "bg-orange-500/10",
    hover: "hover:bg-orange-500/20",
  },
  system: {
    icon: "text-slate-600 dark:text-slate-400",
    bg: "bg-slate-500/10",
    hover: "hover:bg-slate-500/20",
  },
};

export const navTree: NavGroup[] = [
  {
    id: "sales",
    title: "المبيعات والعملاء",
    icon: Store,
    iconMobile: ShoppingCart,
    color: sectionIconColors.sales.icon,
    bgColor: sectionIconColors.sales.bg,
    items: [
      {
        title: "العملاء",
        icon: Users,
        href: "/customers",
        section: "customers",
        roles: ["admin", "sales"],
      },
      {
        title: "عروض الأسعار",
        icon: FileText,
        href: "/quotes",
        hrefMobile: "/quotations",
        section: "sales_orders",
        roles: ["admin", "sales"],
        countKey: "pendingQuotations",
      },
      {
        title: "أوامر البيع",
        icon: Store,
        iconMobile: ShoppingCart,
        href: "/sales-orders",
        section: "sales_orders",
        roles: ["admin", "sales"],
        countKey: "pendingSalesOrders",
      },
      {
        title: "الفواتير",
        icon: Receipt,
        href: "/invoices",
        section: "invoices",
        roles: ["admin", "sales", "accountant"],
        countKey: "pendingInvoices",
      },
      {
        title: "المرتجعات",
        icon: RotateCcw,
        href: "/credit-notes",
        section: "invoices",
        roles: ["admin", "sales", "accountant"],
        desktopOnly: true,
      },
      {
        title: "التحصيل",
        icon: BanknoteArrowDown,
        href: "/payments",
        section: "payments",
        roles: ["admin", "accountant"],
      },
      {
        title: "مسار الدورة",
        icon: Truck,
        href: "/sales-pipeline",
        section: "sales_orders",
        roles: ["admin", "sales"],
        desktopOnly: true,
      },
    ],
  },
  {
    id: "inventory",
    title: "المخزون والمشتريات",
    icon: Warehouse,
    color: sectionIconColors.inventory.icon,
    bgColor: sectionIconColors.inventory.bg,
    items: [
      {
        title: "المنتجات",
        icon: Package,
        href: "/products",
        section: "products",
        roles: ["admin", "warehouse"],
      },
      {
        title: "التصنيفات",
        icon: FolderTree,
        href: "/categories",
        section: "inventory",
        roles: ["admin", "warehouse"],
      },
      {
        title: "قوائم الأسعار",
        icon: ArrowLeftRight,
        href: "/price-lists",
        section: "products",
        roles: ["admin", "sales"],
        desktopOnly: true,
      },
      {
        title: "المخزون",
        icon: Warehouse,
        href: "/inventory",
        section: "inventory",
        roles: ["admin", "warehouse"],
        countKey: "lowStockAlerts",
      },
      {
        title: "الموردين",
        icon: Truck,
        href: "/suppliers",
        section: "suppliers",
        roles: ["admin", "warehouse"],
      },
      {
        title: "أوامر الشراء",
        icon: ClipboardList,
        href: "/purchase-orders",
        section: "purchase_orders",
        roles: ["admin", "warehouse"],
        countKey: "pendingPurchaseOrders",
      },
      {
        title: "إيصالات استلام",
        icon: PackageCheck,
        href: "/goods-receipts",
        section: "inventory",
        roles: ["admin", "warehouse"],
        desktopOnly: true,
      },
      {
        title: "إذونات تسليم",
        icon: PackageMinus,
        href: "/delivery-notes",
        section: "inventory",
        roles: ["admin", "warehouse", "sales"],
        desktopOnly: true,
      },
      {
        title: "فواتير المشتريات",
        icon: FileText,
        href: "/purchase-invoices",
        section: "purchase_orders",
        roles: ["admin", "warehouse", "accountant"],
        desktopOnly: true,
      },
    ],
  },
  {
    id: "finance",
    title: "المالية",
    icon: DollarSign,
    color: sectionIconColors.finance.icon,
    bgColor: sectionIconColors.finance.bg,
    items: [
      {
        title: "الخزينة",
        icon: Wallet,
        href: "/treasury",
        section: "treasury",
        roles: ["admin", "accountant"],
      },
      {
        title: "المصروفات",
        icon: Receipt,
        href: "/expenses",
        section: "expenses",
        roles: ["admin", "accountant"],
      },
      {
        title: "مدفوعات الموردين",
        icon: BanknoteArrowUp,
        href: "/supplier-payments",
        section: "suppliers",
        roles: ["admin", "accountant"],
      },
      {
        title: "التحصيلات",
        icon: Landmark,
        href: "/collections",
        section: "payments",
        roles: ["admin", "accountant"],
        desktopOnly: true,
      },
      {
        title: "دليل الحسابات",
        icon: BookOpen,
        href: "/accounting/chart-of-accounts",
        section: "accounting",
        roles: ["admin", "accountant"],
        desktopOnly: true,
      },
      {
        title: "القيود اليومية",
        icon: FileText,
        href: "/accounting/journals",
        section: "accounting",
        roles: ["admin", "accountant"],
        desktopOnly: true,
      },
      {
        title: "سجل الترحيل المحاسبي",
        icon: BookOpen,
        href: "/accounting/posting-log",
        section: "accounting",
        roles: ["admin", "accountant"],
        desktopOnly: true,
      },
      {
        title: "التقارير",
        icon: BarChart3,
        href: "/reports",
        section: "reports",
        roles: ["admin", "accountant"],
      },
      {
        title: "تقارير المبيعات",
        icon: TrendingUp,
        href: "/reports/sales",
        roles: ["admin", "accountant", "sales"],
        desktopOnly: true,
      },
      {
        title: "تقرير المرتجعات",
        icon: RotateCcw,
        href: "/reports/returns",
        roles: ["admin", "accountant", "sales"],
        desktopOnly: true,
      },
      {
        title: "مؤشرات الأداء",
        icon: ArrowLeftRight,
        href: "/kpis",
        roles: ["admin", "accountant"],
        desktopOnly: true,
      },
    ],
  },
  {
    id: "system",
    title: "النظام",
    icon: Settings,
    color: sectionIconColors.system.icon,
    bgColor: sectionIconColors.system.bg,
    items: [
      {
        title: "الموظفين",
        icon: Briefcase,
        href: "/employees",
        section: "employees",
        roles: ["admin", "hr"],
      },
      {
        title: "الحضور والانصراف",
        icon: CalendarCheck,
        href: "/attendance",
        section: "attendance",
        roles: ["admin", "hr"],
        desktopOnly: true,
      },
      {
        title: "المهام",
        icon: CheckSquare,
        href: "/tasks",
        countKey: "openTasks",
      },
      {
        title: "الإشعارات",
        icon: Bell,
        href: "/notifications",
        countKey: "unreadNotifications",
      },
      { title: "حالة المزامنة", icon: RefreshCw, href: "/sync" },
      { title: "الإعدادات", icon: Settings, href: "/settings" },
    ],
  },
];

/**
 * The tree as one surface renders it: the mobile drawer drops `desktopOnly`
 * items and applies the mobile href/icon overrides; the desktop sidebar takes
 * the tree as written.
 */
export function sectionsFor(platform: NavPlatform): NavGroup[] {
  const mobile = platform === "mobile";
  return navTree.map((group) => ({
    ...group,
    icon: mobile ? (group.iconMobile ?? group.icon) : group.icon,
    items: group.items
      .filter((item) => (mobile ? !item.desktopOnly : true))
      .map((item) => ({
        ...item,
        icon: mobile ? (item.iconMobile ?? item.icon) : item.icon,
        href: mobile ? (item.hrefMobile ?? item.href) : item.href,
      })),
  }));
}
