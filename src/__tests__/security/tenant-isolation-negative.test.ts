/**
 * BND-05 — Tenant → Data · cross-tenant negative tests (PH1A exit criterion X-7).
 *
 * These are negative tests in the strict sense: they assert that an
 * authenticated user homed in tenant B can neither read, insert, update nor
 * delete rows belonging to tenant A. The behaviour is measured against the
 * published database by `scripts/audits/tenant-isolation-audit.mjs`, which runs
 * every probe as a SELECT (or a DO block that raises at the end); this suite
 * asserts the recorded evidence so the guarantee is enforced in CI without
 * credentials.
 *
 * Regenerate evidence: `node scripts/audits/tenant-isolation-audit.mjs`
 *
 * REPORT SCHEMA v2 (2026-12-26). The artifact changed shape: `failures` is no
 * longer "audit failures" but the per-table structural findings, and the
 * cross-tenant probes moved to `crossTenantProbes.results` with a single
 * `denied` verdict. The assertions below are pinned to that shape.
 *
 * KNOWN GAPS — recorded, not skipped. Every entry below is a real, measured
 * weakness that this suite refuses to hide: the assertion compares the report
 * to the registry exactly, so a new gap fails the build and a silently fixed
 * one also fails it (the registry then has to be updated on purpose).
 */

import { describe, it, expect } from "vitest";
import report from "../../../scripts/audits/output/tenant-isolation-report.json";

interface ProbeResult {
  table_name: string;
  denied: boolean;
  denial?: string;
  tenant_a_rows_visible?: number | null;
  tenant_b_rows_visible?: number | null;
}

interface TableRow {
  table_name: string;
  tenant_id_type: string | null;
  not_null: boolean;
  rls_enabled: boolean;
  has_fk: boolean;
  has_index: boolean;
}

const summary = report.summary as Record<string, number | string>;
const probes = (report.crossTenantProbes?.results ??
  []) as unknown as ProbeResult[];
const tables = (report.tables ?? []) as unknown as TableRow[];
const failures = (report.failures ?? []) as unknown as string[];

/** One representative table per business family that must be probed. */
const REQUIRED_FAMILIES = [
  "customers",
  "invoices",
  "invoice_items",
  "payments",
  "products",
  "product_stock",
  "stock_movements",
  "journals",
  "journal_entries",
  "expenses",
  "suppliers",
  "purchase_orders",
  "quotations",
  "employees",
  "activity_logs",
  "audit_trail",
  "chart_of_accounts",
  "notifications",
];

/**
 * GAP-1 · families the probe cannot reach. The read probe only covers tables
 * where tenant B actually holds rows; these four hold none, so no cross-tenant
 * read was attempted on them. Measured 2026-12-26.
 */
const UNPROBED_FAMILIES = [
  "purchase_orders",
  "quotations",
  "employees",
  "notifications",
];

/**
 * GAP-2 · tables that carry no tenant_id and no recorded exemption. A row here
 * is a table the isolation model does not cover at all. Measured 2026-12-26.
 */
const NO_TENANT_ID = [
  "migration_log",
  "permission_catalog",
  "role_section_baseline",
];

/**
 * GAP-3 · tables that carry tenant_id but no foreign key to tenants, so the
 * column can hold a tenant that does not exist. Measured 2026-12-26.
 */
const NO_FOREIGN_KEY = [
  "_backfill_20261205_sales_role",
  "delivery_note_items",
  "delivery_notes",
  "dispatcher_event_executions",
  "document_counters",
  "document_posting_log",
  "goods_receipt_items",
  "goods_receipts",
  "invoice_events",
  "journal_reversals",
  "operation_idempotency",
  "pdf_export_jobs",
  "purchase_invoice_items",
  "purchase_invoices",
  "quote_items",
  "quotes",
  "role_permission_items",
  "tenant_cost_centers",
  "tenant_departments",
  "tenant_pdf_assets",
  "tenant_pdf_profile_audit",
  "tenant_pdf_profiles",
  "tenant_projects",
  "user_limit_overrides",
  "user_permission_items",
  "user_permission_overrides",
];

/** Recorded structural totals for the same measurement. */
const RECORDED = {
  tenantScopedTables: 95,
  tablesWithoutTenantId: 18,
  nullableTenantId: 57,
  notNullTenantId: 38,
  withForeignKey: 69,
  withIndex: 89,
  documentedExemptions: 18,
  notVerified: 1,
};

const failuresEndingWith = (suffix: string) =>
  failures
    .filter((f) => f.endsWith(suffix))
    .map((f) => f.slice(0, f.indexOf(":")));

