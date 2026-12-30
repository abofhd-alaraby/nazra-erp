/**
 * The route inventory — one place that says which guard owns every route.
 *
 * It is read by the page guard (`SectionGuard`), the sidebar filter
 * (`SidebarNavSections`) and `routeInventory.test.ts`, so those three can never
 * disagree about who may open a page.
 *
 * Two rules keep it honest:
 *  - every route resolves to exactly one entry here, by longest prefix (an
 *    exact rule beats a prefix rule of the same length);
 *  - a route that resolves to nothing is `unmapped`, and the guard refuses it
 *    (fail closed) instead of letting it through. A new screen therefore has to
 *    be classified before anyone can open it.
 *
 * A section key is a permission section as the database knows it — the 18 keys
 * in `src/lib/permissions/sections.ts`, which mirror
 * `public.role_section_permissions.section`. Never invent a key here: a key the
 * database does not return locks the page for everyone but the admin. And give
 * the screen the key the database itself checks on its data: the legacy
 * quotation screen reads `quotations`, the unified quotes stack reads
 * `quote_items` under `sales_orders`, and swapping those would open a page
 * whose queries the database refuses.
 */

export type RouteKind = "section" | "open" | "admin" | "public" | "redirect";

export interface RouteRule {
  /** Path prefix this rule owns. The longest matching prefix wins. */
  prefix: string;
  kind: RouteKind;
  /** Permission section key. Required when `kind` is 'section'. */
  section?: string;
  /** Where the route sends the visitor. Required when `kind` is 'redirect'. */
  to?: string;
  /** Match this path exactly instead of as a prefix. */
  exact?: boolean;
  /** Why the route is guarded this way, when it is not obvious. */
  note?: string;
}

export const ROUTE_RULES: RouteRule[] = [
  // Demo route for the platform companies screen: outside the app shell, no auth,
  // renders the same component with fixture rows. Added with the H02/H04 screen.
  { prefix: "/companies-demo", kind: "public" },
  // ── Screens owned by a permission section ────────────────────────────────
  { prefix: "/dashboard", kind: "section", section: "dashboard" },
  { prefix: "/customers", kind: "section", section: "customers" },
  {
    prefix: "/quotes",
    kind: "section",
    section: "sales_orders",
    note: "the unified quotes list; reads quotes + quote_items, and the database gates quote_items on sales_orders",
  },
  {
    prefix: "/sales-orders",
    kind: "section",
    section: "sales_orders",
    note: "sales orders; reads the sales_orders tables, gated on sales_orders",
  },
  { prefix: "/sales-pipeline", kind: "section", section: "sales_orders" },
  { prefix: "/invoices", kind: "section", section: "invoices" },
  {
    prefix: "/credit-notes",
    kind: "section",
    section: "invoices",
    note: "reads credit_notes; there is no credit_notes key, the database gates them on invoices",
  },
  { prefix: "/payments", kind: "section", section: "payments" },
  { prefix: "/collections", kind: "section", section: "payments" },
  { prefix: "/products", kind: "section", section: "products" },
  { prefix: "/categories", kind: "section", section: "products" },
  { prefix: "/price-lists", kind: "section", section: "products" },
  { prefix: "/inventory", kind: "section", section: "inventory" },
  { prefix: "/goods-receipts", kind: "section", section: "inventory" },
  { prefix: "/delivery-notes", kind: "section", section: "inventory" },
  { prefix: "/suppliers", kind: "section", section: "suppliers" },
  { prefix: "/supplier-payments", kind: "section", section: "suppliers" },
  { prefix: "/purchase-orders", kind: "section", section: "purchase_orders" },
  { prefix: "/purchase-invoices", kind: "section", section: "purchase_orders" },
  { prefix: "/treasury", kind: "section", section: "treasury" },
  { prefix: "/expenses", kind: "section", section: "expenses" },
  { prefix: "/expense-categories", kind: "section", section: "expenses" },
  { prefix: "/accounting", kind: "section", section: "accounting" },
  { prefix: "/reports", kind: "section", section: "reports" },
  { prefix: "/kpis", kind: "section", section: "reports" },
  { prefix: "/employees", kind: "section", section: "employees" },
  { prefix: "/attendance", kind: "section", section: "attendance" },
  { prefix: "/tasks", kind: "section", section: "tasks" },
  { prefix: "/settings", kind: "section", section: "settings" },

  // ── Admin only, whatever the permission table says ───────────────────────
  { prefix: "/admin", kind: "admin" },

  // ── Open to any signed-in user: no section key, and the data behind the
  //    page is scoped by RLS to the caller ──────────────────────────────────
  { prefix: "/profile", kind: "open", note: "the caller's own profile" },
  {
    prefix: "/notifications",
    kind: "open",
    note: "the caller's own notifications",
  },
  {
    prefix: "/search",
    kind: "open",
    note: "global search; every row comes back through RLS",
  },
  {
    prefix: "/attachments",
    kind: "open",
    note: "reads the attachments table directly, so the database decides which files come back",
  },
  {
    prefix: "/open-file",
    kind: "open",
    note: "opens one attachment by id; the storage policy decides",
  },
  {
    prefix: "/share-target",
    kind: "open",
    note: "PWA share target; forwards the shared file",
  },
  {
    prefix: "/sync",
    kind: "open",
    note: "sync status for the caller's own device",
  },
  { prefix: "/install", kind: "open", note: "PWA install instructions" },
  {
    prefix: "/protocol",
    kind: "open",
    note: "protocol handler for mailto/tel style links",
  },
  {
    prefix: "/design-system",
    kind: "open",
    note: "internal component reference; no company data",
  },
  {
    prefix: "/approvals",
    kind: "open",
    note: "the approval inbox spans several sections; the list is RLS-scoped to requester and approver, and acting on a request is authorised by the database",
  },

  // ── Redirects: the route renders nothing, so it carries no gate of its
  //    own. The destination applies its own rule after the jump ─────────────
  {
    prefix: "/returns",
    kind: "redirect",
    to: "/credit-notes",
    note: "old bookmarks for the returns screen; /credit-notes owns it",
  },
  {
    prefix: "/quotations",
    kind: "redirect",
    to: "/quotes",
    exact: true,
    note: "the legacy quotations list is retired; the quotes stack at /quotes owns the list",
  },
  {
    prefix: "/quotations",
    kind: "section",
    section: "quotations",
    note: "legacy quotation detail; reads quotations + quotation_items, which the database gates on the quotations key",
  },

  // ── Outside the app shell: each one carries its own gate ─────────────────
  {
    prefix: "/",
    kind: "public",
    exact: true,
    note: "root: redirects to /dashboard or /auth",
  },
  { prefix: "/index", kind: "public", exact: true, note: "legacy root alias" },
  { prefix: "/auth", kind: "public", note: "sign-in" },
  { prefix: "/forgot-password", kind: "public" },
  { prefix: "/reset-password", kind: "public" },
  { prefix: "/landing", kind: "public" },
  {
    prefix: "/platform",
    kind: "public",
    note: "platform admin area; PlatformLayout redirects to /platform/auth and shows a denial card unless usePlatformAdmin says yes",
  },
  {
    prefix: "/dev",
    kind: "public",
    note: "dev-only diagnostics; each route renders NotFound outside a dev build",
  },
  {
    prefix: "/__dev__",
    kind: "public",
    note: "dev-only render harness; renders nothing outside a dev build",
  },
  {
    prefix: "/__integration__",
    kind: "public",
    note: "dev-only integration harness; renders NotFound outside a dev build",
  },
  {
    prefix: "/.lovable",
    kind: "public",
    note: "Lovable OAuth consent screen; the integration is switched off, kept so old links do not 404",
  },
];

