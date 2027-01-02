#!/usr/bin/env node
// check-function-definition-lock.mjs — the body of every function the repository defines is
// recorded, and a migration that changes one of those bodies without the lock being updated is a
// red build.
//
// Why: the highest migration number wins. A later migration that re-creates a function replaces
// the body an earlier migration put there, and nothing in the repository notices — no merge
// conflict, no failing gate, no reviewer looking at a one-line diff in a file numbered later than
// the one they reviewed. That is how a fix can be undone silently. On 2026-12-31 it was
// cancel_credit_note: the clamp (GREATEST(0, quantity - ...)) was the live body, a fix that raises
// STOCK_SHORTFALL instead lived on a branch at a higher number, and a re-issued clamp at a number
// above it would have won without anyone seeing it.
//
// What this locks: every signature (name + argument list) defined by a migration under
// supabase/migrations/, its md5 and length, the migration that holds its LAST definition in version
// order, and that migration's sha256 at the baseline commit. 280 signatures on the tree this was
// written against, 265 names, 106 of them defined in more than one migration.
//
// The rule, enforced here:
//   1. every recorded signature still has a definition, and its body still hashes to the recorded
//      md5 and length. A changed body is a violation, named with the migration that changed it.
//   2. the migration recorded for a signature must still be the LAST one in version order that
//      defines it. A newer migration that redefines the same signature is the exact failure above,
//      and it fails here even when the new body is byte-identical (the lock then needs an update,
//      which puts the change in the diff).
//   3. the header's baseline_commit is COMPARED, not declared: the commit must exist, its tree must
//      be the tree in the header, and each entry's migration must hash to the recorded sha256 AT
//      that commit. A lock generated from an uncommitted edit would describe a tree nobody has.
//   4. a signature that is defined and not recorded is reported, not failed: a new function is not
//      a change to an old one. The count is printed on every run so the list cannot grow unnoticed.
//
// What it does NOT do: it reads migration text, not a database. It cannot see a body changed by
// something outside a migration (a hand-run ALTER FUNCTION), and it does not compare bodies
// semantically — a comment inside a function body changes the md5, so the lock must be updated for
// that too, which is the point: the change is visible in the diff.
//
// --write reads git objects at --baseline-commit, never the working tree: an edited migration or an
// uncommitted new one cannot be blessed. Commit the migration, then write the lock.
//
// usage:
//   node scripts/db/check-function-definition-lock.mjs
//   node scripts/db/check-function-definition-lock.mjs --list
//   node scripts/db/check-function-definition-lock.mjs --selftest
//   node scripts/db/check-function-definition-lock.mjs --write [--baseline-commit <sha>]
//
// exit: 0 clean · 1 violation · 2 cannot check

import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync, existsSync, mkdtempSync, mkdirSync, rmSync } from "node:fs";
import { createHash } from "node:crypto";
import { dirname, join, relative } from "node:path";
import { fileURLToPath } from "node:url";
import { tmpdir } from "node:os";

const HERE = dirname(fileURLToPath(import.meta.url));
const NAME = "function-definition-lock";
const REGISTRY = process.env.FUNCTION_LOCK ?? join(HERE, "function-definition-lock.txt");
const MIGRATIONS = "supabase/migrations";

const git = (root, args) => execFileSync("git", ["-C", root, ...args], { encoding: "utf8", maxBuffer: 256 * 1024 * 1024 });
const sha256 = (text) => createHash("sha256").update(text, "utf8").digest("hex");
const md5 = (text) => createHash("md5").update(text, "utf8").digest("hex");
// The key is the signature Postgres identifies a function by: the argument TYPES, not their
// names. Two definitions that differ only in a parameter name are the same function, and a lock
// keyed on names would report a rename as a removal. "amount numeric(12,2) default 0" -> "numeric(12,2)".
function typeOf(part) {
  let p = part.replace(/\bdefault\b[\s\S]*$/i, "").trim();
  p = p.replace(/^(in|out|inout|variadic)\s+/i, "").trim();
  const tokens = [];
  let depth = 0, cur = "";
  for (const ch of p) {
    if (ch === "(") depth++;
    if (ch === ")") depth--;
    if (/\s/.test(ch) && depth === 0) { if (cur) { tokens.push(cur); cur = ""; } continue; }
    cur += ch;
  }
  if (cur) tokens.push(cur);
  if (tokens.length === 0) return "";
  return (tokens.length === 1 ? tokens[0] : tokens.slice(1).join("")).toLowerCase();
}
const normArgs = (t) => t.split(",").map(typeOf).join(",");