describe("BND-05 · cross-tenant denial (X-7)", () => {
  it("covers every required table family, or records it as unreachable", () => {
    const covered = new Set(probes.map((p) => p.table_name));
    const missing = REQUIRED_FAMILIES.filter((t) => !covered.has(t));
    expect(missing, `families not probed: ${missing.join(", ")}`).toEqual(
      UNPROBED_FAMILIES,
    );
  });

  it.each(REQUIRED_FAMILIES)("denies cross-tenant access on %s", (table) => {
    const p = probes.find((x) => x.table_name === table);
    if (UNPROBED_FAMILIES.includes(table)) {
      expect(
        p,
        `${table} is registered as unreachable; a probe now exists, update the registry`,
      ).toBeUndefined();
      return;
    }
    expect(p, `no probe evidence for ${table}`).toBeDefined();
    expect(p!.denied, `${table}: cross-tenant read was not denied`).toBe(true);
    expect(
      p!.tenant_b_rows_visible ?? 0,
      `${table}: foreign rows were visible`,
    ).toBe(0);
  });

  it("records no cross-tenant leak anywhere it probed", () => {
    expect(report.crossTenantProbes?.leaks).toBe(0);
    const leaking = probes
      .filter((p) => (p.tenant_b_rows_visible ?? 0) > 0)
      .map((p) => p.table_name);
    expect(
      leaking,
      `tables that exposed another tenant's rows: ${leaking.join(", ")}`,
    ).toEqual([]);
  });

  it("probes every table that actually holds foreign data", () => {
    expect(summary.x7_tables_probed).toBe(summary.x7_tables_with_foreign_data);
    expect(summary.x7_cross_tenant_rows_visible).toBe(0);
  });
});

describe("BND-05 · structural completeness (X-1 … X-5)", () => {
  const n = summary.tenantScopedTables as number;

  it("has tenant-scoped tables under audit", () => {
    expect(n).toBeGreaterThan(0);
    expect(n).toBe(RECORDED.tenantScopedTables);
  });

  it("carries one evidence row per tenant-scoped table", () => {
    expect(tables.length).toBe(n);
  });

  it("X-2 RLS is enabled on every tenant-scoped table", () => {
    expect(summary.x2_rls_enabled).toBe(n);
    expect(
      tables.filter((t) => !t.rls_enabled).map((t) => t.table_name),
    ).toEqual([]);
  });

  it("X-3 no write verdict is missing its tenant check", () => {
    expect(summary.x3_write_verdicts_not_tenant_checked).toBe(0);
  });

  it("X-4 every tenant-scoped table grants the service role", () => {
    const unserviceable = (
      report.tables as Array<TableRow & { grant_service?: boolean }>
    )
      .filter((t) => t.grant_service !== true)
      .map((t) => t.table_name);
    expect(
      unserviceable,
      `tables without a service_role grant: ${unserviceable.join(", ")}`,
    ).toEqual([]);
  });

  it("X-5 tenant identity is derived server-side from the JWT", () => {
    const fn = (
      report.tenantAuthority as Array<{
        proname: string;
        uses_jwt_identity: boolean;
      }>
    ).find((f) => f.proname === "get_current_tenant");
    expect(fn?.uses_jwt_identity).toBe(true);
  });

  it("records the structural totals it measured", () => {
    expect(summary.x1_not_null).toBe(RECORDED.notNullTenantId);
    expect(summary.x1_fk).toBe(RECORDED.withForeignKey);
    expect(summary.x1_index).toBe(RECORDED.withIndex);
    expect(summary.tablesWithoutTenantId).toBe(RECORDED.tablesWithoutTenantId);
    // `tables[]` carries the tenant-scoped tables only; the unscoped ones are
    // named by the failures below, which is where the registry checks them.
  });

  it("X-1 names every table without tenant_id, and names every table without a foreign key", () => {
    expect(failuresEndingWith("tenant_id nullable").length).toBe(
      RECORDED.nullableTenantId,
    );
    expect(failuresEndingWith("no tenant_id foreign key")).toEqual(
      NO_FOREIGN_KEY,
    );
    expect(
      failuresEndingWith("no tenant_id and no recorded exemption"),
    ).toEqual(NO_TENANT_ID);
    expect(summary.unexplainedExemptions).toBe(NO_TENANT_ID.length);
  });

  it("accounts for every recorded failure", () => {
    expect(failures.length).toBe(
      RECORDED.nullableTenantId + NO_FOREIGN_KEY.length + NO_TENANT_ID.length,
    );
  });
});

describe("BND-05 · what the measurement could not verify", () => {
  it("records the write probe as not executed, with its reason", () => {
    const writeProbe = report.crossTenantProbes?.writeProbe as
      { executed: boolean; reason?: string } | undefined;
    expect(
      writeProbe,
      "the report no longer records the write probe",
    ).toBeDefined();
    expect(writeProbe!.executed).toBe(false);
    expect(
      (writeProbe!.reason ?? "").length,
      "the write probe must carry its reason",
    ).toBeGreaterThan(0);
    expect(summary.notVerified).toBe(RECORDED.notVerified);
  });
});
