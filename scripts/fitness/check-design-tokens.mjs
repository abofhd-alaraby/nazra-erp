#!/usr/bin/env node
/**
 * Fitness — no new hardcoded colour or type size.
 *
 * The screens now read their colours and type sizes from the tokens in
 * `src/styles.css` and `src/ui/tokens/**`. This check is what keeps that true:
 * a new `#1f2937`, `rgb(...)`, `text-[13px]`, `bg-[#fff]` or `bg-emerald-500`
 * fails CI.
 *
 * The Tailwind palette rule (`{property}-{palette}-{shade}`) is the one that was
 * missing: `check-shell-token-only` caught palette classes inside
 * `src/ui/layout` + `src/ui/providers` only, so the 622 uses left in the rest of
 * `src/` had no gate at all. It now runs over every file here.
 *
 * Existing code still carries some of these, so the check runs against a
 * baseline (`design-tokens-baseline.json`): each file may keep the violations it
 * already had, and not one more. A file that drops below its baseline is fine;
 * run `node scripts/fitness/check-design-tokens.mjs --update-baseline` to lock the
 * improvement in and shrink the list.
 *
 * Exempt: token definitions (`src/ui/tokens/**`), the stylesheet, tests and demos.
 */
import { readFileSync, writeFileSync, readdirSync, statSync } from "node:fs";
import { dirname, relative, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = dirname(fileURLToPath(import.meta.url));
const ROOT = resolve(__dirname, "../..");
const SRC = resolve(ROOT, "src");
const BASELINE = resolve(__dirname, "design-tokens-baseline.json");
const EXCEPTIONS = resolve(__dirname, "design-token-exceptions.json");

const SKIP_DIRS = new Set(["__tests__", "__demo__", "node_modules"]);
const SKIP_FILES = [/\.test\.tsx?$/, /\.spec\.tsx?$/];
/** Token sources are where literal values are allowed to live. */
const EXEMPT_PREFIXES = [`src${sep}ui${sep}tokens${sep}`];

const RULES = [
  {
    key: "hex",
    why: "hardcoded hex colour — use a token (bg-primary, text-muted-foreground, …)",
    pattern: /#[0-9a-fA-F]{3,8}\b/g,
  },
  {
    key: "rgb",
    why: "hardcoded rgb()/rgba() colour — use a token or hsl(var(--…))",
    pattern: /\brgba?\s*\(/g,
  },
  {
    key: "textpx",
    why: "hardcoded font size — use the scale (text-3xs, text-2xs, text-xs, text-sm, text-base, …)",
    pattern: /\btext-\[\d+(?:\.\d+)?px\]/g,
  },
  {
    key: "colorUtil",
    why: "arbitrary colour utility — use a token class",
    pattern:
      /\b(?:bg|text|border|ring|from|via|to|fill|stroke)-\[#[0-9a-fA-F]{3,8}\]/g,
  },
  {
    key: "palette",
    why: "tailwind palette utility — use a semantic token (bg-primary, text-muted-foreground, …)",
    // Any `{property}-{palette}-{shade}`, including inside a variant
    // (`dark:`, `hover:`, `group-[.destructive]:`). Bare `text-white` /
    // `bg-black` are tracked separately, not by this rule.
    pattern:
      /\b(?:bg|text|border|border-[xytrblse]|ring|ring-offset|fill|stroke|from|via|to|divide|outline|shadow|accent|caret|decoration|placeholder)-(?:slate|gray|zinc|neutral|stone|red|orange|amber|yellow|lime|green|emerald|teal|cyan|sky|blue|indigo|violet|purple|fuchsia|pink|rose)-\d{2,3}\b/g,
  },
];

function walk(dir, out = []) {
  for (const entry of readdirSync(dir)) {
    if (SKIP_DIRS.has(entry)) continue;
    const full = resolve(dir, entry);
    if (statSync(full).isDirectory()) walk(full, out);
    else if (
      /\.(tsx?|jsx?)$/.test(entry) &&
      !SKIP_FILES.some((re) => re.test(entry))
    )
      out.push(full);
  }
  return out;
}

function countIn(file) {
  const rel = relative(ROOT, file);
  if (EXEMPT_PREFIXES.some((p) => rel.startsWith(p))) return null;
  const text = readFileSync(file, "utf8");
  const hits = {};
  for (const rule of RULES) {
    const found = text.match(rule.pattern);
    if (found) hits[rule.key] = found.length;
  }
  return Object.keys(hits).length ? hits : null;
}

const files = walk(SRC);
const current = {};
const samples = {};
for (const file of files) {
  const hits = countIn(file);
  if (!hits) continue;
  const rel = relative(ROOT, file).split(sep).join("/");
  current[rel] = hits;
  samples[rel] = {};
  const text = readFileSync(file, "utf8");
  for (const rule of RULES) {
    if (!hits[rule.key]) continue;
    samples[rel][rule.key] = [...new Set(text.match(rule.pattern) || [])].slice(
      0,
      3,
    );
  }
}

if (process.argv.includes("--update-baseline")) {
  const sorted = Object.fromEntries(
    Object.entries(current).sort(([a], [b]) => a.localeCompare(b)),
  );
  writeFileSync(BASELINE, JSON.stringify(sorted, null, 2) + "\n");
  const total = Object.values(sorted).reduce(
    (sum, h) => sum + Object.values(h).reduce((a, b) => a + b, 0),
    0,
  );
  console.log(
    `design-tokens baseline written: ${Object.keys(sorted).length} files, ${total} values`,
  );
  process.exit(0);
}

let baseline = {};
try {
  baseline = JSON.parse(readFileSync(BASELINE, "utf8"));
} catch {
  console.error(
    "design-tokens: baseline missing — run with --update-baseline once.",
  );
  process.exit(1);
}

const exceptionErrors = [];
const exceptions = new Map();
try {
  const entries = JSON.parse(readFileSync(EXCEPTIONS, "utf8"));
  if (!Array.isArray(entries)) throw new Error("expected a JSON array");
  for (const entry of entries) {
    if (!entry || typeof entry.file !== "string" || !entry.file) {
      exceptionErrors.push("design-token exception has no file path");
      continue;
    }
    if (typeof entry.reason !== "string" || entry.reason.trim().length < 15) {
      exceptionErrors.push(
        `design-token exception has no written reason: ${entry.file}`,
      );
      continue;
    }
    if (exceptions.has(entry.file)) {
      exceptionErrors.push(`duplicate design-token exception: ${entry.file}`);
      continue;
    }
    exceptions.set(entry.file, entry.reason);
  }
} catch (error) {
  if (error.code !== "ENOENT")
    exceptionErrors.push(
      `could not read design-token exceptions: ${error.message}`,
    );
}

for (const file of exceptions.keys()) {
  const hits = current[file] || {};
  const allowed = baseline[file] || {};
  const stillOverBudget = Object.entries(hits).some(
    ([key, count]) => count > (allowed[key] || 0),
  );
  if (!stillOverBudget)
    exceptionErrors.push(`stale design-token exception: ${file}`);
}

const problems = [];
for (const [file, hits] of Object.entries(current)) {
  if (exceptions.has(file)) continue;
  const allowed = baseline[file] || {};
  for (const [key, count] of Object.entries(hits)) {
    const budget = allowed[key] || 0;
    if (count > budget) {
      const rule = RULES.find((r) => r.key === key);
      problems.push({
        file,
        rule: key,
        found: count,
        allowed: budget,
        why: rule.why,
        examples: samples[file][key],
      });
    }
  }
}

const fixed = [];
for (const [file, hits] of Object.entries(baseline)) {
  if (exceptions.has(file)) continue;
  for (const [key, budget] of Object.entries(hits)) {
    const now = (current[file] || {})[key] || 0;
    if (now < budget) fixed.push(`${file} (${key}: ${budget} → ${now})`);
  }
}

if (problems.length || exceptionErrors.length) {
  console.error(
    "design-tokens: new hardcoded values or exception errors found\n",
  );
  for (const p of problems) {
    console.error(
      `  ${p.file}  [${p.rule}] ${p.found} found, ${p.allowed} allowed`,
    );
    console.error(`    ${p.why}`);
    if (p.examples?.length) console.error(`    e.g. ${p.examples.join(", ")}`);
  }
  for (const error of exceptionErrors) console.error(`  EXCEPTION: ${error}`);
  if (problems.length)
    console.error(
      `\n${problems.length} file(s) over budget. Use a token. The baseline is not a way to accept a new` +
        ` value: an entry only ever shrinks, and adding one is a decision for review, not for this script.`,
    );
  process.exit(1);
}

if (fixed.length) {
  console.log(
    `design-tokens: ${fixed.length} baseline entr(ies) can be tightened (a maintainer shrinks it).`,
  );
}
const total = Object.values(current).reduce(
  (sum, h) => sum + Object.values(h).reduce((a, b) => a + b, 0),
  0,
);
console.log(
  `design-tokens: ok (${total} remaining in ${Object.keys(current).length} files; ${exceptions.size} documented exception(s))`,
);
