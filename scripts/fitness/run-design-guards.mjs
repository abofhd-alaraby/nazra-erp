#!/usr/bin/env node
/**
 * run-design-guards.mjs — the design-system guard chain.
 *
 * Runs every design guard, reports each one, and fails if any of them fails.
 * They run to the end instead of stopping at the first failure, so one broken
 * guard can never hide the others. CI runs this through `fitness:design-tokens`.
 */
import { spawnSync } from "node:child_process";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const GUARDS = [
  "check-design-tokens.mjs",
  "check-no-raw-colors.mjs",
  "check-design-system-inventory.mjs",
  // The RTL guard rides this chain so it runs in CI without a workflow edit.
  "check-rtl-logical-baseline.mjs",
];

const results = [];
for (const guard of GUARDS) {
  const r = spawnSync(process.execPath, [join(HERE, guard)], {
    encoding: "utf8",
  });
  process.stdout.write(r.stdout || "");
  process.stderr.write(r.stderr || "");
  results.push({ guard, ok: r.status === 0 });
}

const failed = results.filter((r) => !r.ok);
console.log("");
console.log(
  `[design-guards] ${results.length - failed.length}/${results.length} passed`,
);
for (const f of failed) console.log(`  FAILED: ${f.guard}`);
if (failed.length) process.exit(1);
