/**
 * BND-05 — Tenant → Data · cross-tenant negative tests (PH1A exit criterion X-7).
 *
 * These are negative tests in the strict sense: they assert that an
 * authenticated user homed in tenant B can neither read, insert, update nor
 * delete rows belonging to tenant A.
 *
 * WHERE THE EVIDENCE COMES FROM — this suite owns its input. It runs
 * `scripts/audits/tenant-isolation-audit.mjs` itself against the database in
 * `SUPABASE_DB_URL` (or `DB_URL`) and asserts on the verdict that run produced.
 * It never reads a checked-in report: a committed report is a snapshot of one
 * past schema, and a suite that asserts on it stays green while the database
 * moves on. (The previous version imported such a file; commit c536debc stopped
 * tracking it and the import broke the whole suite.)
 *
 * It also no longer asserts absolute counts recorded on 2026-12-26 (95 tables,
 * 57 nullable, …). Those numbers describe one database on one day, and pinning
 * them makes the suite red whenever the schema legitimately grows. What it
 * asserts instead is the verdict — no cross-tenant read, no cross-tenant write,
 * every gap named — which holds for any database.
 *
 * WITHOUT A DATABASE the database-backed blocks are SKIPPED and the skip is
 * loud. The block that always runs asserts the two properties that make the
 * skip safe: no report snapshot has crept back into the tree, and the audit
 * still refuses to write evidence it could not measure.
 *
 * Regenerate by hand: `SUPABASE_DB_URL=… node scripts/audits/tenant-isolation-audit.mjs`
 */

import { describe, it, expect } from "vitest";
import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const AUDIT_SCRIPT = resolve(
  __dirname,
  "../../../scripts/audits/tenant-isolation-audit.mjs",
);
/** The path a snapshot would live at. Its presence is itself a failure. */
const SNAPSHOT_PATH = resolve(
  __dirname,
  "../../../scripts/audits/output/tenant-isolation-report.json",
);
const DB_URL = process.env.SUPABASE_DB_URL || process.env.DB_URL;

/**
 * The report `scripts/audits/tenant-isolation-audit.mjs` writes. Only the keys
 * this suite asserts on are typed; everything else in the JSON is ignored
 * rather than carried in as `any`.
 */
interface AuditReport {
  summary?: Record<string, number>;
  tables?: TableRow[];
  crossTenantProbes?: { results?: ProbeResult[] };
  tenantAuthority?: Array<{ proname: string; uses_jwt_identity: boolean }>;
  failures?: string[];
}

/**
 * Runs the audit into a scratch directory and returns the report it wrote.
 * Throws with the audit's own stderr when the run fails, so a broken audit is
 * never mistaken for a clean one.
 */
function generateReport(): AuditReport {
  const dir = mkdtempSync(join(tmpdir(), "tenant-isolation-audit-"));
  const out = join(dir, "tenant-isolation-report.json");
  try {
    execFileSync(process.execPath, [AUDIT_SCRIPT], {
      env: { ...process.env, TENANT_AUDIT_OUT: out },
      stdio: "pipe",
      encoding: "utf8",
    });
  } catch (error) {
    const err = error as { stderr?: string; stdout?: string; status?: number };
    throw new Error(
      `tenant-isolation-audit failed (exit ${err.status ?? "?"}):\n` +
        `${err.stderr || err.stdout || String(error)}`,
    );
  }
  if (!existsSync(out)) {
    throw new Error(
      "tenant-isolation-audit reported success but wrote no report — refusing to assert on nothing",
    );
  }
  return JSON.parse(readFileSync(out, "utf8"));
}

const report: AuditReport | null = DB_URL ? generateReport() : null;
const hasEvidence = report !== null;

if (!DB_URL) {
  // Loud on purpose: a silent skip is how this gate stopped guarding anything.
  console.warn(
    "[BND-05] SKIPPED the database-backed isolation assertions: " +
      "SUPABASE_DB_URL (or DB_URL) is not set, so the tenant boundary cannot be measured",
  );
}

interface ProbeResult {
  table_name: string;
  select_denied: boolean | null;
  insert_denied: boolean | null;
  update_denied: boolean | null;
  delete_denied: boolean | null;
  foreign_rows_visible?: number | null;
  denied_by?: string | null;
  note?: string | null;
}

interface TableRow {
  table_name: string;
  tenant_id_type: string | null;
  not_null: boolean;
  rls_enabled: boolean;
  has_fk: boolean;
  has_index: boolean;
  grant_service?: boolean;
}

const rep: AuditReport = report ?? {};
const summary = (rep.summary ?? {}) as Record<string, number>;
const probes = (rep.crossTenantProbes?.results ?? []) as ProbeResult[];
const tables = (rep.tables ?? []) as TableRow[];
const failures = (rep.failures ?? []) as string[];

const NOT_APPLICABLE = /not applicable/i;
const BROKEN_PROBE = /does not exist|syntax error|undefined|invalid input/i;

