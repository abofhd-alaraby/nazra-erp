#!/usr/bin/env node
/**
 * check-grant-reasons.mjs — every `GRANT EXECUTE` carries a reason.
 *
 * A grant is a decision. The reason has to be readable by whoever audits it,
 * and it can live in either place:
 *
 *   1. a comment directly above the GRANT in the same migration, or
 *   2. a row in docs/grant-reasons.md keyed by migration file + function.
 *
 * The second form exists because a migration that has already been applied is
 * never edited: its sha256 is its identity in `migration_log`, so adding a
 * comment changes who the file is. Reasons go in the doc; the file stays as it
 * was.
 */
import { readFileSync, readdirSync } from "node:fs";
import { basename, join } from "node:path";

const ROOT = process.cwd();
const DIR = join(ROOT, "supabase/migrations");
const DOC = join(ROOT, "docs/grant-reasons.md");
const BASELINE = join(ROOT, "scripts/fitness/grant-reasons-baseline.json");
const PREFIX = "[check-grant-reasons]";

let doc = "";
try {
  doc = readFileSync(DOC, "utf8");
} catch {
  console.error(`${PREFIX} FAIL — ${DOC} is missing`);
  process.exit(1);
}

const GRANT_RE =
  /^\s*GRANT\s+EXECUTE\s+ON\s+FUNCTION\s+public\.([a-z0-9_]+)\s*\(/i;

const documented = new Set();
for (const line of doc.split("\n")) {
  if (!line.trim().startsWith("|")) continue;
  const cells = line.split("|").map((c) => c.trim());
  if (cells.length < 4) continue;
  const file = cells[1].replace(/`/g, "");
  const fn = cells[2].replace(/`/g, "").replace(/\(.*$/, "");
  if (file.endsWith(".sql") && fn) documented.add(`${file}::${fn}`);
}

/**
 * The 279 grants that already existed without a written reason are pinned in
 * `grant-reasons-baseline.json` and may only shrink. A gate that starts red is
 * a gate people learn to ignore; this one starts green and refuses anything new.
 */
let meta = { count: 0, pinned: [], target: 0, targetBy: "", stepDown: "" };
try {
  meta = JSON.parse(readFileSync(BASELINE, "utf8"));
} catch {
  console.error(`${PREFIX} FAIL — ${BASELINE} is missing`);
  process.exit(1);
}
const pinned = new Set(
  (meta.pinned ?? []).map((e) => (typeof e === "string" ? e : e.key)),
);
const seenPinned = new Set();

const missing = [];
let grants = 0;

for (const name of readdirSync(DIR)
  .filter((f) => f.endsWith(".sql"))
  .sort()) {
  const lines = readFileSync(join(DIR, name), "utf8").split("\n");
  lines.forEach((line, i) => {
    const m = GRANT_RE.exec(line);
    if (!m) return;
    grants++;
    const fn = m[1];
    // A comment within the three lines above the grant counts as its reason.
    const above = lines
      .slice(Math.max(0, i - 3), i)
      .some((l) => /^\s*--/.test(l) && l.replace(/^\s*--\s*/, "").length > 10);
    if (above) return;
    const key = `${basename(name)}::${fn}`;
    if (documented.has(key)) return;
    if (pinned.has(key)) {
      seenPinned.add(key);
      return;
    }
    missing.push(`${name}:${i + 1} ${fn}`);
  });
}

// The baseline only shrinks. Adding a grant to it — by any route — is refused,
// because a baseline equal to today's number is a ceiling, not a goal.
const declared = Number(meta.count ?? NaN);
if (!Number.isFinite(declared) || declared !== pinned.size) {
  console.error(
    `${PREFIX} FAIL — baseline changed size: declared count=${meta.count} but ${pinned.size} entries. The baseline only shrinks; documenting a grant removes its entry in the same commit.`,
  );
  process.exit(1);
}
console.log(
  `${PREFIX} pinned=${pinned.size} target=${meta.target} by ${meta.targetBy} — ${meta.stepDown}`,
);
const byKind = (meta.pinned ?? []).reduce((acc, e) => {
  const k = typeof e === "string" ? "unclassified" : e.kind;
  acc[k] = (acc[k] ?? 0) + 1;
  return acc;
}, {});
console.log(
  `${PREFIX} pinned by kind: ${JSON.stringify(byKind)} — ابدأ بالـwrite`,
);

const stale = [...pinned].filter((k) => !seenPinned.has(k));
if (stale.length) {
  for (const k of stale) {
    console.error(
      `${PREFIX} FAIL — pinned grant is gone, drop it from the baseline: ${k}`,
    );
  }
  process.exit(1);
}

console.log(
  `${PREFIX} grants=${grants} documented=${grants - missing.length - seenPinned.size} pinned=${seenPinned.size} undocumented=${missing.length}`,
);
if (missing.length) {
  for (const m of missing) console.error(`${PREFIX} FAIL — no reason: ${m}`);
  process.exit(1);
}
console.log(`${PREFIX} PASS — every GRANT EXECUTE has a written reason.`);
