#!/usr/bin/env node
// Gate: no identifier from the published database in the repository.
//
// The rule is docs/REDACTION.md, not this file. This script only enforces it:
// a document number in the production shape, and a UUID that is not one of the
// documented fake forms, may not appear under the paths this gate covers.
//
// Shapes (from docs/REDACTION.md):
//   production document number   INV-YYYY-NNNNN        -> refused
//   fake document numbers        INV-0000-… / TEST-INV-… / TST-INV-… / DEMO-INV-… -> allowed
//   fake UUIDs                   00000000-… · 7e577012-0000-… · any UUID ending -000000000000 · all-zero -> allowed
//   any other UUID                                     -> refused
//
// A violation is printed as path:line + rule + shape. The value is never printed:
// a gate that echoes the identifier into a CI log has moved the leak, not closed it.
//
// Pre-existing hits are recorded in scripts/db/redaction-baseline.txt as
// "<count>\t<path>\t<rule>" — counts only, never values. A path may not gain hits,
// and a path that is not in the baseline may not have any. The baseline only
// shrinks: the fix is to fake the value, not to re-record it.
//
// usage:
//   node scripts/db/check-redaction.mjs                       # tree under supabase/
//   node scripts/db/check-redaction.mjs --paths supabase,src  # wider tree
//   node scripts/db/check-redaction.mjs --history origin/main..HEAD
//   node scripts/db/check-redaction.mjs --write-baseline      # record current hits
//
// exit: 0 clean · 1 violations · 2 cannot check
import { readdirSync, readFileSync, writeFileSync, statSync, existsSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { join, dirname, extname } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const BASELINE = process.env.REDACTION_BASELINE ?? join(HERE, "redaction-baseline.txt");
const argv = process.argv.slice(2);
const arg = (name, dflt) => {
  const i = argv.indexOf(name);
  return i >= 0 && argv[i + 1] ? argv[i + 1] : dflt;
};
const PATHS = arg("--paths", "supabase").split(",").map((p) => p.trim()).filter(Boolean);
const HISTORY = arg("--history", null);
const WRITE = argv.includes("--write-baseline");

const UUID = /\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b/g;
const DOCNO = /\bINV-\d{4}-\d{5}\b/g;
const FAKE_DOCNO = /^INV-0000-/;
const fakeUuid = (u) =>
  [...u.replace(/-/g, "")].every((c) => c === "0") ||
  u.startsWith("00000000-") ||
  u.startsWith("7e577012-0000-") ||
  u.endsWith("-000000000000");
const shape = (s) => s.replace(/\d/g, "d").replace(/[a-f]/g, "a");

function scanText(text) {
  const hits = [];
  for (const m of text.matchAll(DOCNO)) if (!FAKE_DOCNO.test(m[0])) hits.push({ rule: "production-docno", shape: "INV-dddd-ddddd" });
  for (const m of text.matchAll(UUID)) if (!fakeUuid(m[0])) hits.push({ rule: "uuid-not-fake", shape: shape(m[0]) });
  return hits;
}

const TEXT_EXT = new Set([".sql", ".md", ".ts", ".tsx", ".js", ".mjs", ".json", ".yml", ".yaml", ".txt", ".toml", ".sh"]);
function walk(p, out = []) {
  let st;
  try { st = statSync(p); } catch { return out; }
  if (st.isDirectory()) {
    for (const e of readdirSync(p)) {
      if (e === "node_modules" || e === ".git") continue;
      walk(join(p, e), out);
    }
  } else if (TEXT_EXT.has(extname(p)) || extname(p) === "") out.push(p);
  return out;
}

const baseline = new Map();
if (existsSync(BASELINE)) {
  for (const line of readFileSync(BASELINE, "utf8").split("\n")) {
    const t = line.trim();
    if (!t || t.startsWith("#")) continue;
    const [count, path, rule] = t.split("\t");
    if (!count || !path || !rule) { console.error(`FAIL: baseline line is not "<count>\\t<path>\\t<rule>": ${t}`); process.exit(2); }
    baseline.set(`${path}\t${rule}`, Number(count));
  }
} else if (!WRITE) {
  console.error(`FAIL: baseline not found: ${BASELINE}. A gate without its baseline cannot pass.`);
  process.exit(2);
}

// ---------- tree ----------
if (!HISTORY) {
  const counts = new Map();
  const lines = [];
  for (const root of PATHS) {
    for (const f of walk(root)) {
      const text = readFileSync(f, "utf8");
      text.split("\n").forEach((line, i) => {
        for (const h of scanText(line)) {
          const key = `${f}\t${h.rule}`;
          counts.set(key, (counts.get(key) ?? 0) + 1);
          lines.push(`${f}:${i + 1} rule=${h.rule} shape=${h.shape}`);
        }
      });
    }
  }
  if (WRITE) {
    const out = [...counts.entries()].sort().map(([k, v]) => `${v}\t${k}`);
    writeFileSync(BASELINE, "# <count>\t<path>\t<rule> — counts only, never values. docs/REDACTION.md is the rule.\n" + out.join("\n") + "\n");
    console.log(`recorded ${out.length} baseline line(s) in ${BASELINE}`);
    process.exit(0);
  }
  const violations = [];
  for (const [key, n] of counts) {
    const allowed = baseline.get(key) ?? 0;
    if (n > allowed) violations.push({ key, n, allowed });
  }
  console.log(`scanned ${PATHS.join(",")}: ${counts.size} path/rule pair(s) with hits, baseline covers ${baseline.size}`);
  for (const v of violations) {
    const [path, rule] = v.key.split("\t");
    console.error(`FAIL: ${path} has ${v.n} ${rule} hit(s), baseline allows ${v.allowed}`);
  }
  for (const l of lines) if (violations.some((v) => l.startsWith(v.key.split("\t")[0] + ":"))) console.error(`  ${l}`);
  if (violations.length) {
    console.error("\nAn identifier from the published database may not be in this repository (docs/REDACTION.md).");
    console.error("Replace it with one of the documented fake forms; do not re-record the baseline.");
    process.exit(1);
  }
  console.log("OK: no production-shaped document number and no non-fake UUID beyond the baseline");
  process.exit(0);
}

// ---------- history ----------
const range = HISTORY;
const log = execFileSync("git", ["log", "-p", "--no-color", "--format=@@%H %ad %s", "--date=short", range, "--", ...PATHS], {
  maxBuffer: 512 * 1024 * 1024,
  encoding: "utf8",
});
let commit = null;
const found = [];
for (const line of log.split("\n")) {
  const head = line.match(/^@@([0-9a-f]{40}) /);
  if (head) { commit = line.slice(2); continue; }
  if (line.startsWith("@@")) continue; // a diff hunk, not a commit header
  if (!line.startsWith("+") || line.startsWith("+++")) continue;
  const hits = scanText(line);
  for (const h of hits) found.push({ commit, rule: h.rule, shape: h.shape });
}
const uniq = [...new Set(found.map((f) => `${f.commit}\t${f.rule}`))];
console.log(`history ${range} over ${PATHS.join(",")}: ${found.length} hit(s) in ${uniq.length} commit/rule pair(s)`);
if (found.length) {
  for (const u of uniq) {
    const [c, rule] = u.split("\t");
    const n = found.filter((f) => f.commit === c && f.rule === rule).length;
    console.error(`FAIL: commit ${c} adds ${n} ${rule} hit(s)`);
  }
  console.error("\nAn identifier from the published database entered the history through these commits (docs/REDACTION.md).");
  process.exit(1);
}
console.log("OK: no production-shaped document number and no non-fake UUID added in this range");
