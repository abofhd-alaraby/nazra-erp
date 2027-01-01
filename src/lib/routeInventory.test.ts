import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";
import {
  ADMIN_ONLY_PREFIXES,
  ROUTE_RULES,
  classifyRoute,
  normalizePath,
  resolveRouteAccess,
  sectionForPath,
} from "./navSectionMap";
import { sectionAllowed, type SectionAccess } from "./sectionAccess";

const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
const routeTreeSource = readFileSync(
  `${repoRoot}/src/routeTree.gen.ts`,
  "utf8",
);
const navTreeSource = readFileSync(`${repoRoot}/src/lib/navTree.ts`, "utf8");

/** Every route path TanStack generates, read from the generated route tree. */
function generatedRoutePaths(): string[] {
  const block =
    /interface FileRoutesByFullPath \{([\s\S]*?)\n\}/.exec(
      routeTreeSource,
    )?.[1] ?? "";
  // Tolerant of both quote styles: this reads generated source, and the
  // generator (or a formatter) may switch quotes without changing the routes.
  return [...block.matchAll(/['"]([^'"]+)['"]: typeof/g)].map((m) => m[1]);
}

/** Every destination the sidebar and the mobile drawer link to. */
function navHrefs(): string[] {
  return [...navTreeSource.matchAll(/href(?:Mobile)?: ['"]([^'"]+)['"]/g)].map(
    (m) => m[1],
  );
}

/**
 * The 18 section keys the database knows — the catalogue in
 * `src/lib/permissions/sections.ts`, which mirrors
 * `public.role_section_permissions.section`. A key outside this list locks the
 * page for everyone but the admin.
 */
const KNOWN_SECTION_KEYS = [
  "dashboard",
  "customers",
  "quotations",
  "sales_orders",
  "invoices",
  "products",
  "inventory",
  "purchase_orders",
  "suppliers",
  "payments",
  "accounting",
  "expenses",
  "treasury",
  "employees",
  "attendance",
  "tasks",
  "reports",
  "settings",
];

/**
 * The 35 routes that used to fall through the guard map: every one of them was
 * reachable by any signed-in user because `can(null)` answered true.
 */
const PREVIOUSLY_UNGUARDED: Array<{
  path: string;
  kind: string;
  section?: string;
  to?: string;
}> = [
  // Inside the app shell, no section key (12 open + 1 detail screen + 2 redirects)
  { path: "/approvals", kind: "open" },
  { path: "/attachments", kind: "open" },
  { path: "/design-system", kind: "open" },
  { path: "/install", kind: "open" },
  { path: "/notifications", kind: "open" },
  { path: "/open-file", kind: "open" },
  { path: "/profile", kind: "open" },
  { path: "/protocol", kind: "open" },
  { path: "/search", kind: "open" },
  { path: "/share-target", kind: "open" },
  { path: "/sync", kind: "open" },
  { path: "/returns", kind: "redirect", to: "/credit-notes" },
  { path: "/quotations/", kind: "redirect", to: "/quotes" },
  { path: "/quotations/$id", kind: "section", section: "quotations" },
  // Outside the app shell, dev-only (3)
  { path: "/dev/pdf-jobs", kind: "public" },
  { path: "/dev/pdf-sandbox", kind: "public" },
  { path: "/dev/pdf-telemetry", kind: "public" },
  // Outside the app shell, own gate or dev-only (18)
  { path: "/", kind: "public" },
  { path: "/index", kind: "public" },
  { path: "/auth", kind: "public" },
  { path: "/forgot-password", kind: "public" },
  { path: "/reset-password", kind: "public" },
  { path: "/landing", kind: "public" },
  { path: "/platform", kind: "public" },
  { path: "/platform/admins", kind: "public" },
  { path: "/platform/billing", kind: "public" },
  { path: "/platform/reports", kind: "public" },
  { path: "/platform/settings", kind: "public" },
  { path: "/platform/auth", kind: "public" },
  { path: "/platform/", kind: "public" },
  { path: "/platform/tenants/$id", kind: "public" },
  { path: "/platform/tenants/", kind: "public" },
  { path: "/.lovable/oauth/consent", kind: "public" },
  { path: "/__dev__/invoice-v5", kind: "public" },
  { path: "/__integration__/ux1e", kind: "public" },
];