// Every signature defined in one migration's text, with the body Postgres would store as prosrc.
// The body is the text between the dollar-quote tags that follow AS; a definition without one
// (dynamic SQL, a single-quoted body) is reported, never silently skipped.
export function definitions(sql) {
  const out = [];
  const re = /CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+(?:public\.)?([a-z_][a-z0-9_]*)\s*\(((?:[^()]|\([^()]*\))*)\)/gi;
  for (const m of sql.matchAll(re)) {
    const sig = `public.${m[1].toLowerCase()}(${normArgs(m[2])})`;
    const rest = sql.slice(m.index + m[0].length);
    const a = rest.match(/\bAS\s+(\$[A-Za-z_0-9]*\$)/i);
    if (!a) { out.push({ sig, body: null }); continue; }
    const start = m.index + m[0].length + a.index + a[0].length;
    const end = sql.indexOf(a[1], start);
    out.push({ sig, body: end < 0 ? null : sql.slice(start, end) });
  }
  return out;
}

function migrationFiles(root) {
  return git(root, ["ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", MIGRATIONS])
    .split("\0").filter((f) => f.endsWith(".sql")).sort();
}

// The last definition in version order wins, so the lock records that one: an entry pointing at an
// earlier migration describes a body the build no longer produces.
export function lastDefinitions(root, files, read) {
  const last = new Map();
  const unreadable = [];
  for (const file of files) {
    const text = read(file);
    if (text === null) { unreadable.push(file); continue; }
    for (const d of definitions(text)) last.set(d.sig, { file, body: d.body });
  }
  return { last, unreadable };
}

