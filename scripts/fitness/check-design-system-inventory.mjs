#!/usr/bin/env node
/**
 * check-design-system-inventory.mjs — enforcing, with a pinned budget.
 *
 * The inventory lists every place the screens still bypass the design system.
 * BUDGET is the number of findings allowed today. It is a ceiling, not a
 * target: the check fails above it and prints the number to pin when the count
 * drops. Raising BUDGET is a regression and needs a reason in the commit.
 */
import { spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { join } from "node:path";

const ROOT = process.cwd();
// Pinned 2026-12-17 at the measured count when the budget was first enforced.
const BUDGET = 560;

const r = spawnSync(
  process.execPath,
  [join(ROOT, "scripts/audits/design-system-inventory.mjs")],
  { encoding: "utf8" },
);
if (r.status !== 0) {
  console.error(r.stderr || r.stdout);
  process.exit(1);
}

let report;
try {
  report = JSON.parse(
    readFileSync(
      join(
        ROOT,
        "scripts/audits/output/wave2-discovery/design-system-inventory.json",
      ),
      "utf8",
    ),
  );
} catch {
  console.error(
    "[check-design-system-inventory] FAIL — inventory not generated",
  );
  process.exit(1);
}

const total = Object.values(report.totals).reduce((a, b) => a + b, 0);
console.log(
  `[check-design-system-inventory] findings=${total} budget=${BUDGET}`,
);

if (total > BUDGET) {
  console.error(
    `[check-design-system-inventory] FAIL — ${total - BUDGET} over budget.`,
  );
  process.exit(1);
}
console.log(
  total < BUDGET
    ? `[check-design-system-inventory] PASS — lower BUDGET to ${total} to keep the ratchet tight.`
    : "[check-design-system-inventory] PASS — exactly at budget.",
);
