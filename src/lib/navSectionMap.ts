/**
 * The route inventory — one place that says which guard owns every route.
 *
 * It is read by the page guard (`SectionGuard`), the sidebar filter
 * (`SidebarNavSections`) and `routeInventory.test.ts`, so those three can never
 * disagree about who may open a page.
 *
 * Two rules keep it honest:
 *  - every route resolves to exactly one entry here, by longest prefix;
 *  - a route that resolves to nothing is `unmapped`, and the guard refuses it
 *    (fail closed) instead of letting it through. A new screen therefore has to
 *    be classified before anyone can open it.
 *
 * A section key is a permission section as the database knows it
 * (`my_section_access` / `check_section_permission`). Never invent a key here:
 * a key the database does not return locks the page for everyone but the admin.
 */

export type RouteKind = 'section' | 'open' | 'admin' | 'public';

export interface RouteRule {
  /** Path prefix this rule owns. The longest matching prefix wins. */
  prefix: string;
  kind: RouteKind;
  /** Permission section key. Required when `kind` is 'section'. */
  section?: string;
  /** Match this path exactly instead of as a prefix (root paths only). */
  exact?: boolean;
  /** Why the route is guarded this way, when it is not obvious. */
  note?: string;
}

export const ROUTE_RULES: RouteRule[] = [
  // ── Screens owned by a permission section ────────────────────────────────
  { prefix: '/dashboard', kind: 'section', section: 'dashboard' },
  { prefix: '/customers', kind: 'section', section: 'customers' },
  { prefix: '/quotes', kind: 'section', section: 'sales_orders' },
  { prefix: '/quotations', kind: 'section', section: 'sales_orders', note: 'same screen as /quotes; the mobile drawer links here' },
  { prefix: '/sales-orders', kind: 'section', section: 'sales_orders' },
  { prefix: '/sales-pipeline', kind: 'section', section: 'sales_orders' },
  { prefix: '/invoices', kind: 'section', section: 'invoices' },
  { prefix: '/credit-notes', kind: 'section', section: 'invoices' },
  { prefix: '/returns', kind: 'section', section: 'invoices', note: 'redirects to /credit-notes' },
  { prefix: '/payments', kind: 'section', section: 'payments' },
  { prefix: '/collections', kind: 'section', section: 'payments' },
  { prefix: '/products', kind: 'section', section: 'products' },
  { prefix: '/categories', kind: 'section', section: 'products' },
  { prefix: '/price-lists', kind: 'section', section: 'products' },
  { prefix: '/inventory', kind: 'section', section: 'inventory' },
  { prefix: '/goods-receipts', kind: 'section', section: 'inventory' },
  { prefix: '/delivery-notes', kind: 'section', section: 'inventory' },
  { prefix: '/suppliers', kind: 'section', section: 'suppliers' },
  { prefix: '/supplier-payments', kind: 'section', section: 'suppliers' },
  { prefix: '/purchase-orders', kind: 'section', section: 'purchase_orders' },
  { prefix: '/purchase-invoices', kind: 'section', section: 'purchase_orders' },
  { prefix: '/treasury', kind: 'section', section: 'treasury' },
  { prefix: '/expenses', kind: 'section', section: 'expenses' },
  { prefix: '/expense-categories', kind: 'section', section: 'expenses' },
  { prefix: '/accounting', kind: 'section', section: 'accounting' },
  { prefix: '/reports', kind: 'section', section: 'reports' },
  { prefix: '/kpis', kind: 'section', section: 'reports' },
  { prefix: '/employees', kind: 'section', section: 'employees' },
  { prefix: '/attendance', kind: 'section', section: 'attendance' },
  { prefix: '/tasks', kind: 'section', section: 'tasks' },
  { prefix: '/settings', kind: 'section', section: 'settings' },

  // ── Admin only, whatever the permission table says ───────────────────────
  { prefix: '/admin', kind: 'admin' },

  // ── Open to any signed-in user: no section key, and the data behind the
  //    page is scoped by RLS to the caller ──────────────────────────────────
  { prefix: '/profile', kind: 'open', note: "the caller's own profile" },
  { prefix: '/notifications', kind: 'open', note: "the caller's own notifications" },
  { prefix: '/search', kind: 'open', note: 'global search; every row comes back through RLS' },
  { prefix: '/attachments', kind: 'open', note: 'reads the attachments table directly, so the database decides which files come back' },
  { prefix: '/open-file', kind: 'open', note: 'opens one attachment by id; the storage policy decides' },
  { prefix: '/share-target', kind: 'open', note: 'PWA share target; forwards the shared file' },
  { prefix: '/sync', kind: 'open', note: "sync status for the caller's own device" },
  { prefix: '/install', kind: 'open', note: 'PWA install instructions' },
  { prefix: '/protocol', kind: 'open', note: 'protocol handler for mailto/tel style links' },
  { prefix: '/design-system', kind: 'open', note: 'internal component reference; no company data' },
  { prefix: '/approvals', kind: 'open', note: 'the approval inbox spans several sections; the list is RLS-scoped to requester and approver, and acting on a request is authorised by the database' },

  // ── Outside the app shell: each one carries its own gate ─────────────────
  { prefix: '/', kind: 'public', exact: true, note: 'root: redirects to /dashboard or /auth' },
  { prefix: '/index', kind: 'public', exact: true, note: 'legacy root alias' },
  { prefix: '/auth', kind: 'public', note: 'sign-in' },
  { prefix: '/forgot-password', kind: 'public' },
  { prefix: '/reset-password', kind: 'public' },
  { prefix: '/landing', kind: 'public' },
  { prefix: '/platform', kind: 'public', note: 'platform admin area; PlatformLayout redirects to /platform/auth and shows a denial card unless usePlatformAdmin says yes' },
  { prefix: '/dev', kind: 'public', note: 'dev-only diagnostics; each route renders NotFound outside a dev build' },
  { prefix: '/__dev__', kind: 'public', note: 'dev-only render harness; renders nothing outside a dev build' },
  { prefix: '/__integration__', kind: 'public', note: 'dev-only integration harness; renders NotFound outside a dev build' },
  { prefix: '/.lovable', kind: 'public', note: 'Lovable OAuth consent screen; the integration is switched off, kept so old links do not 404' },
];

