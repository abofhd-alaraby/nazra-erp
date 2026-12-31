#!/usr/bin/env node
/**
 * check-no-raw-colors.mjs — enforcing.
 * Feature code must reference colours through the design tokens (CSS vars via
 * Tailwind roles). Raw hex / rgb( / hsl( literals in TS/TSX fail.
 *
 * Two ways a file may hold a raw colour:
 *   1. It is listed in the allowlist, with a written reason on the same entry.
 *   2. It does not exist.
 *
 * The allowlist only shrinks. An entry with no reason, or an entry whose file
 * no longer holds a raw colour, fails the check — so the list can never
 * quietly grow or rot.
 *
 * Allowlist: scripts/audits/output/wave2-discovery/raw-colors-allowlist.json
 *   [{ "file": "src/…", "reason": "why this colour cannot be a token" }]
 */
import { readdirSync, readFileSync, statSync, existsSync } from "node:fs";
import { join, extname, relative } from "node:path";

const ROOT = process.cwd();
const SRC = join(ROOT, "src");
const ALLOWLIST_PATH = join(
  ROOT,
  "scripts/audits/output/wave2-discovery/raw-colors-allowlist.json",
);
const EXCLUDE = [
  "src/ui/tokens",
  "src/kernel",
  "src/platform",
  "src/integrations/supabase",
  // PDF/print output rendered by an external engine outside the app theme —
  // must ship concrete colours. See ADR-0028 §Print-Exempt.
  "src/lib/pdf",
  "src/components/print",
];
const EXTS = new Set([".ts", ".tsx"]);
// Match valid CSS hex lengths only. A numeric invoice identifier such as
// #2026-0001 is not a colour, even though its first four digits look like
// CSS #RGBA. Fragment links like #features and the Invoice #123 text fixture
// are identifiers, not colours.
const HEX_RE =
  /#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})(?![\w-])/g;
const FUNCTION_RE = /\brgba?\(\s*\d|\bhsla?\(\s*\d/;

function hasRawColour(line) {
  for (const match of line.matchAll(HEX_RE)) {
    const before = line.slice(0, match.index);
    if (/\bInvoice\s*$/i.test(before)) continue;
    return true;
  }
  return FUNCTION_RE.test(line);
}

function walk(dir, acc = []) {
  for (const name of readdirSync(dir)) {
    if (name.startsWith(".")) continue;
    const full = join(dir, name);
    const rel = relative(ROOT, full).replace(/\\/g, "/");
    if (EXCLUDE.some((d) => rel === d || rel.startsWith(d + "/"))) continue;
    if (rel.includes("__tests__") || rel.includes("__demo__")) continue;
    const s = statSync(full);
    if (s.isDirectory()) walk(full, acc);
    else if (EXTS.has(extname(name))) acc.push(rel);
  }
  return acc;
}

const raw = existsSync(ALLOWLIST_PATH)
  ? JSON.parse(readFileSync(ALLOWLIST_PATH, "utf8"))
  : [];
const problems = [];
const allow = new Map();
for (const entry of raw) {
  if (typeof entry === "string") {
    problems.push(`allowlist entry without a reason: ${entry}`);
    allow.set(entry, "");
    continue;
  }
  if (!entry || typeof entry.file !== "string" || !entry.file) {
    problems.push("allowlist entry with no file path");
    continue;
  }
  if (typeof entry.reason !== "string" || entry.reason.trim().length < 15) {
    problems.push(`allowlist entry has no written reason: ${entry.file}`);
    allow.set(entry.file, "");
    continue;
  }
  allow.set(entry.file, entry.reason);
}

const offenders = new Set();
for (const rel of walk(SRC)) {
  const src = readFileSync(join(ROOT, rel), "utf8");
  for (const line of src.split("\n")) {
    if (/^\s*(\/\/|\*|\/\*)/.test(line)) continue;
    if (hasRawColour(line)) {
      offenders.add(rel);
      break;
    }
  }
}

const unlisted = [...offenders].filter((f) => !allow.has(f)).sort();
const stale = [...allow.keys()].filter((f) => !offenders.has(f)).sort();

console.log(
  `[check-no-raw-colors] allowlist=${allow.size} current=${offenders.size} unlisted=${unlisted.length} stale=${stale.length}`,
);
for (const f of unlisted)
  console.log(
    `  RAW COLOUR NOT ALLOWED: ${f} — use a token (hsl(var(--…)) or a Tailwind role)`,
  );
for (const f of stale)
  console.log(
    `  STALE ALLOWLIST ENTRY: ${f} — it holds no raw colour now; delete the entry`,
  );
for (const p of problems) console.log(`  ALLOWLIST: ${p}`);

if (unlisted.length + stale.length + problems.length > 0) {
  console.error("[check-no-raw-colors] FAIL");
  process.exit(1);
}
console.log("[check-no-raw-colors] PASS");