function readRegistry(path) {
  if (!existsSync(path)) return { missing: true, entries: [], commit: null, tree: null };
  const lines = readFileSync(path, "utf8").split("\n");
  const entries = [];
  let commit = null, tree = null;
  for (const line of lines) {
    const t = line.trim();
    if (!t) continue;
    if (t.startsWith("#")) {
      const c = t.match(/^#\s*baseline_commit:\s*([0-9a-f]{7,40})/); if (c) commit = c[1];
      const tr = t.match(/^#\s*baseline_tree:\s*([0-9a-f]{7,40})/); if (tr) tree = tr[1];
      continue;
    }
    const [sig, sum, length, file, fileSha] = line.split("\t");
    entries.push({ sig, sum, length, file, fileSha });
  }
  return { entries, commit, tree };
}

export function check(root) {
  let files, commit, tree;
  try {
    files = migrationFiles(root);
    commit = git(root, ["rev-parse", "HEAD"]).trim();
    tree = git(root, ["rev-parse", "HEAD^{tree}"]).trim();
  } catch (e) {
    return { cannotCheck: `git failed in ${root}: ${e.message}` };
  }
  if (files.length === 0) return { cannotCheck: `no migrations under ${root}/${MIGRATIONS}` };

  const reg = readRegistry(join(root, "scripts/db/function-definition-lock.txt"));
  if (reg.missing) return { cannotCheck: "scripts/db/function-definition-lock.txt is missing — run --write" };
  if (!reg.commit || !reg.tree) return { cannotCheck: "the lock has no baseline_commit/baseline_tree header" };
  // An empty lock passes everything: no entry means nothing to compare. That is the shape of a gate
  // that looks green because it was never given anything to check, so it is cannot-check.
  if (reg.entries.length === 0) return { cannotCheck: "the lock has no entries — an empty lock accepts every body" };

  let realCommit, realTree;
  try {
    realCommit = git(root, ["rev-parse", `${reg.commit}^{commit}`]).trim();
    realTree = git(root, ["rev-parse", `${realCommit}^{tree}`]).trim();
  } catch {
    return { cannotCheck: `baseline_commit ${reg.commit} is not a commit in this repository` };
  }
  const violations = [];
  if (realTree !== reg.tree) {
    violations.push({ what: "header", detail: `baseline_tree is ${reg.tree}, but ${reg.commit} is ${realTree}` });
  }

  const { last, unreadable } = lastDefinitions(root, files, (f) => {
    try { return readFileSync(join(root, f), "utf8"); } catch { return null; }
  });
  if (unreadable.length) {
    return { cannotCheck: `cannot read ${unreadable.length} migration(s), first: ${unreadable[0]}. An unreadable file is not an absent one.` };
  }

  for (const e of reg.entries) {
    const now = last.get(e.sig);
    if (!now) { violations.push({ sig: e.sig, what: "gone", detail: `no migration defines it any more; the lock recorded ${e.file}` }); continue; }
    if (now.body === null) { violations.push({ sig: e.sig, what: "unreadable body", detail: `${now.file} defines it without a dollar-quoted body` }); continue; }
    const sum = md5(now.body), len = String(now.body.length);
    if (sum !== e.sum || len !== e.length) {
      violations.push({ sig: e.sig, what: "body changed", detail: `locked ${e.sum}/${e.length} from ${e.file}; now ${sum}/${len} from ${now.file}` });
      continue;
    }
    if (now.file !== e.file) {
      violations.push({ sig: e.sig, what: "redefined later", detail: `locked as last defined by ${e.file}; now last defined by ${now.file}` });
      continue;
    }
    let atBaseline;
    try { atBaseline = sha256(git(root, ["show", `${realCommit}:${e.file}`])); } catch { atBaseline = null; }
    if (atBaseline === null) {
      violations.push({ sig: e.sig, what: "provenance", detail: `${e.file} does not exist at baseline ${reg.commit}` });
    } else if (atBaseline !== e.fileSha) {
      violations.push({ sig: e.sig, what: "provenance", detail: `${e.file} hashes to ${atBaseline.slice(0, 12)} at ${reg.commit}, the lock recorded ${(e.fileSha ?? "").slice(0, 12)}` });
    }
  }

  const locked = new Set(reg.entries.map((e) => e.sig));
  const unlocked = [...last.keys()].filter((s) => !locked.has(s)).sort();
  return { violations, locked: reg.entries.length, defined: last.size, unlocked, files: files.length, commit: reg.commit };
}

export function write(root, baseline) {
  const commit = git(root, ["rev-parse", `${baseline ?? "HEAD"}^{commit}`]).trim();
  const tree = git(root, ["rev-parse", `${commit}^{tree}`]).trim();
  const files = git(root, ["ls-tree", "-r", "--name-only", commit, "--", MIGRATIONS])
    .split("\n").filter((f) => f.endsWith(".sql")).sort();
  const last = new Map();
  const sha = new Map();
  for (const file of files) {
    const text = git(root, ["show", `${commit}:${file}`]);
    sha.set(file, sha256(text));
    for (const d of definitions(text)) {
      if (d.body === null) throw new Error(`${file} defines ${d.sig} without a dollar-quoted body; the lock cannot record it`);
      last.set(d.sig, { file, body: d.body });
    }
  }
  const lines = [
    "# Function definition lock — every signature a migration defines, the body it ends up with,",
    "# and the migration that holds its last definition in version order.",
    "#",
    "# Regenerate with: node scripts/db/check-function-definition-lock.mjs --write",
    "# That reads git objects at the baseline commit, never the working tree: an uncommitted edit",
    "# cannot be blessed. A change here is a change to a function body, and belongs in the review.",
    `# baseline_commit: ${commit}`,
    `# baseline_tree: ${tree}`,
    "# signature\tmd5\tlength\tmigration\tmigration_sha256",
  ];
  for (const sig of [...last.keys()].sort()) {
    const { file, body } = last.get(sig);
    lines.push([sig, md5(body), String(body.length), file, sha.get(file)].join("\t"));
  }
  writeFileSync(join(root, "scripts/db/function-definition-lock.txt"), lines.join("\n") + "\n");
  return { commit, tree, entries: last.size, files: files.length };
}

function report(r, list) {
  if (r.cannotCheck) { console.error(`[${NAME}] CANNOT CHECK — ${r.cannotCheck}`); return 2; }
  if (list) console.log(`[${NAME}] migrations=${r.files} signatures=${r.defined} locked=${r.locked} unlocked=${r.unlocked.length} baseline=${r.commit.slice(0, 12)}`);
  if (r.unlocked.length) console.log(`[${NAME}] note: ${r.unlocked.length} signature(s) defined and not locked (a new function is not a change to an old one): ${r.unlocked.slice(0, 8).join(", ")}${r.unlocked.length > 8 ? ", …" : ""}`);
  if (r.violations.length === 0) {
    console.log(`[${NAME}] OK — ${r.locked} locked signatures still have the body the lock records, from the migration that still holds the last definition`);
    return 0;
  }
  console.error(`[${NAME}] FAIL — ${r.violations.length} definition(s) no longer match the lock:`);
  for (const v of r.violations) console.error(`  ${v.sig ?? "(header)"} — ${v.what}: ${v.detail}`);
  console.error("  If the change is intended: commit the migration, then run");
  console.error("    node scripts/db/check-function-definition-lock.mjs --write");
  console.error("  and review the diff of scripts/db/function-definition-lock.txt — that diff is the review.");
  return 1;
}

function selftest() {
  const dir = mkdtempSync(join(tmpdir(), "fn-lock-"));
  const cases = [];
  const w = (p, b) => { mkdirSync(join(dir, dirname(p)), { recursive: true }); writeFileSync(join(dir, p), b); };
  const body = (tag, text) => `CREATE OR REPLACE FUNCTION public.cancel_credit_note(p_id uuid)\nRETURNS void LANGUAGE plpgsql AS $${tag}$\n${text}\n$${tag}$;\n`;
  try {
    execFileSync("git", ["init", "-q", dir]);
    execFileSync("git", ["-C", dir, "config", "user.email", "t@t"]); execFileSync("git", ["-C", dir, "config", "user.name", "t"]);
    w("scripts/db/function-definition-lock.txt", "");
    w("supabase/migrations/20260101000000_base.sql", body("f", "begin update stock set quantity = quantity - 1; end;"));
    execFileSync("git", ["-C", dir, "add", "-A"]); execFileSync("git", ["-C", dir, "commit", "-qm", "base"]);
    write(dir, "HEAD");
    const clean = check(dir);
    cases.push(["a committed tree with no change is clean", !clean.cannotCheck && clean.violations.length === 0]);

    // the real risk: a NEWER migration re-creates the function with a clamp body
    w("supabase/migrations/20260201000000_later.sql", body("g", "begin update stock set quantity = greatest(0, quantity - 1); end;"));
    const clamped = check(dir);
    cases.push(["a newer migration with a clamp body fails", !clamped.cannotCheck && clamped.violations.some((v) => v.what === "body changed")]);
    cases.push(["and it names the function", (clamped.violations ?? []).some((v) => (v.sig ?? "").startsWith("public.cancel_credit_note"))]);

    // byte-identical redefinition: still a violation, because the last definition moved
    w("supabase/migrations/20260201000000_later.sql", body("g", "begin update stock set quantity = quantity - 1; end;"));
    const moved = check(dir);
    cases.push(["an identical body at a newer number still moves the last definition and fails", !moved.cannotCheck && moved.violations.some((v) => v.what === "redefined later")]);

    // an unlocked new function is reported, not failed
    rmSync(join(dir, "supabase/migrations/20260201000000_later.sql"));
    w("supabase/migrations/20260301000000_new.sql", "CREATE OR REPLACE FUNCTION public.brand_new(a int)\nRETURNS int LANGUAGE sql AS $$ select a $$;\n");
    const added = check(dir);
    cases.push(["a brand new function is reported, not failed", !added.cannotCheck && added.violations.length === 0 && added.unlocked.includes("public.brand_new(int)")]);
    rmSync(join(dir, "supabase/migrations/20260301000000_new.sql"));

    // --write reads git objects: an uncommitted edit cannot be blessed
    w("supabase/migrations/20260101000000_base.sql", body("f", "begin update stock set quantity = greatest(0, quantity - 1); end;"));
    let blessed = false;
    try { const before = readFileSync(join(dir, "scripts/db/function-definition-lock.txt"), "utf8"); write(dir, "HEAD"); blessed = readFileSync(join(dir, "scripts/db/function-definition-lock.txt"), "utf8") !== before; } catch { blessed = false; }
    cases.push(["--write does not record an uncommitted edit", !blessed]);
    writeFileSync(join(dir, "scripts/db/function-definition-lock.txt"), "# no entries\n");
    const empty = check(dir);
    cases.push(["an empty lock is cannot-check, not a pass", Boolean(empty.cannotCheck)]);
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
let rc;
if (argv.includes("--selftest")) rc = selftest();
else if (argv.includes("--write")) {
  const i = argv.indexOf("--baseline-commit");
  const r = write(root, i >= 0 ? argv[i + 1] : undefined);
  console.log(`[${NAME}] wrote ${r.entries} signature(s) from ${r.files} migration(s) at ${r.commit} (tree ${r.tree})`);
  rc = 0;
} else rc = report(check(root), argv.includes("--list"));
process.exit(rc);