describe("route inventory", () => {
  it("classifies every route the router generates", () => {
    const paths = generatedRoutePaths();
    expect(paths.length).toBeGreaterThan(100);
    const unclassified = paths.filter(
      (path) => classifyRoute(path).kind === "unmapped",
    );
    expect(unclassified).toEqual([]);
  });

  it("classifies every sidebar and drawer destination", () => {
    const hrefs = navHrefs();
    expect(hrefs.length).toBeGreaterThan(20);
    const unclassified = hrefs.filter(
      (href) => classifyRoute(href).kind === "unmapped",
    );
    expect(unclassified).toEqual([]);
  });

  it("classifies the 35 routes that used to fall through the map", () => {
    expect(PREVIOUSLY_UNGUARDED).toHaveLength(35);
    for (const route of PREVIOUSLY_UNGUARDED) {
      const classification = classifyRoute(route.path);
      expect(classification.kind, route.path).toBe(route.kind);
      if (route.section) {
        expect(classification, route.path).toMatchObject({
          section: route.section,
        });
      }
      if (route.to) {
        expect(classification, route.path).toMatchObject({ to: route.to });
      }
    }
  });

  it("uses only section keys the database knows", () => {
    for (const rule of ROUTE_RULES) {
      if (rule.kind !== "section") continue;
      expect(rule.section, rule.prefix).toBeTruthy();
      expect(KNOWN_SECTION_KEYS, rule.prefix).toContain(rule.section);
    }
  });

  it("gives every redirect rule a destination", () => {
    for (const rule of ROUTE_RULES) {
      if (rule.kind !== "redirect") continue;
      expect(rule.to, rule.prefix).toBeTruthy();
    }
  });

  it("matches on whole path segments, not on string prefixes", () => {
    expect(classifyRoute("/dashboardx").kind).toBe("unmapped");
    expect(classifyRoute("/invoices-archive").kind).toBe("unmapped");
    expect(classifyRoute("/dashboard").kind).toBe("section");
    expect(classifyRoute("/dashboard/")).toMatchObject({
      kind: "section",
      section: "dashboard",
    });
    expect(classifyRoute("/invoices/42?tab=items")).toMatchObject({
      kind: "section",
      section: "invoices",
    });
  });

  it("prefers the exact rule over the prefix rule of the same path", () => {
    // /quotations itself is the retired list (a redirect); a quotation id is a screen.
    expect(classifyRoute("/quotations")).toMatchObject({
      kind: "redirect",
      to: "/quotes",
    });
    expect(classifyRoute("/quotations/")).toMatchObject({
      kind: "redirect",
      to: "/quotes",
    });
    expect(classifyRoute("/quotations/abc-123")).toMatchObject({
      kind: "section",
    });
    expect(classifyRoute("/returns")).toMatchObject({
      kind: "redirect",
      to: "/credit-notes",
    });
  });

  it("normalizes the trailing slash before classifying", () => {
    // A path with or without its trailing slash is the same route: /quotations/
    // is the retired list (a redirect), /quotations/<id>/ is the legacy detail.
    expect(normalizePath("/a/b//")).toBe("/a/b");
    expect(normalizePath("/")).toBe("/");
    expect(classifyRoute("/quotations/")).toMatchObject({
      kind: "redirect",
      to: "/quotes",
    });
    expect(classifyRoute("/quotations//")).toMatchObject({
      kind: "redirect",
      to: "/quotes",
    });
    expect(classifyRoute("/quotations/abc-123/")).toMatchObject({
      kind: "section",
      section: "quotations",
    });
    expect(classifyRoute("/returns/")).toMatchObject({
      kind: "redirect",
      to: "/credit-notes",
    });
    expect(classifyRoute("/invoices/42/")).toMatchObject({
      kind: "section",
      section: "invoices",
    });
    expect(classifyRoute("/admin/users/").kind).toBe("admin");
  });

  it("refuses a path nobody classified", () => {
    expect(classifyRoute("/brand-new-page")).toEqual({
      kind: "unmapped",
      path: "/brand-new-page",
    });
    expect(classifyRoute("/admin/reports").kind).toBe("admin");
    expect(classifyRoute("/platform/tenants/abc").kind).toBe("public");
  });

  it("keeps the legacy helpers in step with the inventory", () => {
    expect(sectionForPath("/invoices/123")).toBe("invoices");
    expect(sectionForPath("/profile")).toBeNull();
    expect(sectionForPath("/returns")).toBeNull();
    expect(ADMIN_ONLY_PREFIXES).toEqual(["/admin"]);
  });
});

