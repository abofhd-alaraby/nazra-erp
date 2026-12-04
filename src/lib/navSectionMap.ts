/**
 * Page -> section map. One place that says which permission section owns a
 * route, used by both the page guard (SectionGuard) and the sidebar filter, so
 * the two can never disagree about who sees what.
 */
export const PATH_SECTION_MAP: Array<{ prefix: string; section: string }> = [
  { prefix: '/dashboard', section: 'dashboard' },
  { prefix: '/customers', section: 'customers' },
  { prefix: '/quotes', section: 'sales_orders' },
  { prefix: '/sales-orders', section: 'sales_orders' },
  { prefix: '/sales-pipeline', section: 'sales_orders' },
  { prefix: '/invoices', section: 'invoices' },
  { prefix: '/credit-notes', section: 'invoices' },
  { prefix: '/payments', section: 'payments' },
  { prefix: '/collections', section: 'payments' },
  { prefix: '/products', section: 'products' },
  { prefix: '/categories', section: 'products' },
  { prefix: '/price-lists', section: 'products' },
  { prefix: '/inventory', section: 'inventory' },
  { prefix: '/suppliers', section: 'suppliers' },
  { prefix: '/supplier-payments', section: 'suppliers' },
  { prefix: '/purchase-orders', section: 'purchase_orders' },
  { prefix: '/purchase-invoices', section: 'purchase_orders' },
  { prefix: '/goods-receipts', section: 'inventory' },
  { prefix: '/delivery-notes', section: 'inventory' },
  { prefix: '/treasury', section: 'treasury' },
  { prefix: '/expenses', section: 'expenses' },
  { prefix: '/expense-categories', section: 'expenses' },
  { prefix: '/accounting', section: 'accounting' },
  { prefix: '/reports', section: 'reports' },
  { prefix: '/kpis', section: 'reports' },
  { prefix: '/employees', section: 'employees' },
  { prefix: '/attendance', section: 'attendance' },
  { prefix: '/tasks', section: 'tasks' },
  { prefix: '/settings', section: 'settings' },
];

/** Section that owns a path, or null for pages that are open to any signed-in user. */
export function sectionForPath(pathname: string): string | null {
  const path = pathname.split('?')[0].replace(/\/+$/, '') || '/';
  let best: { prefix: string; section: string } | null = null;
  for (const entry of PATH_SECTION_MAP) {
    if (path === entry.prefix || path.startsWith(entry.prefix + '/')) {
      if (!best || entry.prefix.length > best.prefix.length) best = entry;
    }
  }
  return best ? best.section : null;
}

/** Sections that are restricted to admins, whatever the permission table says. */
export const ADMIN_ONLY_PREFIXES = ['/admin'];
