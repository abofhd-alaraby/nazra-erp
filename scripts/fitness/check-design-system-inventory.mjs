#!/usr/bin/env node
/**
 * check-design-system-inventory.mjs — enforcing, with a scoped budget.
 *
 * The inventory lists every place the screens still bypass the design system.
 * The budget lives in `design-inventory-scope.json`, next to this file, so the
 * rules are readable without reading code:
 *
 *   budget          ceiling for the user-facing code
 *   target/targetBy where the number has to be by a date — a budget equal to
 *                   today's count is a ceiling, not a goal
 *   stepDown        the rule that keeps the number moving: cleaning a file and
 *                   leaving the budget alone freezes the ratchet
 *   exempt[]        files where a literal value IS the definition (with a
 *                   written reason — an entry without one fails)
 *   separateBudgets[] surfaces that are not user-facing code, each with its own
 *                   ceiling so they cannot eat the user-facing budget
 *
 * Two rules make exemptions temporary on purpose: an entry without a reason
 * fails, and an entry for a file that no longer appears in the inventory fails.
 * A file gets fixed or removed, and the exemption stops being valid by itself.
 */
import { spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = process.cwd();
const HERE = dirname(fileURLToPath(import.meta.url));
const SCOPE = join(HERE, "design-inventory-scope.json");
const PREFIX = "[check-design-system-inventory]";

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
  console.error(`${PREFIX} FAIL — inventory not generated`);
  process.exit(1);
}

let scope;
try {
  scope = JSON.parse(readFileSync(SCOPE, "utf8"));
} catch (err) {
  console.error(`${PREFIX} FAIL — cannot read ${SCOPE}: ${err.message}`);
  process.exit(1);
}

const problems = [];
const perFile = new Map();
for (const list of Object.values(report.findings)) {
  for (const f of list)
    perFile.set(f.file, (perFile.get(f.file) ?? 0) + f.count);
}
const total = [...perFile.values()].reduce((a, b) => a + b, 0);

const matches = (file, glob) => {
  if (glob.endsWith("/**")) return file.startsWith(glob.slice(0, -2));
  return file === glob;
};

// --- exemptions: need a reason, and need to still be needed
const exempt = new Set();
for (const entry of scope.exempt ?? []) {
  if (!entry?.file) {
    problems.push("exempt entry without a file");
    continue;
  }
  if (!entry.reason || !entry.reason.trim()) {
    problems.push(`exempt entry without a reason: ${entry.file}`);
    continue;
  }
  if (!perFile.has(entry.file)) {
    problems.push(
      `exempt entry for a file not in the inventory: ${entry.file}`,
    );
    continue;
  }
  exempt.add(entry.file);
}

// --- separate budgets: surfaces that are not user-facing code
const separate = [];
const separateFiles = new Set();
for (const sb of scope.separateBudgets ?? []) {
  if (!sb?.glob || typeof sb.budget !== "number") {
    problems.push("separateBudgets entry needs glob and budget");
    continue;
  }
  const files = [...perFile.keys()].filter((f) => matches(f, sb.glob));
  const count = files.reduce((a, f) => a + (perFile.get(f) ?? 0), 0);
  if (files.length === 0) {
    problems.push(`separateBudgets glob matches nothing: ${sb.glob}`);
    continue;
  }
  files.forEach((f) => separateFiles.add(f));
  separate.push({ label: sb.label ?? sb.glob, count, budget: sb.budget });
}

// --- the user-facing number
let main = 0;
for (const [file, count] of perFile) {
  if (exempt.has(file) || separateFiles.has(file)) continue;
  main += count;
}

for (const s of separate) {
  const verdict = s.count <= s.budget ? "ok" : "OVER";
  console.log(
    `${PREFIX} ${s.label}: findings=${s.count} budget=${s.budget} ${verdict}`,
  );
  if (s.count > s.budget) {
    problems.push(`${s.label} is ${s.count - s.budget} over its own budget`);
  }
}

const target = scope.target
  ? ` target=${scope.target} by ${scope.targetBy}`
  : "";
console.log(
  `${PREFIX} findings=${main} budget=${scope.budget}${target} (inventory total ${total}, exempt ${[...exempt].length} file(s))`,
);

if (problems.length) {
  for (const p of problems) console.error(`${PREFIX} FAIL — ${p}`);
  process.exit(1);
}
if (main > scope.budget) {
  console.error(`${PREFIX} FAIL — ${main - scope.budget} over budget.`);
  process.exit(1);
}
console.log(
  main < scope.budget
    ? `${PREFIX} PASS — lower budget to ${main} in design-inventory-scope.json to keep the ratchet tight.`
    : `${PREFIX} PASS — exactly at budget.`,
);
