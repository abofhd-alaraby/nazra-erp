#!/usr/bin/env node
/**
 * Ratchet for formatting call sites.
 *
 * Rule: formatting goes through `src/lib/format` only. This script counts the call
 * sites that still format inline (toLocaleString / toLocaleDateString /
 * toLocaleTimeString / Intl.NumberFormat / Intl.DateTimeFormat) and fails when the
 * count goes UP. It never fails because the count goes down: lower the baseline in
 * `format-call-sites.baseline.json` when a wave lands.
 *
 * Usage: node scripts/fitness/check-format-call-sites.mjs [--update]
 */
import { readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { join, relative } from "node:path";

const ROOT = "src";
const BASELINE = "scripts/fitness/format-call-sites.baseline.json";

/**
 * The module itself is the destination, so its own Intl calls are not "call sites".
 * Tests are excluded: they assert on strings, they do not format UI.
 */
const EXCLUDED = new Set([
  "src/lib/format/index.ts",
  "src/lib/format/money.ts",
]);

const PATTERNS = [
  /toLocaleString\s*\(/,
  /toLocaleDateString\s*\(/,
  /toLocaleTimeString\s*\(/,
  /Intl\.NumberFormat/,
  /Intl\.DateTimeFormat/,
];

function walk(dir, out = []) {
  for (const entry of readdirSync(dir)) {
    const full = join(dir, entry);
    const st = statSync(full);
    if (st.isDirectory()) {
      if (entry === "__tests__" || entry === "node_modules") continue;
      walk(full, out);
    } else if (/\.(ts|tsx)$/.test(entry)) {
      out.push(full);
    }
  }
  return out;
}

const perFile = {};
let total = 0;
for (const file of walk(ROOT)) {
  const rel = relative(".", file).split("\\").join("/");
  if (
    EXCLUDED.has(rel) ||
    rel.endsWith(".test.ts") ||
    rel.endsWith(".test.tsx")
  )
    continue;
  const lines = readFileSync(file, "utf8").split("\n");
  const hits = [];
  lines.forEach((line, i) => {
    if (PATTERNS.some((p) => p.test(line))) hits.push(i + 1);
  });
  if (hits.length) {
    perFile[rel] = hits;
    total += hits.length;
  }
}

const rows = Object.entries(perFile).sort((a, b) => b[1].length - a[1].length);
console.log("== formatting call sites outside src/lib/format");
for (const [file, hits] of rows)
  console.log(
    `  ${String(hits.length).padStart(3)}  ${file}  lines ${hits.join(",")}`,
  );
console.log(`  TOTAL ${total} across ${rows.length} files`);

const exists = (() => {
  try {
    statSync(BASELINE);
    return true;
  } catch {
    return false;
  }
})();
const baseline = exists ? JSON.parse(readFileSync(BASELINE, "utf8")) : null;

if (process.argv.includes("--update")) {
  writeFileSync(
    BASELINE,
    JSON.stringify(
      {
        total,
        files: rows.length,
        updated: new Date().toISOString().slice(0, 10),
      },
      null,
      2,
    ) + "\n",
  );
  console.log(`  baseline updated to ${total} in ${BASELINE}`);
  process.exit(0);
}

if (!baseline) {
  console.log(
    `  FAIL: no baseline at ${BASELINE}. Run with --update once, then commit it.`,
  );
  process.exit(1);
}

console.log(
  `  baseline ${baseline.total} (${baseline.files} files, updated ${baseline.updated})`,
);
if (total > baseline.total) {
  console.log(
    `  FAIL: the count went up by ${total - baseline.total}. Formatting must go through src/lib/format.`,
  );
  process.exit(1);
}
console.log(`  PASS: ${baseline.total - total} fewer than the baseline.`);
