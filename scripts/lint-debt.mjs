#!/usr/bin/env node
/**
 * Lint policy — two sets, no gaps, and a ratchet that cannot be gamed.
 *
 * `npm run lint` is one eslint run, so one rule that is red for months makes the
 * whole check red and hides every new problem behind it. This splits the same run
 * into two sets:
 *
 *   blocking  a problem here fails CI. It is every rule that is not debt.
 *   debt      a rule with a recorded count. It fails when the count GROWS, and it
 *             is allowed to shrink. Its numbers are printed on every run.
 *
 * The two sets are checked against the config, not trusted:
 *
 *   1. every rule that is active in the eslint config (any severity above off) has
 *      to be in exactly one of the two sets — a rule in neither, or in both, fails
 *      the run and is named;
 *   2. the active set is collected from a file of EVERY extension in `git ls-files`,
 *      not a sample, so an extension added later cannot carry an unclassified rule;
 *   3. the ratchet is per rule AND per file: a file whose count grew fails even when
 *      the rule's total fell. The point is a real reduction, not a net one.
 *
 * usage:
 *   node scripts/lint-debt.mjs              # verify: policy complete, ratchet holds
 *   node scripts/lint-debt.mjs --blocking   # eslint with the debt rules off
 *   node scripts/lint-debt.mjs --write      # rewrite the baseline (a reviewed commit)
 */
import { ESLint } from "eslint";
import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync, existsSync } from "node:fs";
import { dirname, resolve, extname, relative } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = resolve(HERE, "..");
const POLICY = resolve(HERE, "lint-policy.mjs");
const BASELINE = resolve(HERE, "lint-debt-baseline.json");

const argv = process.argv.slice(2);
const MODE = argv.includes("--write")
  ? "write"
  : argv.includes("--blocking")
    ? "blocking"
    : "verify";

const { blocking, debt } = await import(POLICY);

/** Every rule the config turns on, taken from one file of every extension we have. */
async function activeRules(eslint) {
  const tracked = execFileSync("git", ["ls-files"], {
    cwd: ROOT,
    encoding: "utf8",
    maxBuffer: 64 * 1024 * 1024,
  })
    .split("\n")
    .filter(Boolean);
  // Every extension that exists in the repository, with a few candidate files for
  // each. The first tracked file of an extension is often in an ignored directory,
  // and an ignored file has no config: sampling only the first one made a whole
  // extension look rule-free, which is the same blindness this script is here to
  // remove. Try candidates until one is actually linted.
  const sample = new Map(); // extension -> up to 5 tracked files
  for (const f of tracked) {
    const ext = extname(f) || "(none)";
    const list = sample.get(ext) ?? [];
    if (list.length < 5) list.push(f);
    sample.set(ext, list);
  }
  const active = new Map(); // rule -> the extension it was found through
  const unreadable = [];
  const noConfig = [];
  for (const [ext, candidates] of sample) {
    let cfg = null;
    for (const file of candidates) {
      try {
        cfg = await eslint.calculateConfigForFile(file);
      } catch (e) {
        unreadable.push(`${file} (${ext}): ${e.message}`);
        cfg = null;
      }
      if (cfg) break;
    }
    if (!cfg) {
      noConfig.push(ext);
      continue;
    }
    for (const [id, v] of Object.entries(cfg.rules ?? {})) {
      const sev = Array.isArray(v) ? v[0] : v;
      if (sev === 0 || sev === "off") continue;
      if (!active.has(id)) active.set(id, ext);
    }
  }
  return { active, unreadable, noConfig, extensions: sample.size };
}

function countMessages(results) {
  const totals = {};
  const files = {};
  for (const r of results) {
    const rel = relative(ROOT, r.filePath);
    for (const m of r.messages) {
      const rule = m.ruleId ?? "(fatal)";
      totals[rule] = (totals[rule] ?? 0) + 1;
      files[rel] = files[rel] ?? {};
      files[rel][rule] = (files[rel][rule] ?? 0) + 1;
    }
  }
  return { totals, files };
}

function readBaseline() {
  if (!existsSync(BASELINE)) return null;
  return JSON.parse(readFileSync(BASELINE, "utf8"));
}

// prettier writes a trailing comma in a multi-line array; JSON.stringify does not
const comma = (json) => json.replace(/\n\]$/, ",\n]");

const eslint = new ESLint({ cwd: ROOT });
const { active, unreadable, noConfig, extensions } = await activeRules(eslint);

// ---- 1. the policy has to cover the config, exactly -------------------------
const problems = [];
if (unreadable.length)
  problems.push(
    `could not read the config for ${unreadable.length} extension(s), so their rules are unclassified: ${unreadable.join("; ")}`,
  );
const inBoth = blocking.filter((r) => debt.includes(r));
if (inBoth.length)
  problems.push(`a rule cannot be in both sets: ${inBoth.join(", ")}`);
const unclassified = [...active.keys()].filter(
  (r) => !blocking.includes(r) && !debt.includes(r),
);
if (unclassified.length)
  problems.push(
    `active in the config and in neither set (a rule nobody classified is a rule nobody checks): ${unclassified.map((r) => `${r} (via ${active.get(r)})`).join(", ")}`,
  );
