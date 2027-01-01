#!/usr/bin/env node
/**
 * Fitness · BND-05 — Tenant → Data completeness.
 *
 * Closes the chain required by the Boundary Catalog:
 *   Invariant  → every tenant-scoped row is reachable only from its own tenant
 *   Fitness    → this check
 *   Test       → src/__tests__/security/tenant-isolation-negative.test.ts
 *   Evidence   → scripts/audits/output/tenant-isolation-report.json
 *
 * The check is offline: it validates the committed evidence artifact, so CI
 * needs no database credentials. Regenerate the artifact with
 * `node scripts/audits/tenant-isolation-audit.mjs`.
 *
 * REPORT SCHEMA v2 (2026-12-26). `failures` is now the per-table structural
 * findings list, and the cross-tenant probes live in `crossTenantProbes.results`
 * with a single `denied` verdict.
 *
 * KNOWN GAPS are recorded here, not skipped. The check compares the report to
 * these registries exactly, so a new gap fails and a gap that disappears also
 * fails: the registry has to be updated on purpose, in a reviewable diff.
 */
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = dirname(fileURLToPath(import.meta.url));
const REPORT = resolve(
  __dirname,
  "../audits/output/tenant-isolation-report.json",
);
const NAME = "check-tenant-column-and-rls-completeness";

/** GAP-1 · tables with no tenant_id and no recorded exemption. Measured 2026-12-26. */
const NO_TENANT_ID = [
  "migration_log",
  "permission_catalog",
  "role_section_baseline",
];

/** GAP-2 · tables with tenant_id but no foreign key to tenants. Measured 2026-12-26. */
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

/** GAP-3 · tenant-scoped tables whose tenant_id is nullable. Count recorded 2026-12-26. */
const NULLABLE_TENANT_ID = 57;

/** Recorded totals for the same measurement. */
const RECORDED = {
  tenantScopedTables: 95,
  tablesWithoutTenantId: 18,
  withForeignKey: 69,
  withIndex: 89,
  notVerified: 1,
};

let report;
try {
  report = JSON.parse(readFileSync(REPORT, "utf8"));
} catch {
  console.error(`[${NAME}] FAIL — missing evidence artifact ${REPORT}`);
  console.error(
    "The artifact is produced by scripts/audits/tenant-isolation-audit.mjs from a built database; the db-gates job runs it before this check. It is not committed: audit outputs are measurements.",
  );
  process.exit(1);
}
// Same run, not any run. GITHUB_RUN_ID is set inside a workflow run and is the same
// value for every job in it, so the artifact the db-gates job produced carries the
// id of the run that is reading it. Outside a run there is nothing to compare, and
// the guard stays usable offline: it still requires the artifact to exist.
if (process.env.GITHUB_RUN_ID && report.runId !== process.env.GITHUB_RUN_ID) {
  console.error(
    `[${NAME}] FAIL — the evidence was produced in run ${report.runId ?? "(no run id)"}, not in this run (${process.env.GITHUB_RUN_ID}). An artifact from another run is not evidence for this commit.`,
  );
  process.exit(1);
}

const violations = [];
const s = report.summary ?? {};
const n = s.tenantScopedTables ?? 0;
const tables = report.tables ?? [];
const failures = report.failures ?? [];
const probes = report.crossTenantProbes?.results ?? [];

const namesFor = (suffix) =>
  failures
    .filter((f) => f.endsWith(suffix))
    .map((f) => f.slice(0, f.indexOf(":")));

const sameSet = (actual, expected) =>
  actual.length === expected.length &&
  expected.every((x) => actual.includes(x));

// ── invariants ───────────────────────────────────────────────────────────────
if (n === 0) violations.push("no tenant-scoped tables in the report");
if (n !== RECORDED.tenantScopedTables)
  violations.push(
    `tenant-scoped tables: ${n}, recorded ${RECORDED.tenantScopedTables}`,
  );

if (tables.length !== n)
  violations.push(
    `evidence rows: ${tables.length}, tenant-scoped tables: ${n}`,
  );

const rlsOff = tables.filter((t) => !t.rls_enabled).map((t) => t.table_name);
if (s.x2_rls_enabled !== n)
  violations.push(`X-2 RLS enabled: ${s.x2_rls_enabled}/${n}`);
if (rlsOff.length > 0)
  violations.push(`X-2 tables with RLS off: ${rlsOff.join(", ")}`);

if (s.x3_write_verdicts_not_tenant_checked !== 0)
  violations.push(
    `X-3 write verdicts without a tenant check: ${s.x3_write_verdicts_not_tenant_checked}`,
  );

const noServiceGrant = tables
  .filter((t) => t.grant_service !== true)
  .map((t) => t.table_name);
if (noServiceGrant.length > 0)
  violations.push(
    `X-4 tables without a service_role grant: ${noServiceGrant.join(", ")}`,
  );