export type RouteClassification =
  | { kind: 'section'; section: string; rule: RouteRule }
  | { kind: 'open'; rule: RouteRule }
  | { kind: 'admin'; rule: RouteRule }
  | { kind: 'public'; rule: RouteRule }
  | { kind: 'unmapped'; path: string };

/** Path as the inventory sees it: no query, no hash, no trailing slash. */
export function normalizePath(pathname: string): string {
  const path = (pathname || '/').split('?')[0].split('#')[0];
  return path.replace(/\/+$/, '') || '/';
}

function ruleMatches(rule: RouteRule, path: string): boolean {
  if (rule.exact) return path === rule.prefix;
  return path === rule.prefix || path.startsWith(`${rule.prefix}/`);
}

/**
 * Which guard owns this path. `unmapped` means the path is in no rule at all —
 * the guard refuses it, and `routeInventory.test.ts` fails on it.
 */
export function classifyRoute(pathname: string): RouteClassification {
  const path = normalizePath(pathname);
  let best: RouteRule | null = null;
  for (const rule of ROUTE_RULES) {
    if (!ruleMatches(rule, path)) continue;
    if (!best || rule.prefix.length > best.prefix.length) best = rule;
  }
  if (!best) return { kind: 'unmapped', path };
  switch (best.kind) {
    case 'section':
      // A section rule without a key is a bug in this file, not a permission.
      return best.section ? { kind: 'section', section: best.section, rule: best } : { kind: 'unmapped', path };
    case 'open':
      return { kind: 'open', rule: best };
    case 'admin':
      return { kind: 'admin', rule: best };
    case 'public':
      return { kind: 'public', rule: best };
  }
}

export type RouteAccessState = 'loading' | 'allowed' | 'forbidden' | 'unmapped';

export interface RouteAccessInput {
  path: string;
  userRole: string | null;
  /** True while the caller's section permissions are still loading. */
  permissionsLoading: boolean;
  canView: (section: string) => boolean;
}

export interface RouteAccessResult {
  state: RouteAccessState;
  classification: RouteClassification;
}

/**
 * The guard's decision for one path, as a pure function so the three states
 * (loading / refused / allowed) can be tested without a browser.
 */
export function resolveRouteAccess({
  path,
  userRole,
  permissionsLoading,
  canView,
}: RouteAccessInput): RouteAccessResult {
  const classification = classifyRoute(path);
  switch (classification.kind) {
    case 'unmapped':
      return { state: 'unmapped', classification };
    case 'admin':
      return { state: userRole === 'admin' ? 'allowed' : 'forbidden', classification };
    case 'section':
      if (permissionsLoading) return { state: 'loading', classification };
      return { state: canView(classification.section) ? 'allowed' : 'forbidden', classification };
    case 'open':
    case 'public':
      return { state: 'allowed', classification };
  }
}

/** Section rules as `prefix -> section`, kept for callers that only need the key. */
export const PATH_SECTION_MAP: Array<{ prefix: string; section: string }> = ROUTE_RULES.filter(
  (rule): rule is RouteRule & { section: string } => rule.kind === 'section' && !!rule.section
).map((rule) => ({ prefix: rule.prefix, section: rule.section }));

/** Section that owns a path, or null when the path is not section-owned. */
export function sectionForPath(pathname: string): string | null {
  const classification = classifyRoute(pathname);
  return classification.kind === 'section' ? classification.section : null;
}

/** Sections that are restricted to admins, whatever the permission table says. */
export const ADMIN_ONLY_PREFIXES = ROUTE_RULES.filter((rule) => rule.kind === 'admin').map((rule) => rule.prefix);
