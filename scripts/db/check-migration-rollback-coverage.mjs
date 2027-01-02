#!/usr/bin/env node
// check-migration-rollback-coverage.mjs — a migration that removes a function the component calls,
// or changes its signature so the component's existing call no longer resolves, must ship a
// rollback file for that migration.
//
// Why this rule and not "every migration has a rollback": most migrations add a column, an index or
// a policy, and there is nothing to go back to — 59 of the migrations on main after 2026-12-05 are
// in that group, and demanding a file for each would produce 59 empty documents. The failure this
// rule prevents is specific: the component calls public.foo(...) through rpc, the migration drops
// public.foo, and the component keeps calling it — 42883 on every call until the component is
// reverted. A rollback file is the only artifact that says how to put public.foo back.
//
// Two rules, and the boundary between them:
//   A. every migration numbered at or above PRACTICE_START needs a rollback file with the same
//      14-digit prefix. A one-line file is a legitimate answer when there is nothing to reverse,
//      as long as it says why. Migrations below the boundary predate the practice and are out of
//      scope by the boundary; the ones between the boundary and today that have no file are listed
//      by name in scripts/db/rollback-legacy.txt, with the reason. Recorded, not repaired.
//   B. whatever its number, a migration that drops a function the component calls through .rpc(, or
//      changes its signature so the old call no longer resolves, needs a rollback file - that is the
//      42883 failure, and the file is the only artifact that says how to put the function back.
//
// What rule B checks: for every migration under supabase/migrations/, every function it DROPs whose
// name is called from src/ through .rpc( . The migration passes when it re-creates the same name
// with the same argument list in the same file (a rebuild, no gap), or with extra arguments that
// all carry a DEFAULT (the old call still resolves). Anything else is a violation unless it ships a
// rollback file whose 14-digit prefix matches the migration's.
//
// What it does NOT check, and does not claim to:
//   · callers other than .rpc( in src/ — SQL inside other functions, edge functions calling by URL,
//     views, triggers. A function only the database calls is not "the component's function".
//   · a signature changed by CREATE OR REPLACE alone: Postgres creates an overload instead of
//     replacing, so the old call keeps working. That is a divergence, not a 42883.
//   · DROP ROUTINE, and a function dropped by dynamic SQL. A DROP FUNCTION written across lines IS
//     matched (the pattern runs over the whole file, not line by line), and a DROP without an
//     argument list is matched too - it is quiet only when the same name is re-created.
//   · supabase/repairs/ and supabase/pending/ — they are not applied by the build.
//   · whether a rollback file actually restores the function. Presence of the file is the claim this
//     check can verify; the file's content is reviewed by a human.
//
// read contract: exit 0 clean · exit 1 violation · exit 2 cannot check
//
//   node scripts/db/check-migration-rollback-coverage.mjs            # the gate
//   node scripts/db/check-migration-rollback-coverage.mjs --list     # what it would flag, and why
//   node scripts/db/check-migration-rollback-coverage.mjs --selftest # prove it bites, and that it stays quiet

import { execFileSync } from "node:child_process";
import { mkdtempSync, mkdirSync, writeFileSync, rmSync, readFileSync, existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, basename } from "node:path";

const NAME = "check-migration-rollback-coverage";