/**
 * The map as it stood before this package (29 prefixes). Every one of them must
 * still resolve to the same section: this package adds coverage, it does not
 * move a working screen to another key.
 */
const LEGACY_MAP: Array<[string, string]> = [
  ["/dashboard", "dashboard"],
  ["/customers", "customers"],
  ["/quotes", "sales_orders"],
  ["/sales-orders", "sales_orders"],
  ["/sales-pipeline", "sales_orders"],
  ["/invoices", "invoices"],
  ["/credit-notes", "invoices"],
  ["/payments", "payments"],
  ["/collections", "payments"],
  ["/products", "products"],
  ["/categories", "products"],
  ["/price-lists", "products"],
  ["/inventory", "inventory"],
  ["/suppliers", "suppliers"],
  ["/supplier-payments", "suppliers"],
  ["/purchase-orders", "purchase_orders"],
  ["/purchase-invoices", "purchase_orders"],
  ["/goods-receipts", "inventory"],
  ["/delivery-notes", "inventory"],
  ["/treasury", "treasury"],
  ["/expenses", "expenses"],
  ["/expense-categories", "expenses"],
  ["/accounting", "accounting"],
  ["/reports", "reports"],
  ["/kpis", "reports"],
  ["/employees", "employees"],
  ["/attendance", "attendance"],
  ["/tasks", "tasks"],
  ["/settings", "settings"],
];

describe("routes that were already guarded", () => {
  it("keeps every legacy prefix on the same section", () => {
    expect(LEGACY_MAP).toHaveLength(29);
    for (const [prefix, section] of LEGACY_MAP) {
      expect(sectionForPath(prefix), prefix).toBe(section);
      expect(sectionForPath(`${prefix}/$id`), `${prefix}/$id`).toBe(section);
      expect(sectionForPath(`${prefix}/anything/deeper`), prefix).toBe(section);
    }
  });

  it("keeps /admin admin-only and adds nothing else to that list", () => {
    expect(ADMIN_ONLY_PREFIXES).toEqual(["/admin"]);
  });
});