describe.skipIf(!hasEvidence)("BND-05 · cross-tenant denial (X-7)", () => {
  it("probed something, and counted every probe", () => {
    expect(probes.length, "the audit probed no table").toBeGreaterThan(0);
    expect(summary.x7_probe_tables).toBe(probes.length);
    expect(summary.x7_probe_failures).toBe(0);
  });

  it("no probe saw a single foreign row", () => {
    const leaking = probes
      .filter((p) => (p.foreign_rows_visible ?? 0) > 0)
      .map((p) => `${p.table_name} (${p.foreign_rows_visible})`);
    expect(
      leaking,
      `tables that exposed another tenant's rows: ${leaking.join(", ")}`,
    ).toEqual([]);
  });

  it("every probe denied read, update and delete", () => {
    const open = probes
      .filter(
        (p) =>
          p.select_denied !== true ||
          p.update_denied !== true ||
          p.delete_denied !== true,
      )
      .map(
        (p) =>
          `${p.table_name}: select=${p.select_denied} update=${p.update_denied} delete=${p.delete_denied}`,
      );
    expect(open, `verbs not denied: ${open.join(" | ")}`).toEqual([]);
  });

  it("the insert verb is denied wherever it was probed, and its absence is recorded", () => {
    const notProbed = probes
      .filter((p) => p.insert_denied === null)
      .map((p) => p.table_name);
    const unexplained = probes
      .filter((p) => p.insert_denied === null)
      .filter((p) => !NOT_APPLICABLE.test(p.note ?? ""))
      .map((p) => `${p.table_name}: ${p.note ?? "no reason recorded"}`);
    expect(
      unexplained,
      `insert was not probed and no reason was recorded: ${unexplained.join(" | ")}`,
    ).toEqual([]);
    // Recorded, not hidden: this count is what the gate does NOT cover.
    console.info(
      `[BND-05] insert probe not applicable on ${notProbed.length}/${probes.length} tables: ${notProbed.join(", ")}`,
    );
  });

  it("every denial came from a policy, not from a broken probe", () => {
    const broken = probes
      .filter((p) => BROKEN_PROBE.test(p.note ?? ""))
      .map((p) => `${p.table_name}: ${p.note}`);
    expect(
      broken,
      `a probe that errors is not a probe that denied: ${broken.join(" | ")}`,
    ).toEqual([]);
  });
});

describe.skipIf(!hasEvidence)(
  "BND-05 · structural gaps are recorded, not hidden",
  () => {
    it("carries one evidence row per tenant-scoped table", () => {
      expect(summary.tenantScopedTables).toBeGreaterThan(0);
      expect(tables.length).toBe(summary.tenantScopedTables);
    });

    it("every table without RLS is named in the failures", () => {
      const withoutRls = tables
        .filter((t) => !t.rls_enabled)
        .map((t) => t.table_name);
      expect(summary.x2_rls_enabled).toBe(
        summary.tenantScopedTables - withoutRls.length,
      );
      const named = failures
        .filter((f) => f.endsWith("X-2 rls"))
        .map((f) => f.slice(0, f.indexOf(":")));
      expect(named.sort()).toEqual(withoutRls.sort());
    });

    it("accounts for every recorded failure", () => {
      expect(failures.length).toBe(summary.failures);
      const exemptions = failures.filter((f) =>
        f.endsWith("missing tenant_id without exemption"),
      ).length;
      expect(summary.unexplainedExemptions).toBe(exemptions);
    });

    it("X-5 tenant identity is derived server-side from the JWT", () => {
      const fn = (rep.tenantAuthority ?? []).find(
        (f) => f.proname === "get_current_tenant",
      );
      expect(
        fn,
        "get_current_tenant is not in the authority inventory",
      ).toBeDefined();
      expect(fn!.uses_jwt_identity).toBe(true);
    });
  },
);

/**
 * Always runs, with or without a database. These two assertions are what make
 * the skip above safe: they stop the suite from going green on a stored
 * snapshot, and stop the audit from inventing evidence it could not measure.
 */
describe("BND-05 · the evidence is generated in this run, never stored", () => {
  it("keeps no checked-in report snapshot", () => {
    expect(
      existsSync(SNAPSHOT_PATH),
      `a stored report at ${SNAPSHOT_PATH} would be asserted on forever: it is ` +
        "a snapshot of one past schema, and this suite would stay green after " +
        "the database moved on. The report is generated per run.",
    ).toBe(false);
  });

  it("the audit refuses to write evidence without a database", () => {
    const dir = mkdtempSync(join(tmpdir(), "tenant-isolation-audit-nodb-"));
    const out = join(dir, "tenant-isolation-report.json");
    const env: NodeJS.ProcessEnv = { ...process.env, TENANT_AUDIT_OUT: out };
    delete env.SUPABASE_DB_URL;
    delete env.DB_URL;
    let status = 0;
    try {
      execFileSync(process.execPath, [AUDIT_SCRIPT], {
        env,
        stdio: "pipe",
        encoding: "utf8",
      });
    } catch (error) {
      status = (error as { status?: number }).status ?? -1;
    }
    expect(
      status,
      "the audit must exit 2 (not 0) when it has no database to measure",
    ).toBe(2);
    expect(
      existsSync(out),
      "the audit wrote a report without a database — that evidence would be fabricated",
    ).toBe(false);
  });
});
