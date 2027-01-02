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
 * The fields this check reads are the ones scripts/audits/tenant-isolation-audit.mjs
 * writes, by name: `summary.tenantScopedTables`, `summary.failures`,
 * `summary.x2_rls_enabled`, `summary.x7_probe_failures`, `tables`, `failures`,
 * and per probe `select_denied` / `update_denied` / `delete_denied` /
 * `insert_denied` / `foreign_rows_visible`. A field that is not there fails the
 * check: an undefined must never read as a pass.
 *
 * The counts are a ratchet, the same shape as the lint split and the audit
 * baseline: a number may fall, it may not grow. A fall prints a NOTE telling
 * the next person to lower the recorded number in the same PR.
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

// ── every field this check reads must exist in the artifact ──────────────────
// An undefined that quietly passes a comparison is how this check once printed
// every probed table as a leak: it asked for `denied`, the audit writes
// `select_denied`, and `undefined !== true` was read as "not denied".
const violations = [];
const notes = [];
const s = report.summary ?? {};
const tables = report.tables ?? [];
const failures = report.failures ?? [];
const probes = report.crossTenantProbes?.results ?? [];

const REQUIRED = [
  ["summary.tenantScopedTables", s.tenantScopedTables],
  ["summary.failures", s.failures],
  ["summary.x2_rls_enabled", s.x2_rls_enabled],
  ["summary.x7_probe_failures", s.x7_probe_failures],
  ["tables", report.tables],
  ["failures", report.failures],
  ["crossTenantProbes.results", report.crossTenantProbes?.results],
];
for (const [path, v] of REQUIRED)
  if (v === undefined || v === null)
    violations.push(
      `artifact is missing ${path} — this check reads it, and undefined is not a pass`,
    );

const PROBE_FIELDS = [
  "select_denied",
  "update_denied",
  "delete_denied",
  "insert_denied",
  "foreign_rows_visible",
];
for (const p of probes)
  for (const f of PROBE_FIELDS)
    if (!(f in p))
      violations.push(
        `probe for ${p.table_name ?? "(no table name)"} is missing ${f} — the audit and this check disagree about the report schema`,
      );

// ── the ratchet: a number may fall, it may not grow ──────────────────────────
const MEASURED = {
  tenantScopedTables: 99,
  findings: 84,
  "X-1 column": 35,
  "X-3 verb coverage": 12,
  "X-1 fk": 25,
  "X-1 index": 5,
  "X-4 grants": 4,
  "X-1 missing tenant_id without exemption": 3,
  "X-2 rls (no tenant_id)": 0,
  "X-7 client write (no tenant_id)": 0,
  "X-3 client write policy": 0,
  "X-4 client write grant": 0,
  "classes entry points at no table": 0,
  "classes writer not found": 0,
};

const ratchet = (label, actual, recorded) => {
  if (actual > recorded)
    violations.push(`${label} grew: ${actual}, recorded ${recorded}`);
  else if (actual < recorded)
    notes.push(
      `${label} fell: ${actual}, recorded ${recorded} — lower the recorded number in the same PR`,
    );
};

const n = s.tenantScopedTables ?? 0;
ratchet("tenant-scoped tables", n, MEASURED.tenantScopedTables);
ratchet("recorded findings", failures.length, MEASURED.findings);
for (const [cat, recorded] of Object.entries(MEASURED))
  if (cat.startsWith("X-"))
    ratchet(cat, failures.filter((f) => f.endsWith(cat)).length, recorded);

if (tables.length !== n)
  violations.push(
    `evidence rows: ${tables.length}, tenant-scoped tables: ${n}`,
  );

const rlsOff = tables.filter((t) => !t.rls_enabled).map((t) => t.table_name);
if (s.x2_rls_enabled !== n)
  violations.push(`X-2 RLS enabled: ${s.x2_rls_enabled}/${n}`);
if (rlsOff.length > 0)
  violations.push(`X-2 tables with RLS off: ${rlsOff.join(", ")}`);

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

// ── X-7 cross-tenant reads, measured, not inferred ───────────────────────────
if (probes.length === 0) violations.push("X-7 no cross-tenant probe evidence");

const notDenied = probes
  .filter(
    (p) =>
      !(
        p.select_denied === true &&
        p.update_denied === true &&
        p.delete_denied === true
      ) || p.insert_denied === false,
  )
  .map((p) => p.table_name);
if (notDenied.length > 0)
  violations.push(
    `X-7 cross-tenant access not denied on: ${notDenied.join(", ")}`,
  );

const visible = probes
  .filter((p) => (p.foreign_rows_visible ?? 0) > 0)
  .map((p) => `${p.table_name} (${p.foreign_rows_visible})`);
if (visible.length > 0)
  violations.push(`X-7 foreign rows visible on: ${visible.join(", ")}`);

if (s.x7_probe_failures !== 0)
  violations.push(
    `X-7 the audit counted ${s.x7_probe_failures} failing probe(s); a cross-tenant probe that fails is a finding, not a baseline`,
  );

if (violations.length > 0) {
  console.error(`[${NAME}] FAIL`);
  for (const v of violations) console.error(`  - ${v}`);
  process.exit(1);
}

for (const note of notes) console.log(`[${NAME}] NOTE — ${note}`);
console.log(
  `[${NAME}] PASS — ${n} tenant-scoped tables (recorded ${MEASURED.tenantScopedTables}), ` +
    `${probes.length} cross-tenant probes with 0 leaks, RLS on ${s.x2_rls_enabled}/${n}, ` +
    `${failures.length} findings (recorded ${MEASURED.findings}), 0 probe failures`,
);