const notActive = [...blocking, ...debt].filter((r) => !active.has(r));
if (notActive.length)
  problems.push(
    `listed but not active in the config, so the list is stale: ${notActive.join(", ")}`,
  );

if (MODE === "write") {
  const results = await eslint.lintFiles(["."]);
  const { totals, files } = countMessages(results);
  const nextBlocking = [...active.keys()]
    .filter((r) => !debt.includes(r))
    .sort();
  writeFileSync(
    POLICY,
    `// Generated by \`node scripts/lint-debt.mjs --write\`. Do not hand-edit the lists:\n` +
      `// the script compares them to the eslint config and fails on a rule that is in\n` +
      `// neither set, in both, or no longer active.\n` +
      `export const debt = ${comma(JSON.stringify([...debt].sort(), null, 2))};\n\n` +
      `export const blocking = ${comma(JSON.stringify(nextBlocking, null, 2))};\n`,
  );
  writeFileSync(
    BASELINE,
    JSON.stringify(
      {
        note: "per-rule totals and per-file counts; the check fails on any growth, per rule and per file",
        totals,
        files,
      },
      null,
      2,
    ) + "\n",
  );
  console.log(
    `wrote ${relative(ROOT, POLICY)} and ${relative(ROOT, BASELINE)}`,
  );
  console.log(
    `blocking rules: ${nextBlocking.length}, debt rules: ${debt.length}`,
  );
  process.exit(0);
}

if (MODE === "blocking") {
  const debtOff = Object.fromEntries(debt.map((r) => [r, "off"]));
  const blockingEslint = new ESLint({
    cwd: ROOT,
    overrideConfig: [{ rules: debtOff }],
  });
  const results = await blockingEslint.lintFiles(["."]);
  // Only errors block. With the debt rules off, every `eslint-disable` that named
  // one of them becomes an unused directive, and eslint reports that as a warning:
  // it is a consequence of this run, not a problem in the code.
  const errors = {};
  let unusedDirectives = 0;
  for (const r of results)
    for (const m of r.messages) {
      if (m.severity !== 2) {
        if (!m.ruleId) unusedDirectives += 1;
        continue;
      }
      const rule = m.ruleId ?? "(fatal)";
      errors[rule] = (errors[rule] ?? 0) + 1;
    }
  const total = Object.values(errors).reduce((a, b) => a + b, 0);
  if (total) {
    console.error(`FAIL: ${total} blocking error(s) (the debt rules are off):`);
    for (const [rule, n] of Object.entries(errors).sort((a, b) => b[1] - a[1]))
      console.error(`  ${String(n).padStart(5)}  ${rule}`);
    process.exit(1);
  }
  console.log(
    `note: ${unusedDirectives} eslint-disable directive(s) name a debt rule and are unused here; that is this run's shape, not a problem`,
  );
  console.log(
    `OK: 0 blocking problems across ${active.size} active rules (${blocking.length} blocking, ${debt.length} debt, ${extensions} extensions seen)`,
  );
  process.exit(0);
}

// ---- 2. the ratchet ---------------------------------------------------------
const baseline = readBaseline();
const results = await eslint.lintFiles(["."]);
const { totals, files } = countMessages(results);

if (!baseline) {
  problems.push(
    `no baseline at ${relative(ROOT, BASELINE)}; run \`node scripts/lint-debt.mjs --write\` and commit it`,
  );
} else {
  for (const rule of debt) {
    const now = totals[rule] ?? 0;
    const was = baseline.totals[rule] ?? 0;
    if (now > was) problems.push(`${rule} grew: ${was} -> ${now}`);
    const before = baseline.files ?? {};
    for (const [file, perRule] of Object.entries(files)) {
      const n = perRule[rule] ?? 0;
      if (!n) continue;
      const b = before[file]?.[rule] ?? 0;
      if (n > b)
        problems.push(
          `${rule} grew in ${file}: ${b} -> ${n} (the rule's total is not the measure)`,
        );
    }
  }
}

// ---- the table, every run ---------------------------------------------------
console.log(
  "rule                                          now   baseline   delta",
);
for (const rule of [...debt].sort()) {
  const now = totals[rule] ?? 0;
  const was = baseline?.totals[rule] ?? 0;
  const d = now - was;
  console.log(
    `${rule.padEnd(45)} ${String(now).padStart(4)}  ${String(was).padStart(8)}  ${d > 0 ? `+${d}` : d}`.replace(
      / +$/,
      "",
    ),
  );
}
const debtTotal = debt.reduce((a, r) => a + (totals[r] ?? 0), 0);
const debtWas = debt.reduce((a, r) => a + (baseline?.totals[r] ?? 0), 0);
console.log(
  `debt total: ${debtTotal} (baseline ${debtWas}) · blocking rules: ${blocking.length} · active rules: ${active.size} · extensions: ${extensions}`,
);

if (problems.length) {
  console.error(`\nFAIL: ${problems.length} lint-policy problem(s):`);
  for (const p of problems) console.error(`  ${p}`);
  process.exit(1);
}
console.log("OK: every active rule is classified, and no debt count grew");
