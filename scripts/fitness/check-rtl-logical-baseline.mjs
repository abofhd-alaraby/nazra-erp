#!/usr/bin/env node
/**
 * Fitness — physical direction classes outside the UI primitives.
 *
 * `check-rtl-logical-properties.mjs` guards `src/ui/primitives/**` at zero.
 * This one covers the rest of the app (`src/components`, `src/pages`) with a
 * baseline, the same way the token rule does: the existing physical classes
 * are recorded per file, and the check fails only when a file grows past its
 * recorded count. That closes the door on new direction bugs while the
 * screens are converted in batches.
 *
 * Usage:
 *   node scripts/fitness/check-rtl-logical-baseline.mjs            # check
 *   node scripts/fitness/check-rtl-logical-baseline.mjs --write     # re-record
 */
import {
  readdirSync,
  readFileSync,
  writeFileSync,
  existsSync,
  mkdirSync,
} from "node:fs";
import { dirname, relative, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = dirname(fileURLToPath(import.meta.url));
const ROOT = resolve(__dirname, "../..");
const BASELINE = resolve(__dirname, "rtl-logical-baseline.json");
const OUT = resolve(
  __dirname,
  "../audits/output/fitness/check-rtl-logical-baseline.json",
);
const SCOPES = [resolve(ROOT, "src/components"), resolve(ROOT, "src/pages")];

const PHYSICAL = [
  /(?<![\w-])ml-\d/,
  /(?<![\w-])mr-\d/,
  /(?<![\w-])pl-\d/,
  /(?<![\w-])pr-\d/,
  /(?<![\w-])left-\d/,
  /(?<![\w-])right-\d/,
  /text-left\b/,
  /text-right\b/,
  /rounded-l-/,
  /rounded-r-/,
  /border-l-\d/,
  /border-r-\d/,
];

function walk(dir, out = []) {
  if (!existsSync(dir)) return out;
  for (const e of readdirSync(dir, { withFileTypes: true }).sort((a, b) =>
    a.name.localeCompare(b.name),
  )) {
    if (e.isDirectory()) {
      if (["__tests__", "__demo__", "_internal"].includes(e.name)) continue;
      walk(resolve(dir, e.name), out);
    } else if (/\.(tsx?|css)$/.test(e.name) && !e.name.endsWith(".d.ts")) {
      out.push(resolve(dir, e.name));
    }
  }
  return out;
}

const counts = {};
for (const scope of SCOPES) {
  for (const file of walk(scope)) {
    const rel = relative(ROOT, file).split(sep).join("/");
    let n = 0;
    for (const line of readFileSync(file, "utf8").split("\n")) {
      const scrub = line
        .replace(/\bltr:[^\s"`']+/g, " ")
        .replace(/\brtl:[^\s"`']+/g, " ");
      for (const pattern of PHYSICAL) if (pattern.test(scrub)) n += 1;
    }
    if (n > 0) counts[rel] = n;
  }
}

const write = process.argv.includes("--write");
if (write) {
  const sorted = Object.fromEntries(
    Object.entries(counts).sort(([a], [b]) => a.localeCompare(b)),
  );
  writeFileSync(BASELINE, JSON.stringify(sorted, null, 2) + "\n");
  const total = Object.values(sorted).reduce((a, b) => a + b, 0);
  console.log(
    `[fitness:rtl-baseline] baseline written — files=${Object.keys(sorted).length} values=${total}`,
  );
  process.exit(0);
}

const baseline = existsSync(BASELINE)
  ? JSON.parse(readFileSync(BASELINE, "utf8"))
  : {};
const added = [];
const reduced = [];
for (const [file, n] of Object.entries(counts)) {
  const was = baseline[file] ?? 0;
  if (n > was) added.push({ file, was, now: n });
  else if (n < was) reduced.push({ file, was, now: n });
}
for (const [file, was] of Object.entries(baseline)) {
  if (!(file in counts) && was > 0) reduced.push({ file, was, now: 0 });
}

const report = {
  schemaVersion: 1,
  fitness: "check-rtl-logical-baseline",
  files: Object.keys(counts).length,
  values: Object.values(counts).reduce((a, b) => a + b, 0),
  added,
  reduced,
  pass: added.length === 0,
};
mkdirSync(dirname(OUT), { recursive: true });
writeFileSync(OUT, JSON.stringify(report, null, 2) + "\n");

const total = report.values;
console.log(
  `[fitness:rtl-baseline] ${report.pass ? "PASS" : "FAIL"} — files=${report.files} values=${total} added=${added.length} reduced=${reduced.length}`,
);
if (added.length) {
  for (const a of added)
    console.log(
      `  ${a.file}: ${a.was} -> ${a.now} — use ms/me/ps/pe/start/end`,
    );
  console.log(
    "  a file went past its recorded count. Convert it, or run with --write only when a batch is finished.",
  );
  process.exit(1);
}
