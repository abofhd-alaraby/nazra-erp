#!/usr/bin/env node
// check-gate-wiring.mjs — every gate that exists is wired into a workflow, and every gate that is
// wired exists.
//
// Why: a gate nobody runs is a file someone remembers to read. The failure is quiet in the worst
// way — the repository looks guarded, the check is green because it never ran, and the gap only
// shows up the day something it would have caught goes through. Two shapes of that:
//   · a gate script in scripts/db/ that no workflow step executes;
//   · a gate deleted or renamed while the workflow still calls it (or the reverse).
//
// The classification is explicit, never guessed: scripts/db/gates.txt lists the gates,
// scripts/db/helpers.txt lists the modules they import, and a *.mjs under scripts/db/ in neither
// list is a FAIL. That is what keeps the list from falling behind the directory.
//
// What it does NOT prove: that a wired gate passes, that it bites, or that it is a good gate. It
// proves only that the workflow calls it. The selftest is what proves a gate bites; this proves the
// gate is in the path.
//
// usage:
//   node scripts/db/check-gate-wiring.mjs
//   node scripts/db/check-gate-wiring.mjs --list
//   node scripts/db/check-gate-wiring.mjs --selftest
//
// exit: 0 clean · 1 violation · 2 cannot check

import { execFileSync } from "node:child_process";
import { readFileSync, existsSync, mkdtempSync, mkdirSync, writeFileSync, rmSync } from "node:fs";
import { dirname, join, basename } from "node:path";
import { tmpdir } from "node:os";

const NAME = "check-gate-wiring";
const GATES = "scripts/db/gates.txt";
const HELPERS = "scripts/db/helpers.txt";
const WORKFLOWS = ".github/workflows";

const git = (root, args) => execFileSync("git", ["-C", root, ...args], { encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });

function readList(root, path) {
  const full = join(root, path);
  if (!existsSync(full)) return { missing: true, entries: [] };
  const entries = readFileSync(full, "utf8")
    .split("\n")
    .map((l) => l.trim())
    .filter((l) => l && !l.startsWith("#"));
  return { entries };
}