export type RouteClassification =
  | { kind: "section"; section: string; rule: RouteRule }
  | { kind: "open"; rule: RouteRule }
  | { kind: "admin"; rule: RouteRule }
  | { kind: "public"; rule: RouteRule }
  | { kind: "redirect"; to: string; rule: RouteRule }
  | { kind: "unmapped"; path: string };

/** Path as the inventory sees it: no query, no hash, no trailing slash. */
export function normalizePath(pathname: string): string {
  const path = (pathname || "/").split("?")[0].split("#")[0];
  return path.replace(/\/+$/, "") || "/";
}

function ruleMatches(rule: RouteRule, path: string): boolean {
  if (rule.exact) return path === rule.prefix;
  return path === rule.prefix || path.startsWith(`${rule.prefix}/`);
}

function ruleBeats(candidate: RouteRule, current: RouteRule | null): boolean {
  if (!current) return true;
  if (candidate.prefix.length !== current.prefix.length)
    return candidate.prefix.length > current.prefix.length;
  // Same length: an exact rule is more specific than a prefix rule.
  return !!candidate.exact && !current.exact;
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
    if (ruleBeats(rule, best)) best = rule;
  }
  if (!best) return { kind: "unmapped", path };
  switch (best.kind) {
    case "section":
      // A section rule without a key is a bug in this file, not a permission.
      return best.section
        ? { kind: "section", section: best.section, rule: best }
        : { kind: "unmapped", path };
    case "open":
      return { kind: "open", rule: best };
    case "admin":
      return { kind: "admin", rule: best };
    case "public":
      return { kind: "public", rule: best };
    case "redirect":
      return { kind: "redirect", to: best.to ?? "/", rule: best };
  }
}

export type RouteAccessState = "loading" | "allowed" | "forbidden" | "unmapped";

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
 * The guard's decision for one path, as a pure function so the states
 * (loading / refused / allowed / unclassified) can be tested without a browser.
 */
export function resolveRouteAccess({
  path,
  userRole,
  permissionsLoading,
  canView,
}: RouteAccessInput): RouteAccessResult {
  const classification = classifyRoute(path);
  switch (classification.kind) {
    case "unmapped":
      return { state: "unmapped", classification };
    case "admin":
      return {
        state: userRole === "admin" ? "allowed" : "forbidden",
        classification,
      };
    case "section":
      if (permissionsLoading) return { state: "loading", classification };
      return {
        state: canView(classification.section) ? "allowed" : "forbidden",
        classification,
      };
    case "open":
    case "public":
    case "redirect":
      return { state: "allowed", classification };
  }
}

/** Section rules as `prefix -> section`, kept for callers that only need the key. */
export const PATH_SECTION_MAP: Array<{ prefix: string; section: string }> =
  ROUTE_RULES.filter(
    (rule): rule is RouteRule & { section: string } =>
      rule.kind === "section" && !!rule.section,
  ).map((rule) => ({ prefix: rule.prefix, section: rule.section }));

/** Section that owns a path, or null when the path is not section-owned. */
export function sectionForPath(pathname: string): string | null {
  const classification = classifyRoute(pathname);
  return classification.kind === "section" ? classification.section : null;
}

/** Sections that are restricted to admins, whatever the permission table says. */
export const ADMIN_ONLY_PREFIXES = ROUTE_RULES.filter(
  (rule) => rule.kind === "admin",
).map((rule) => rule.prefix);
