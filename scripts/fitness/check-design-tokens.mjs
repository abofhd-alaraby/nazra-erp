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
 * already had, and not one more.
 *
 * Shrinking the baseline is a hand edit, not a script run. `--update-baseline`
 * rewrites every entry to whatever the code has at that moment, and a rise
 * becoming the budget is the one move this file exists to refuse: so it refuses
 * it. Any entry above its recorded budget makes the write fail and nothing is
 * written. `--allow-raise` is the explicit signature for re-deriving the whole
 * baseline from a tree someone has reviewed, and the diff still has to be read.
 * The `_note` key (the reason for each recorded debt entry) is carried over, but
 * the entries it explains may have changed under it.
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

/**
 * Remove comments before matching, keeping strings intact.
 *
 * A comment that says "the partner's review of #101, item 5" is not a colour,
 * but `#[0-9a-fA-F]{3,8}` read `#101` as `#110011` and failed the gate on a file
 * whose colours are all tokens. That is the same class of bug as reading the
 * baseline's `_note` as a file: a check that counts something other than what it
 * says it counts.
 *
 * Comments go, string contents stay (a literal colour lives in a className, and
 * `"https://…"` must not be read as the start of a comment), and a regex literal
 * is copied whole so a quote inside `/["']/` cannot open a string and swallow the
 * rest of the file.
 */
function stripComments(src) {
  let out = "";
  let i = 0;
  const n = src.length;
  while (i < n) {
    const c = src[i];
    const next = src[i + 1];
    if (c === "/" && next === "/") {
      while (i < n && src[i] !== "\n") i++;
      continue;
    }
    if (c === "/" && next === "*") {
      i += 2;
      while (i < n && !(src[i] === "*" && src[i + 1] === "/")) i++;
      i += 2;
      continue;
    }
    if (c === '"' || c === "'" || c === "`") {
      const quote = c;
      out += c;
      i++;
      while (i < n) {
        if (src[i] === "\\") {
          out += src[i] + (src[i + 1] ?? "");
          i += 2;
          continue;
        }
        out += src[i];
        if (src[i] === quote) {
          i++;
          break;
        }
        i++;
      }
      continue;
    }
    if (c === "/") {
      const prev = out.replace(/\s+$/, "").slice(-1);
      if (prev === "" || "(,=:[!&|?{};+-*%~^<>".includes(prev)) {
        out += c;
        i++;
        let inClass = false;
        while (i < n) {
          const ch = src[i];
          if (ch === "\\") {
            out += ch + (src[i + 1] ?? "");
            i += 2;
            continue;
          }
          if (ch === "\n") break;
          if (ch === "[") inClass = true;
          else if (ch === "]") inClass = false;
          else if (ch === "/" && !inClass) {
            out += ch;
            i++;
            break;
          }
          out += ch;
          i++;
        }
        continue;
      }
    }
    out += c;
    i++;
  }
  return out;
}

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
  const text = stripComments(readFileSync(file, "utf8"));
  const hits = {};
  for (const rule of RULES) {
    const found = text.match(rule.pattern);
    if (found) hits[rule.key] = found.length;
  }
  return Object.keys(hits).length ? hits : null;
}

// A self-test, because the failure this file keeps having is a counter that
// measures something other than what it says. Run: --self-test.
if (process.argv.includes("--self-test")) {
  const count = (text, key) => {
    const rule = RULES.find((r) => r.key === key);
    return (stripComments(text).match(rule.pattern) || []).length;
  };
  const cases = [
    [
      "a comment naming a PR is not a colour",
      count("// review of #101, item 5", "hex"),
      0,
    ],
    ["a block comment is not a colour", count("/* #fff and #101 */", "hex"), 0],
    [
      "a comment is not a size",
      count("// text-[13px] used to live here", "textpx"),
      0,
    ],
    [
      "a real hex outside a comment is still caught",
      count('className="bg-[#ff0000]"', "colorUtil"),
      1,
    ],
    [
      "a real size outside a comment is still caught",
      count('className="text-[13px]"', "textpx"),
      1,
    ],
    [
      "a url is not the start of a comment",
      count('const u = "https://x.dev/a"; const c = "#00ff00";', "hex"),
      1,
    ],
    [
      "a quote inside a regex does not swallow the file",
      count('const re = /["\']/g; const c = "#123456";', "hex"),
      1,
    ],
  ];
  let failed = 0;
  for (const [name, got, want] of cases) {
    if (got !== want) {
      console.error(`self-test FAIL: ${name} — got ${got}, want ${want}`);
      failed++;
    }
  }
  if (failed) {
    console.error(`self-test: ${failed} of ${cases.length} failed`);
    process.exit(1);
  }
  console.log(`self-test: ok (${cases.length} cases)`);
  process.exit(0);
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
  const text = stripComments(readFileSync(file, "utf8"));
  for (const rule of RULES) {
    if (!hits[rule.key]) continue;
    samples[rel][rule.key] = [...new Set(text.match(rule.pattern) || [])].slice(
      0,
      3,
    );
  }
}