describe("resolveRouteAccess", () => {
  const canViewNothing = () => false;
  const canViewEverything = () => true;
  const asSales = {
    userRole: "sales" as string | null,
    permissionsLoading: false,
  };

  it("refuses an unclassified route even for an admin", () => {
    const input = {
      path: "/brand-new-page",
      permissionsLoading: false,
      canView: canViewEverything,
    };
    expect(resolveRouteAccess({ ...input, userRole: "sales" }).state).toBe(
      "unmapped",
    );
    expect(resolveRouteAccess({ ...input, userRole: "admin" }).state).toBe(
      "unmapped",
    );
  });

  it("waits while permissions are loading", () => {
    const access = resolveRouteAccess({
      ...asSales,
      permissionsLoading: true,
      path: "/invoices",
      canView: canViewEverything,
    });
    expect(access.state).toBe("loading");
  });

  it("refuses a section the caller cannot view", () => {
    const access = resolveRouteAccess({
      ...asSales,
      path: "/invoices/42",
      canView: canViewNothing,
    });
    expect(access.state).toBe("forbidden");
    expect(access.classification).toMatchObject({
      kind: "section",
      section: "invoices",
    });
  });

  it("allows a section the caller can view", () => {
    const access = resolveRouteAccess({
      ...asSales,
      path: "/invoices/42",
      canView: canViewEverything,
    });
    expect(access.state).toBe("allowed");
  });

  it("gates the legacy quotation detail on the quotations key, not sales_orders", () => {
    const path = "/quotations/abc-123";
    const quotationsOnly = (section: string) => section === "quotations";
    const salesOrdersOnly = (section: string) => section === "sales_orders";
    expect(
      resolveRouteAccess({ ...asSales, path, canView: quotationsOnly }).state,
    ).toBe("allowed");
    expect(
      resolveRouteAccess({ ...asSales, path, canView: salesOrdersOnly }).state,
    ).toBe("forbidden");
    expect(
      resolveRouteAccess({ ...asSales, path, canView: canViewNothing }).state,
    ).toBe("forbidden");
  });

  it("allows an open page to any signed-in user", () => {
    for (const path of [
      "/profile",
      "/notifications",
      "/search",
      "/attachments",
      "/approvals",
    ]) {
      expect(
        resolveRouteAccess({ ...asSales, path, canView: canViewNothing }).state,
        path,
      ).toBe("allowed");
    }
  });

  it("does not gate a redirect: its destination decides", () => {
    for (const path of ["/returns", "/quotations"]) {
      expect(
        resolveRouteAccess({ ...asSales, path, canView: canViewNothing }).state,
        path,
      ).toBe("allowed");
    }
  });

  it("keeps admin pages for the admin role only", () => {
    const path = "/admin/users";
    expect(
      resolveRouteAccess({ ...asSales, path, canView: canViewEverything })
        .state,
    ).toBe("forbidden");
    expect(
      resolveRouteAccess({
        ...asSales,
        userRole: "admin",
        path,
        canView: canViewNothing,
      }).state,
    ).toBe("allowed");
    expect(
      resolveRouteAccess({
        ...asSales,
        userRole: null,
        path,
        canView: canViewEverything,
      }).state,
    ).toBe("forbidden");
  });
});

describe("sectionAllowed", () => {
  const rows: SectionAccess[] = [
    {
      section: "invoices",
      can_view: true,
      can_create: true,
      can_edit: false,
      can_delete: false,
    },
  ];

  it("answers false for a missing section key", () => {
    expect(sectionAllowed({ rows, isAdmin: false, section: null })).toBe(false);
    expect(sectionAllowed({ rows, isAdmin: false, section: undefined })).toBe(
      false,
    );
    expect(sectionAllowed({ rows, isAdmin: false, section: "" })).toBe(false);
    expect(sectionAllowed({ rows, isAdmin: true, section: null })).toBe(false);
  });

  it("answers false for a section the caller has no row for", () => {
    expect(sectionAllowed({ rows, isAdmin: false, section: "treasury" })).toBe(
      false,
    );
    expect(
      sectionAllowed({ rows: [], isAdmin: false, section: "invoices" }),
    ).toBe(false);
  });

  it("reads the row for the asked action", () => {
    expect(sectionAllowed({ rows, isAdmin: false, section: "invoices" })).toBe(
      true,
    );
    expect(
      sectionAllowed({
        rows,
        isAdmin: false,
        section: "invoices",
        action: "create",
      }),
    ).toBe(true);
    expect(
      sectionAllowed({
        rows,
        isAdmin: false,
        section: "invoices",
        action: "edit",
      }),
    ).toBe(false);
    expect(
      sectionAllowed({
        rows,
        isAdmin: false,
        section: "invoices",
        action: "delete",
      }),
    ).toBe(false);
  });

  it("lets the admin role through every section", () => {
    expect(
      sectionAllowed({ rows: [], isAdmin: true, section: "treasury" }),
    ).toBe(true);
  });
});