// What a workflow executes. A line that starts with node/bash/sh and names a script counts; an npm
// alias counts when package.json expands it to that script and a workflow runs the alias. A mention
// in a comment does not count, which is why the match is anchored on the command, not on the text.
function executed(root, files) {
  const workflows = files.filter((f) => f.startsWith(`${WORKFLOWS}/`) && /\.ya?ml$/.test(f));
  if (workflows.length === 0) return { error: `no workflow under ${WORKFLOWS}` };
  const runs = [];
  for (const wf of workflows) {
    for (const line of readFileSync(join(root, wf), "utf8").split("\n")) {
      // "run: node ..." and "- run: node ..." are the same command as "node ..." at the top of a block
      const m = line.match(/^\s*(?:-\s*)?(?:run:\s*)?(?:node|bash|sh)\s+([^\s#]+\.(?:m?js|sh))/);
      if (m) runs.push({ wf, script: m[1] });
      const a = line.match(/^\s*(?:-\s*)?(?:run:\s*)?npm\s+run\s+([\w:.-]+)/);
      if (a) runs.push({ wf, alias: a[1] });
    }
  }
  let pkg = {};
  try { pkg = JSON.parse(readFileSync(join(root, "package.json"), "utf8")).scripts ?? {}; } catch { pkg = {}; }
  const viaAlias = new Set();
  for (const r of runs) {
    if (!r.alias) continue;
    const body = pkg[r.alias] ?? "";
    for (const m of body.matchAll(/(?:node|bash|sh)\s+([^\s&|;]+\.(?:m?js|sh))/g)) viaAlias.add(m[1]);
  }
  return { scripts: new Set(runs.filter((r) => r.script).map((r) => r.script)), viaAlias };
}

export function check(root) {
  let files;
  try {
    files = git(root, ["ls-files", "-z", "--cached", "--others", "--exclude-standard"]).split("\0").filter(Boolean);
  } catch (e) {
    return { cannotCheck: `git failed in ${root}: ${e.message}` };
  }
  const gates = readList(root, GATES);
  if (gates.missing) return { cannotCheck: `${GATES} is missing — the classification of what is a gate is not recorded` };
  if (gates.entries.length === 0) return { cannotCheck: `${GATES} lists no gates — an empty list wires nothing and fails nothing` };
  const helpers = readList(root, HELPERS);
  const run = executed(root, files);
  if (run.error) return { cannotCheck: run.error };

  const violations = [];
  const all = new Set([...run.scripts, ...run.viaAlias]);
  const listed = new Set(gates.entries);
  const helperSet = new Set(helpers.entries);

  for (const g of gates.entries) {
    if (!files.includes(g)) { violations.push({ what: "missing", detail: `${g} is listed as a gate and does not exist in the tree` }); continue; }
    if (!all.has(g)) violations.push({ what: "unwired", detail: `${g} is listed as a gate and no workflow executes it` });
  }
  for (const h of helperSet) {
    if (!files.includes(h)) { violations.push({ what: "missing", detail: `${h} is listed as a helper and does not exist in the tree` }); continue; }
    const stem = basename(h).replace(/\.mjs$/, "");
    // a helper is used when something imports it, or when a workflow runs it as a build step
    if (all.has(h)) continue;
    const imported = files.some((f) => f.startsWith("scripts/") && f !== h && /\.m?js$/.test(f) &&
      new RegExp(String.raw`from\s+["'][^"']*${stem}\.mjs["']`).test(readFileSync(join(root, f), "utf8")));
    if (!imported) violations.push({ what: "unused helper", detail: `${h} is listed as a helper and nothing under scripts/ imports it` });
  }
  for (const f of files.filter((x) => x.startsWith("scripts/db/") && x.endsWith(".mjs"))) {
    if (listed.has(f) || helperSet.has(f)) continue;
    violations.push({ what: "unclassified", detail: `${f} is a script under scripts/db/ and is in neither gates.txt nor helpers.txt — is it a gate nobody runs, or a module?` });
  }
  for (const s of run.scripts) {
    if (!s.startsWith("scripts/db/")) continue;
    if (listed.has(s) || helperSet.has(s)) continue;
    violations.push({ what: "executed but unlisted", detail: `a workflow executes ${s}, which is in neither gates.txt nor helpers.txt` });
  }
  return { violations, gates: gates.entries.length, helpers: helperSet.size, executed: all.size, workflows: files.filter((f) => f.startsWith(`${WORKFLOWS}/`)).length };
}

function report(r, list) {
  if (r.cannotCheck) { console.error(`[${NAME}] CANNOT CHECK — ${r.cannotCheck}`); return 2; }
  if (list) console.log(`[${NAME}] gates=${r.gates} helpers=${r.helpers} executed=${r.executed} workflows=${r.workflows}`);
  if (r.violations.length === 0) {
    console.log(`[${NAME}] OK — ${r.gates} gate(s) listed, every one executed by a workflow, and every script under scripts/db/ is classified`);
    return 0;
  }
  console.error(`[${NAME}] FAIL — ${r.violations.length} wiring problem(s):`);
  for (const v of r.violations) console.error(`  ${v.what}: ${v.detail}`);
  console.error("  exit: list it in scripts/db/gates.txt and run it in a workflow step, or move it to helpers.txt if it is a module.");
  return 1;
}

function selftest() {
  const dir = mkdtempSync(join(tmpdir(), "gate-wiring-"));
  const cases = [];
  const w = (p, b) => { mkdirSync(join(dir, dirname(p)), { recursive: true }); writeFileSync(join(dir, p), b); };
  const wf = (body) => w(".github/workflows/db-gates.yml", body);
  try {
    execFileSync("git", ["init", "-q", dir]);
    w("package.json", JSON.stringify({ scripts: {} }));
    w("scripts/db/gate-a.mjs", "#!/usr/bin/env node\n");
    w("scripts/db/helper.mjs", "export const x = 1;\n");
    w("scripts/db/gate-b.mjs", 'import { x } from "./helper.mjs";\n');
    w("scripts/db/gates.txt", "scripts/db/gate-a.mjs\nscripts/db/gate-b.mjs\n");
    w("scripts/db/helpers.txt", "scripts/db/helper.mjs\n");
    wf("jobs:\n  x:\n    steps:\n      - run: node scripts/db/gate-a.mjs\n      - run: node scripts/db/gate-b.mjs\n");
    execFileSync("git", ["-C", dir, "add", "-A"]);
    cases.push(["fully wired is clean", (check(dir).violations ?? [null]).length === 0]);

    wf("jobs:\n  x:\n    steps:\n      - run: node scripts/db/gate-a.mjs\n");
    cases.push(["a listed gate the workflow does not run fails", check(dir).violations.some((v) => v.what === "unwired")]);
    // a gate written in bash is still a gate: the shell twin of the main-identity check
    w("scripts/db/g.sh", "#!/usr/bin/env bash\nexit 0\n"); w("scripts/db/gates.txt", "scripts/db/g.sh\n");
    cases.push(["a bash gate the workflow does not run is unwired", check(dir).violations.some((v) => v.what === "unwired")]);
    wf("      - run: bash scripts/db/g.sh\n");
    cases.push(["a bash gate the workflow runs is wired", !check(dir).violations.some((v) => v.what === "unwired")]);

    wf("jobs:\n  x:\n    steps:\n      - run: node scripts/db/gate-a.mjs\n      - run: node scripts/db/gate-b.mjs\n");
    w("scripts/db/gate-c.mjs", "#!/usr/bin/env node\n");
    execFileSync("git", ["-C", dir, "add", "-A"]);
    cases.push(["a script in neither list fails", check(dir).violations.some((v) => v.what === "unclassified")]);
    w("scripts/db/gates.txt", "scripts/db/gate-a.mjs\nscripts/db/gate-b.mjs\nscripts/db/gate-c.mjs\n");
    wf("jobs:\n  x:\n    steps:\n      - run: node scripts/db/gate-a.mjs\n      - run: node scripts/db/gate-b.mjs\n      - run: node scripts/db/gate-c.mjs\n");
    execFileSync("git", ["-C", dir, "add", "-A"]);
    cases.push(["and listing it wires it", check(dir).violations.length === 0]);

    w("scripts/db/gates.txt", "scripts/db/gate-a.mjs\nscripts/db/gate-b.mjs\nscripts/db/gate-c.mjs\nscripts/db/ghost.mjs\n");
    execFileSync("git", ["-C", dir, "add", "-A"]);
    cases.push(["a listed gate that does not exist fails", check(dir).violations.some((v) => v.what === "missing")]);

    w("scripts/db/gates.txt", "");
    cases.push(["an empty gate list is cannot-check, not a pass", Boolean(check(dir).cannotCheck)]);

    w("scripts/db/gates.txt", "scripts/db/gate-a.mjs\n");
    w("scripts/db/helpers.txt", "scripts/db/helper.mjs\nscripts/db/gate-b.mjs\nscripts/db/gate-c.mjs\n");
    wf("jobs:\n  x:\n    steps:\n      - run: node scripts/db/gate-a.mjs\n");
    execFileSync("git", ["-C", dir, "add", "-A"]);
    cases.push(["a helper nothing imports fails", check(dir).violations.some((v) => v.what === "unused helper")]);
  } catch (e) {
    cases.push([`selftest ran (${e.message})`, false]);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
  let bad = 0;
  for (const [label, ok] of cases) { console.log(`  ${ok ? "ok  " : "FAIL"}  ${label}`); if (!ok) bad++; }
  console.log(`[${NAME}] selftest: ${cases.length - bad}/${cases.length} assertions held`);
  return bad === 0 ? 0 : 1;
}

const argv = process.argv.slice(2);
const root = process.cwd();
const rc = argv.includes("--selftest") ? selftest() : report(check(root), argv.includes("--list"));
process.exit(rc);