const authority = (report.tenantAuthority ?? []).find(
  (f) => f.proname === "get_current_tenant",
);
if (!authority?.uses_jwt_identity)
  violations.push(
    "X-5 get_current_tenant() does not derive identity from auth.uid()",
  );

// ── X-7 cross-tenant reads ───────────────────────────────────────────────────
if (probes.length === 0) violations.push("X-7 no cross-tenant probe evidence");
if (report.crossTenantProbes?.leaks !== 0)
  violations.push(`X-7 recorded leaks: ${report.crossTenantProbes?.leaks}`);

const notDenied = probes
  .filter((p) => p.denied !== true)
  .map((p) => p.table_name);
if (notDenied.length > 0)
  violations.push(
    `X-7 cross-tenant read not denied on: ${notDenied.join(", ")}`,
  );

const visible = probes
  .filter((p) => (p.tenant_b_rows_visible ?? 0) > 0)
  .map((p) => p.table_name);
if (visible.length > 0)
  violations.push(`X-7 foreign rows visible on: ${visible.join(", ")}`);

if (s.x7_cross_tenant_rows_visible !== 0)
  violations.push(
    `X-7 rows visible across tenants: ${s.x7_cross_tenant_rows_visible}`,
  );
if (s.x7_tables_probed !== s.x7_tables_with_foreign_data)
  violations.push(
    `X-7 probed ${s.x7_tables_probed} of ${s.x7_tables_with_foreign_data} tables that hold foreign data`,
  );

// ── what the measurement could not verify ────────────────────────────────────
const writeProbe = report.crossTenantProbes?.writeProbe;
if (!writeProbe)
  violations.push("X-7 the report no longer records the write probe");
else {
  if (writeProbe.executed !== false)
    violations.push(
      "X-7 the write probe claims to have run; a write test on production is out of bounds",
    );
  if (!writeProbe.reason || writeProbe.reason.length === 0)
    violations.push("X-7 the write probe is unverified but carries no reason");
}
if (s.notVerified !== RECORDED.notVerified)
  violations.push(
    `not-verified count: ${s.notVerified}, recorded ${RECORDED.notVerified}`,
  );

// ── known gaps: exact match, both directions ─────────────────────────────────
const actualNoTenantId = namesFor("no tenant_id and no recorded exemption");
if (!sameSet(actualNoTenantId, NO_TENANT_ID))
  violations.push(
    `GAP-1 changed — without tenant_id and without exemption: [${actualNoTenantId.join(", ")}], ` +
      `recorded [${NO_TENANT_ID.join(", ")}]`,
  );

const actualNoFk = namesFor("no tenant_id foreign key");
if (!sameSet(actualNoFk, NO_FOREIGN_KEY))
  violations.push(
    `GAP-2 changed — without a tenant_id foreign key: ${actualNoFk.length} table(s) ` +
      `[${actualNoFk.join(", ")}], recorded ${NO_FOREIGN_KEY.length} [${NO_FOREIGN_KEY.join(", ")}]`,
  );

const actualNullable = namesFor("tenant_id nullable");
if (actualNullable.length !== NULLABLE_TENANT_ID)
  violations.push(
    `GAP-3 changed — nullable tenant_id: ${actualNullable.length}, recorded ${NULLABLE_TENANT_ID}`,
  );

const expectedFailures =
  NULLABLE_TENANT_ID + NO_FOREIGN_KEY.length + NO_TENANT_ID.length;
if (failures.length !== expectedFailures)
  violations.push(
    `recorded findings: ${failures.length}, recorded total ${expectedFailures}`,
  );

if (s.unexplainedExemptions !== NO_TENANT_ID.length)
  violations.push(
    `unexplained exemptions: ${s.unexplainedExemptions}, recorded ${NO_TENANT_ID.length}`,
  );

if (s.x1_fk !== RECORDED.withForeignKey)
  violations.push(
    `X-1 foreign keys: ${s.x1_fk}, recorded ${RECORDED.withForeignKey}`,
  );
if (s.x1_index !== RECORDED.withIndex)
  violations.push(`X-1 indexes: ${s.x1_index}, recorded ${RECORDED.withIndex}`);
if (s.tablesWithoutTenantId !== RECORDED.tablesWithoutTenantId)
  violations.push(
    `tables without tenant_id: ${s.tablesWithoutTenantId}, recorded ${RECORDED.tablesWithoutTenantId}`,
  );

if (violations.length > 0) {
  console.error(`[${NAME}] FAIL`);
  for (const v of violations) console.error(`  - ${v}`);
  process.exit(1);
}

console.log(
  `[${NAME}] PASS — ${n} tenant-scoped tables, ${probes.length} cross-tenant read probes with 0 leaks, ` +
    `RLS on ${s.x2_rls_enabled}/${n}, 0 unchecked write verdicts, ` +
    `known gaps recorded: ${NO_TENANT_ID.length} without tenant_id, ${NO_FOREIGN_KEY.length} without an FK, ` +
    `${NULLABLE_TENANT_ID} nullable; not verified: ${s.notVerified} (write probe)`,
);
