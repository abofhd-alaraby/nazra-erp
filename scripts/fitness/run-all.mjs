#!/usr/bin/env node
/**
 * Run the full UX-2 fitness suite end-to-end.
 * Active checks fail the run on violation; pending checks always pass.
 *
 * Wave 7 (UX-2A): activated 8 previously-pending checks + 2 new ones
 * (`check-domain-api-stability`, `check-domain-bigint-boundary`).
 */
import { spawnSync } from "node:child_process";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = dirname(fileURLToPath(import.meta.url));

const ACTIVE = [
  // Wave 0..4
  "check-temporal-authority.mjs",
  "check-identity-authority.mjs",
  "check-retryability-single-source.mjs",
  "check-no-deep-imports.mjs",
  // Wave 5
  "check-aggregate-boundaries.mjs",
  "check-domain-events-immutable.mjs",
  // Wave 7 (Step 6+)
  "check-domain-purity.mjs",
  "check-domain-service-purity.mjs",
  "check-error-mapping.mjs",
  "check-repository-failure-taxonomy.mjs",
  "check-handler-signature.mjs",
  "check-ui-infrastructure-isolation.mjs",
  "check-composition-root-uniqueness.mjs",
  "check-transaction-finality.mjs",
  "check-domain-api-stability.mjs",
  "check-domain-bigint-boundary.mjs",
  // Wave 8 (G2)
  "check-domain-strictness.mjs",
  // UX-2B Wave 1
  "check-application-purity.mjs",
  // UX-2B Wave 1.5
  "check-application-surface.mjs",
  "check-adapter-error-boundary.mjs",
  // UX-2B Wave 2B (ADR-0012 §D-0012-09)
  "check-metadata-non-domain.mjs",
  // UX-2B → UX-2C boundary (ADR-0013)
  "check-baseline-tag-integrity.mjs",
  // UX-3A Wave 1 (enforcing)
  "check-platform-layering.mjs",
  "check-kernel-browser-globals.mjs",
  "check-port-adapter-parity.mjs",
  "check-port-registry-completeness.mjs",
  "check-platform-shell-single-entry.mjs",
  "check-no-new-adaptiveshell-imports.mjs",
  // UX-3A Wave 2 Batch A (enforcing — Sprint 1 close)
  "check-no-raw-colors.mjs",
  "check-design-system-inventory.mjs",
  "check-typography-tokens.mjs",
  "check-spacing-elevation.mjs",
  "check-no-new-ui-kit-imports.mjs",
  // OPA-UI-001 (table header semantics — enforcing)
  "check-table-header-semantics.mjs",
];

/**
 * Checks that cannot run here any more, with the reason. They are not "pass" and
 * they are not silently skipped: the reason is printed, and the place they moved
 * to is a gate of its own. An entry here without a live home elsewhere is a
 * missing check, not a green one.
 */
const MOVED = [
  {
    name: "check-tenant-column-and-rls-completeness.mjs",
    to: "db-gates · step `Tenant isolation guard`, right after `tenant-evidence`",
    why: "it reads scripts/audits/output/tenant-isolation-report.json, which is produced by the database build in that same run — this workflow has no database and no artifact",
  },
];

const PENDING = [
  // UX-3A Wave 2 (remaining warn — flips to enforcing at Wave 2 close)
  // UX-3A Wave 2 Closure — Phase C (warn mode)
  "check-component-loc-budget.mjs",
  "check-component-props-budget.mjs",
  "check-jsx-nesting-depth.mjs",
  "check-no-inline-styles.mjs",
  "check-icon-source.mjs",
  "check-css-modules-scope.mjs",
  "check-no-any-in-ui.mjs",
  // UX-3A Wave 2.5 (warn mode — flips to enforcing at Wave 2.5 close)
  "check-ui-api-uniformity.mjs",
];

for (const m of MOVED)
  console.log(`[fitness:run-all] MOVED ${m.name} → ${m.to} — ${m.why}`);

let failed = 0;
for (const name of [...ACTIVE, ...PENDING]) {
  const r = spawnSync(process.execPath, [resolve(__dirname, name)], {
    stdio: "inherit",
  });
  if (r.status !== 0) failed++;
}

console.log("");
console.log(
  `[fitness:run-all] active=${ACTIVE.length} pending=${PENDING.length} moved=${MOVED.length} failures=${failed}`,
);
process.exit(failed === 0 ? 0 : 1);