function git(root, args) {
  return execFileSync("git", ["-C", root, ...args], { encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
}

// tracked and untracked-but-not-ignored: a migration that is written but not yet committed is
// exactly the one that must not slip through.
function listFiles(root, dir) {
  const out = git(root, ["ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", dir]);
  return out.split("\0").filter(Boolean).sort();
}

// strip -- line comments and /* */ blocks: a migration that *mentions* DROP FUNCTION in prose is
// not dropping anything (20261209131500 does exactly that, on purpose).
function code(text) {
  return text
    .replace(/\/\*[\s\S]*?\*\//g, " ")
    .split("\n")
    .map((line) => line.replace(/--.*$/, ""))
    .join("\n");
}

// "uuid, jsonb, text default null" -> ["uuid", "jsonb", "text"]
// a parameter is either "type" alone, or "name type [default ...]"; numeric(12,2) keeps its comma.
function splitArgs(list) {
  const parts = [];
  let depth = 0, cur = "";
  for (const ch of list) {
    if (ch === "(") depth++;
    if (ch === ")") depth--;
    if (ch === "," && depth === 0) { parts.push(cur); cur = ""; continue; }
    cur += ch;
  }
  if (cur.trim()) parts.push(cur);
  return parts.map((p) => p.trim()).filter(Boolean);
}

function parseArgs(list) {
  return splitArgs(list).map((part) => {
    const hasDefault = /\bdefault\b/i.test(part);
    const clean = part.replace(/\bdefault\b[\s\S]*$/i, "").trim();
    const tokens = clean.split(/\s+/);
    // one token: a bare type. two or more: the first is the parameter name, the rest is the type.
    const type = tokens.length === 1 ? tokens[0] : tokens.slice(1).join(" ");
    return { type: type.toLowerCase(), hasDefault };
  });
}

function rpcNamesFromSrc(root, files) {
  const names = new Set();
  const re = /\.rpc\(\s*['"`]([A-Za-z_][A-Za-z0-9_]*)/g;
  for (const f of files) {
    const text = execFileSync("cat", [join(root, f)], { encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
    for (const m of text.matchAll(re)) names.add(m[1].toLowerCase());
  }
  return names;
}

// The numbering package (2026-12-05) is the first migration that shipped with a rollback file.
// Everything below it predates the practice; everything at or above it is in scope.
const PRACTICE_START = "20261205000600";

const FN = String.raw`(?:"?[a-z_][a-z0-9_]*"?\.)?"?([a-z_][a-z0-9_]*)"?`;

export function check(root) {
  let migrations, rollbacks, src;
  try {
    migrations = listFiles(root, "supabase/migrations").filter((f) => f.endsWith(".sql"));
    rollbacks = listFiles(root, "supabase/rollbacks");
    src = listFiles(root, "src").filter((f) => /\.(ts|tsx|js|jsx)$/.test(f));
  } catch (e) {
    return { cannotCheck: `git ls-files failed in ${root}: ${e.message}` };
  }
  if (migrations.length === 0) return { cannotCheck: `no migrations under ${root}/supabase/migrations` };
  if (src.length === 0) return { cannotCheck: `no component sources under ${root}/src — nothing to compare against` };

  const legacyPath = join(root, "scripts/db/rollback-legacy.txt");
  if (!existsSync(legacyPath)) {
    return { cannotCheck: "scripts/db/rollback-legacy.txt is missing — without it the coverage rule has no record of what predates it" };
  }
  const legacy = new Map();
  for (const line of readFileSync(legacyPath, "utf8").split("\n")) {
    const t = line.trim();
    if (!t || t.startsWith("#")) continue;
    const [prefix, file] = line.split("\t");
    if (prefix) legacy.set(prefix.trim(), (file ?? "").trim());
  }

  const called = rpcNamesFromSrc(root, src);
  // Nothing to compare against is not a clean result. If the .rpc( scan finds nothing - the call
  // style changed, src/ moved, the pattern broke - every drop would be skipped and the gate would go
  // green having checked nothing.
  if (called.size === 0) {
    return { cannotCheck: `no .rpc( call found in ${src.length} file(s) under src/ — the gate has nothing to compare against` };
  }
  const haveRollback = new Set();
  const rollbackFiles = new Map();
  for (const f of rollbacks) {
    const m = basename(f).match(/^(\d{14})/);
    if (!m) continue;
    haveRollback.add(m[1]);
    if (!rollbackFiles.has(m[1])) rollbackFiles.set(m[1], []);
    rollbackFiles.get(m[1]).push(f);
  }

  const violations = [];
  const rebuilds = [];
  const stale = [];

  // Rule A: coverage, from the boundary forward.
  const prefixes = new Map(migrations.map((f) => [basename(f).slice(0, 14), f]));
  for (const [prefix, mig] of legacy) {
    if (!prefixes.has(prefix)) violations.push({ kind: "legacy", file: mig || prefix, name: prefix, why: `rollback-legacy.txt records ${prefix} and no migration with that number exists — the list must not outlive what it describes`, rollback: "remove the line from scripts/db/rollback-legacy.txt" });
    else if (haveRollback.has(prefix)) stale.push({ prefix, file: mig });
  }
  for (const file of migrations) {
    const prefix = basename(file).slice(0, 14);
    if (prefix < PRACTICE_START) continue;
    if (haveRollback.has(prefix)) {
      // A file that reverses nothing is allowed - some changes need no reversal - but only when it
      // says why. "select 1;" on its own is the shortcut that turns the rule into a formality, and
      // that is the back door this refuses.
      const files = rollbackFiles.get(prefix) ?? [];
      const real = files.some((rb) => {
        const raw = readFileSync(join(root, rb), "utf8");
        const statements = code(raw).split("\n").map((l) => l.trim())
          .filter((l) => l && !/^(begin|commit|rollback)\s*;$/i.test(l));
        if (statements.length === 0) return false;
        return !statements.every((l) => /^select\s+(1|true)\s*;$/i.test(l) || /^do\s+\$\$\s*begin\s*end\s*\$\$\s*;$/i.test(l));
      });
      const reason = files.some((rb) => /^--\s*no-op:\s*\S.{18,}/m.test(readFileSync(join(root, rb), "utf8")));
      if (!real && !reason) {
        violations.push({
          kind: "placeholder",
          file: files[0] ?? `supabase/rollbacks/${prefix}_*.sql`,
          name: prefix,
          why: `the rollback file for ${prefix} reverses nothing and gives no reason`,
          rollback: `add a header line: -- no-op: <why this migration needs no reversal>`,
        });
      }
      continue;
    }
    if (legacy.has(prefix)) continue;
    violations.push({
      kind: "coverage",
      file,
      name: prefix,
      why: `no rollback file for ${prefix}, and it is not recorded in rollback-legacy.txt`,
      rollback: `supabase/rollbacks/${prefix}_*.sql`,
    });
  }

  for (const file of migrations) {
    const prefix = basename(file).slice(0, 14);
    const text = code(execFileSync("cat", [join(root, file)], { encoding: "utf8", maxBuffer: 64 * 1024 * 1024 }));
    const drops = [...text.matchAll(new RegExp(String.raw`drop\s+function\s+(?:if\s+exists\s+)?${FN}\s*(?:\(([^)]*)\))?`, "gi"))];
    if (drops.length === 0) continue;
    const creates = [...text.matchAll(new RegExp(String.raw`create\s+(?:or\s+replace\s+)?function\s+${FN}\s*\(([^)]*)\)`, "gi"))]
      .map((m) => ({ name: m[1].toLowerCase(), args: parseArgs(m[2]), at: m.index }));

    for (const d of drops) {
      const name = d[1].toLowerCase();
      if (!called.has(name)) continue;
      // DROP FUNCTION public.foo; carries no argument list. The drop is just as real, and the only
      // thing that can be compared is the name: quiet when the migration re-creates that name,
      // a violation when it does not.
      if (d[2] === undefined) {
        const recreated = creates.filter((c) => c.name === name && c.at > d.index);
        if (recreated.length > 0) {
          rebuilds.push({ file, name, why: "dropped without an argument list and re-created by name" });
          continue;
        }
        if (haveRollback.has(prefix)) continue;
        violations.push({
          file,
          name,
          why: "dropped without an argument list, never re-created in this migration",
          rollback: `supabase/rollbacks/${prefix}_*.sql`,
        });
        continue;
      }
      const oldArgs = parseArgs(d[2]);
      const rebuilt = creates.filter((c) => c.name === name && c.at > d.index);
      const same = rebuilt.find(
        (c) => c.args.length === oldArgs.length && c.args.every((a, i) => a.type === oldArgs[i].type),
      );
      if (same) { rebuilds.push({ file, name, why: "dropped and re-created with the same arguments" }); continue; }
      const extended = rebuilt.find(
        (c) =>
          c.args.length > oldArgs.length &&
          oldArgs.every((a, i) => a.type === c.args[i].type) &&
          c.args.slice(oldArgs.length).every((a) => a.hasDefault),
      );
      if (extended) { rebuilds.push({ file, name, why: "re-created with extra defaulted arguments — the old call still resolves" }); continue; }
      if (haveRollback.has(prefix)) continue;
      violations.push({
        kind: "signature",
        file,
        name,
        why: rebuilt.length === 0
          ? "dropped, never re-created in this migration"
          : `re-created with a signature the old call does not resolve (${oldArgs.map((a) => a.type).join(", ")} -> ${rebuilt.map((c) => c.args.map((a) => a.type).join(", ")).join(" | ")})`,
        rollback: `supabase/rollbacks/${prefix}_*.sql`,
      });
    }
  }
  return { violations, rebuilds, stale, legacy: legacy.size, migrations: migrations.length, called: called.size, withRollback: haveRollback.size };
}

function report(r, list) {
  if (r.cannotCheck) {
    console.error(`[${NAME}] CANNOT CHECK — ${r.cannotCheck}`);
    return 2;
  }
  if (list) {
    console.log(`[${NAME}] migrations=${r.migrations} component-rpc-names=${r.called} migrations-with-rollback=${r.withRollback} legacy-without-rollback=${r.legacy}`);
    for (const s of r.stale) console.log(`  stale ${s.prefix}  ${s.file}  (has a rollback file now — remove the legacy line)`);
    for (const b of r.rebuilds) console.log(`  ok   ${b.file}  ${b.name}  (${b.why})`);
  }
  if (r.violations.length === 0) {
    console.log(`[${NAME}] OK — ${r.migrations} migrations: every one from ${PRACTICE_START} has a rollback file or is recorded in rollback-legacy.txt (${r.legacy}), and no migration removes or breaks a component-called function without one`);
    return 0;
  }
  console.error(`[${NAME}] FAIL — ${r.violations.length} problem(s):`);
  for (const v of r.violations) {
    console.error(`  ${v.file}`);
    console.error(`    ${v.kind === "signature" ? `function: public.${v.name}` : v.kind === "legacy" ? "legacy list" : v.kind === "placeholder" ? "placeholder rollback" : "coverage"} — ${v.why}`);
    console.error(`    expected: ${v.rollback}`);
    if (v.kind === "signature") console.error(`    exit    : add that file, restoring public.${v.name} exactly — body and signature.`);
    else if (v.kind === "coverage") console.error(`    exit    : add that file. One line is enough when there is nothing to reverse — say why in it.`);
    else if (v.kind === "placeholder") console.error(`    exit    : say why in the file itself. A file that reverses nothing without a reason is a formality, not a rollback.`);
  }
  return 1;
}

// ---- selftest ---------------------------------------------------------------------------------
function selftest() {
  const dir = mkdtempSync(join(tmpdir(), "rb-coverage-"));
  const write = (p, body) => { mkdirSync(join(dir, p, ".."), { recursive: true }); writeFileSync(join(dir, p), body); };
  const cases = [];
  try {
    execFileSync("git", ["init", "-q", dir]);
    write("src/a.ts", "supabase.rpc('called_fn', { a: 1 });\n");
    write("scripts/db/rollback-legacy.txt", "# none\n");
    write("supabase/migrations/20260101000000_removed.sql", "drop function if exists public.called_fn(uuid);\n");
    write("supabase/migrations/20260101000001_rebuilt.sql",
      "drop function if exists public.called_fn(uuid);\ncreate or replace function public.called_fn(_a uuid) returns int as $$ select 1 $$ language sql;\n");
    write("supabase/migrations/20260101000002_extended.sql",
      "drop function if exists public.called_fn(uuid);\ncreate or replace function public.called_fn(_a uuid, _b text default null) returns int as $$ select 1 $$ language sql;\n");
    write("supabase/migrations/20260101000003_changed.sql",
      "drop function if exists public.called_fn(uuid);\ncreate or replace function public.called_fn(_a text) returns int as $$ select 1 $$ language sql;\n");
    write("supabase/migrations/20260101000004_covered.sql", "drop function if exists public.called_fn(uuid);\n");
    write("supabase/rollbacks/20260101000004_covered.rollback.sql", "select 1;\n");
    write("supabase/migrations/20260101000005_unrelated.sql", "drop function if exists public.nobody_calls_me(uuid);\n");
    write("supabase/migrations/20260101000006_comment_only.sql", "-- needs drop function if exists public.called_fn(uuid) one day\nselect 1;\n");
    write("supabase/migrations/20260101000007_noparens.sql", "drop function if exists public.called_fn;\n");
    write("supabase/migrations/20260101000008_noparens_rebuilt.sql",
      "drop function if exists public.called_fn;\ncreate or replace function public.called_fn(_a uuid) returns int as $$ select 1 $$ language sql;\n");
    execFileSync("git", ["-C", dir, "add", "-A"]);

    const r = check(dir);
    const flagged = new Set((r.violations ?? []).map((v) => basename(v.file).slice(0, 14)));
    const expectFlagged = ["20260101000000", "20260101000003", "20260101000007"];
    const expectQuiet = ["20260101000001", "20260101000002", "20260101000004", "20260101000005", "20260101000006", "20260101000008"];
    for (const p of expectFlagged) cases.push([`flags ${p}`, flagged.has(p)]);
    for (const p of expectQuiet) cases.push([`stays quiet on ${p}`, !flagged.has(p)]);
    // rule A: a migration from the boundary forward with no rollback file
    writeFileSync(join(dir, "src/a.ts"), "supabase.rpc('called_fn');\n");
    write("supabase/migrations/20261210000000_norollback.sql", "select 1;\n");
    const uncovered = check(dir);
    cases.push(["a migration at or after the boundary with no rollback fails", (uncovered.violations ?? []).some((v) => v.why?.includes("no rollback file for 20261210000000"))]);
    write("supabase/rollbacks/20261210000000_norollback.rollback.sql", "select 1;\n");
    execFileSync("git", ["-C", dir, "add", "-A"]);
    cases.push(["a placeholder rollback with no reason does not answer it", (check(dir).violations ?? []).some((v) => v.kind === "placeholder")]);
    write("supabase/rollbacks/20261210000000_norollback.rollback.sql", "-- no-op: the migration only adds a comment on a column, nothing to reverse\nselect 1;\n");
    execFileSync("git", ["-C", dir, "add", "-A"]);
    cases.push(["and a placeholder that says why answers it", !(check(dir).violations ?? []).some((v) => (v.why ?? "").includes("20261210000000"))]);
    write("supabase/rollbacks/20261210000000_norollback.rollback.sql", "drop trigger if exists zz on public.t;\n");
    execFileSync("git", ["-C", dir, "add", "-A"]);
    cases.push(["and a file that reverses something needs no reason", !(check(dir).violations ?? []).some((v) => (v.why ?? "").includes("20261210000000"))]);
    rmSync(join(dir, "supabase/rollbacks/20261210000000_norollback.rollback.sql"));
    write("scripts/db/rollback-legacy.txt", "20261210000000\tsupabase/migrations/20261210000000_norollback.sql\n");
    execFileSync("git", ["-C", dir, "add", "-A"]);
    cases.push(["recording it in the legacy list answers it too", !(check(dir).violations ?? []).some((v) => (v.why ?? "").includes("20261210000000"))]);
    write("scripts/db/rollback-legacy.txt", "20261299999999\tsupabase/migrations/gone.sql\n");
    execFileSync("git", ["-C", dir, "add", "-A"]);
    cases.push(["a legacy line for a migration that does not exist fails", check(dir).violations.some((v) => v.why?.includes("no migration with that number"))]);
    write("scripts/db/rollback-legacy.txt", "# none\n");
    rmSync(join(dir, "supabase/migrations/20261210000000_norollback.sql"));

    writeFileSync(join(dir, "src/a.ts"), "// no rpc calls in this tree\n");
    const blind = check(dir);
    cases.push(["no rpc callers is cannot-check, not a pass", Boolean(blind.cannotCheck)]);
    if (r.cannotCheck) cases.push([`selftest fixture is checkable (${r.cannotCheck})`, false]);
  } catch (e) {
    cases.push([`selftest ran (${e.message})`, false]);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
  let bad = 0;
  for (const [label, ok] of cases) {
    console.log(`  ${ok ? "ok  " : "FAIL"}  ${label}`);
    if (!ok) bad++;
  }
  console.log(`[${NAME}] selftest: ${cases.length - bad}/${cases.length} assertions held`);
  return bad === 0 ? 0 : 1;
}

const argv = process.argv.slice(2);
const rc = argv.includes("--selftest") ? selftest() : report(check(process.cwd()), argv.includes("--list"));
process.exit(rc);