if (process.argv.includes("--update-baseline")) {
  // A rise is the one thing this file exists to refuse, so the write path has to
  // refuse it too, not print a warning and write it anyway: the console line is
  // read once and the committed file is forever. `--allow-raise` is the explicit
  // signature for the one legitimate use, re-deriving the whole baseline from a
  // tree someone has reviewed, and it has to be typed on purpose.
  let prev = {};
  try {
    prev = JSON.parse(readFileSync(BASELINE, "utf8"));
  } catch {
    prev = {};
  }
  const raises = [];
  for (const [file, hits] of Object.entries(current)) {
    for (const [key, count] of Object.entries(hits)) {
      const budget = (prev[file] || {})[key] || 0;
      if (count > budget)
        raises.push(`${file} (${key}: ${budget} -> ${count})`);
    }
  }
  if (raises.length && !process.argv.includes("--allow-raise")) {
    console.error(
      "design-tokens: refusing to write a baseline that records a rise\n",
    );
    for (const r of raises) console.error(`  ${r}`);
    console.error(
      `\n${raises.length} entr(ies) above their recorded budget. Use a token, or pass` +
        ` --allow-raise if you are re-deriving the whole baseline from a reviewed tree.`,
    );
    process.exit(1);
  }
  const sorted = Object.fromEntries(
    Object.entries(current).sort(([a], [b]) => a.localeCompare(b)),
  );
  // `_note` records why each debt entry exists. It is not a file, and the counts
  // written below are the current ones, so a rise is recorded here as a budget.
  let note;
  try {
    note = JSON.parse(readFileSync(BASELINE, "utf8"))._note;
  } catch {
    note = undefined;
  }
  const written = note ? { _note: note, ...sorted } : sorted;
  writeFileSync(BASELINE, JSON.stringify(written, null, 2) + "\n");
  const total = Object.values(sorted).reduce(
    (sum, h) => sum + Object.values(h).reduce((a, b) => a + b, 0),
    0,
  );
  console.log(
    `design-tokens baseline written: ${Object.keys(sorted).length} files, ${total} values`,
  );
  if (raises.length) {
    console.log(
      `--allow-raise: ${raises.length} entr(ies) were written above their previous` +
        " budget. Read `git diff` before committing.",
    );
  }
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

const problems = [];
for (const [file, hits] of Object.entries(current)) {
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
  // The baseline is a map of file -> {rule: count}. `_note` breaks that shape:
  // it is a string, and iterating it walked its characters and counted the digits
  // inside it as entries that "can be tightened". Check the shape, not the name:
  // anything that is not an object of counts is documentation and is skipped.
  if (typeof hits !== "object" || hits === null) continue;
  if (file.startsWith("_")) continue;
  for (const [key, budget] of Object.entries(hits)) {
    const now = (current[file] || {})[key] || 0;
    if (now < budget) fixed.push(`${file} (${key}: ${budget} → ${now})`);
  }
}

if (problems.length) {
  console.error("design-tokens: new hardcoded values found\n");
  for (const p of problems) {
    console.error(
      `  ${p.file}  [${p.rule}] ${p.found} found, ${p.allowed} allowed`,
    );
    console.error(`    ${p.why}`);
    if (p.examples?.length) console.error(`    e.g. ${p.examples.join(", ")}`);
  }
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
  `design-tokens: ok (${total} remaining in ${Object.keys(current).length} files, all within baseline)`,
);
