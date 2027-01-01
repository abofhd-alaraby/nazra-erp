#!/usr/bin/env node
// Gate: every migration in supabase/migrations must have a unique 14-digit version.
// A duplicate version makes `supabase db reset` fail with
//   duplicate key value violates unique constraint "schema_migrations_pkey"
// and the failure names a version number, not the two files that share it.
// This check names the files, before any database is started.
//
// usage:
//   node scripts/db/check-migration-versions.mjs
//   node scripts/db/check-migration-versions.mjs --selftest
//
// exit: 0 clean · 1 a duplicate or unversioned file was found · 2 cannot check
// (docs/governance/GATE_CONTRACT.md)
import {
  LANE,
  SELFTEST_ENV,
  annotate,
  listDir,
  selftestResult,
  verdict,
} from "./gate-contract.mjs";
import { spawnSync } from "node:child_process";
import {
  mkdirSync,
  mkdtempSync,
  rmSync,
  statSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const GATE = "migration-versions";
const DIR = process.env.MIGRATIONS_DIR ?? "supabase/migrations";
const VERSION = /^(\d{14})_/;
// A non-.sql file that shares a version with a migration is not applied by the
// Supabase CLI, so it cannot break a build. It is still ambiguous by name, and
// whether that is a warning or a hard failure belongs to the caller.
const FAIL_ON_SIDECAR = process.argv.includes("--fail-on-sidecar-collision");

// The type readdir reports is a hint, not evidence. A filesystem that answers
// DT_UNKNOWN makes every entry look like "not a file", and a .sql skipped that way
// is a migration the gate did not count - it would report "0 .sql files" and exit
// clean. Ask the inode, and treat an entry that cannot be stat'ed as evidence this
// run could not read, not as a file it cleared.
function classify(dir) {
  const listing = listDir(dir);
  if (!listing.ok)
    return {
      files: [],
      others: [],
      cannotCheck: [
        `cannot read ${dir}: ${listing.error}. A gate that checked nothing is not a gate.`,
      ],
    };
  const files = [];
  const others = [];
  const cannotCheck = [];
  for (const entry of listing.entries) {
    const path = join(dir, entry.name);
    let stat;
    try {
      stat = statSync(path);
    } catch (e) {
      cannotCheck.push(
        `${path}: listed in ${dir} but cannot be stat'ed (${e.message}). It is neither counted nor cleared.`,
      );
      continue;
    }
    if (stat.isFile() && entry.name.endsWith(".sql")) files.push(entry.name);
    else others.push(entry.name);
  }
  return { files: files.sort(), others: others.sort(), cannotCheck };
}

function evaluate(dir, { failOnSidecar = FAIL_ON_SIDECAR } = {}) {
  const { files, others, cannotCheck } = classify(dir);
  if (!files.length)
    cannotCheck.push(
      `no .sql files in ${dir} - a gate that checked nothing is not a gate`,
    );

  const byVersion = new Map();
  const unversioned = [];
  for (const f of files) {
    const m = f.match(VERSION);
    if (!m) {
      unversioned.push(f);
      continue;
    }
    if (!byVersion.has(m[1])) byVersion.set(m[1], []);
    byVersion.get(m[1]).push(f);
  }
  const duplicates = [...byVersion.entries()].filter(([, fs]) => fs.length > 1);

  // A non-.sql file sharing a version with a .sql file is not a migration, but it
  // confuses anything that keys on the filename. Reported as a note, not a finding.
  const sidecars = others
    .map((f) => [f, (f.match(VERSION) ?? [])[1]])
    .filter(([, v]) => v && byVersion.has(v));

  const violation = [];
  for (const f of unversioned)
    violation.push(
      `${join(dir, f)} has no 14-digit version prefix. A file the CLI cannot order is not a migration it applies.`,
    );
  for (const [v, fs] of duplicates)
    violation.push(
      `version ${v} is used by ${fs.length} migrations: ${fs.map((f) => join(dir, f)).join(", ")}. Rename the newer file to a version that is not taken; renumbering the older one re-runs it on every database that already applied it.`,
    );
  if (failOnSidecar && sidecars.length)
    violation.push(
      `${sidecars.length} non-.sql file(s) share a version with a migration (--fail-on-sidecar-collision): ${sidecars.map(([f, v]) => `${f} (${v})`).join(", ")}`,
    );

  const note = sidecars.map(
    ([f, v]) =>
      `${join(dir, f)} shares version ${v} with a .sql migration. Not applied by the CLI, so not a duplicate; ambiguous by name.`,
  );
  const facts = [
    `${files.length} .sql migration(s), ${byVersion.size} distinct version(s)`,
    `${others.length} other entr(y/ies) in ${dir}, not applied by the CLI`,
  ];
  return { files, others, facts, note, violation, cannotCheck };
}

function selftest() {
  const root = mkdtempSync(join(tmpdir(), "migver-"));
  const script = fileURLToPath(import.meta.url);
  const cases = [];
  const add = (name, want, wantOut, mutate, args = []) =>
    cases.push({ name, want, wantOut, mutate, args });

  const two = (d) => {
    writeFileSync(join(d, "20260101000000_a.sql"), "select 1;\n");
    writeFileSync(join(d, "20260102000000_b.sql"), "select 2;\n");
  };

  add("three unique versions pass", 0, "OK: every migration version is unique", two);
  add(
    "a duplicate version is rejected and names both files",
    1,
    "20260101000000_a.sql, ",
    (d) => {
      two(d);
      writeFileSync(join(d, "20260101000000_a_again.sql"), "select 3;\n");
    },
  );
  add(
    "a .sql with no version prefix is rejected",
    1,
    "has no 14-digit version prefix",
    (d) => {
      two(d);
      writeFileSync(join(d, "fix_the_thing.sql"), "select 4;\n");
    },
  );
  add(
    "a non-.sql file sharing a version is a note, not a failure",
    0,
    "shares version",
    (d) => {
      two(d);
      writeFileSync(join(d, "20260101000000_a.md"), "notes\n");
    },
  );
  add(
    "the same sidecar is a failure under --fail-on-sidecar-collision",
    1,
    "--fail-on-sidecar-collision",
    (d) => {
      two(d);
      writeFileSync(join(d, "20260101000000_a.md"), "notes\n");
    },
    ["--fail-on-sidecar-collision"],
  );
  add(
    "a directory named *.sql is ignored, not counted as a migration",
    0,
    "not applied by the CLI",
    (d) => {
      two(d);
      mkdirSync(join(d, "20260103000000_dir.sql"), { recursive: true });
    },
  );
  add("an empty directory cannot be checked", 2, "checked nothing", () => {});
  add(
    "an entry that cannot be stat'ed cannot be checked",
    2,
    "cannot be stat'ed",
    (d) => {
      two(d);
      symlinkSync(join(d, "gone.sql"), join(d, "20260103000000_dangling.sql"));
    },
  );
  add(
    "a duplicate is not hidden by an entry that cannot be stat'ed (1, not 2)",
    1,
    "version 20260101000000 is used by 2 migrations",
    (d) => {
      two(d);
      writeFileSync(join(d, "20260101000000_a_again.sql"), "select 3;\n");
      symlinkSync(join(d, "gone.sql"), join(d, "20260103000000_dangling.sql"));
    },
  );
  add(
    "an unwritable summary turns a clean verdict into 2",
    2,
    "cannot append to GITHUB_STEP_SUMMARY",
    two,
  );
  add(
    "an unwritable summary does not hide a duplicate",
    1,
    "version 20260101000000 is used by 2 migrations",
    (d) => {
      two(d);
      writeFileSync(join(d, "20260101000000_a_again.sql"), "select 3;\n");
    },
  );

  let failed = 0;
  for (const [i, c] of cases.entries()) {
    const dir = mkdtempSync(join(root, "m-"));
    const target = join(dir, "migrations");
    mkdirSync(target, { recursive: true });
    const summaryBlocked = c.name.includes("unwritable summary");
    c.mutate(target);
    const env = {
      ...process.env,
      ...SELFTEST_ENV,
      MIGRATIONS_DIR: target,
      GITHUB_STEP_SUMMARY: summaryBlocked ? dir : "",
    };
    const r = spawnSync(process.execPath, [script, ...c.args], {
      cwd: dir,
      encoding: "utf8",
      env,
    });
    const out = `${r.stdout ?? ""}\n${r.stderr ?? ""}`;
    // The exit code and the message are two claims. A case that asserts the code
    // and one phrase does not prove which lane produced it, so a case may also
    // assert the lane header: "COULD NOT CHECK (1)" is not "CONFIRMED VIOLATION (1)".
    // A summary-write failure exits through finish(), so its evidence is the RESULT
    // line, not a lane: the verdict was reached and its record could not be written.
    const lane =
      summaryBlocked ? null : c.want === 1 ? LANE.violation : c.want === 2 ? LANE.cannotCheck : null;
    const laneOk = lane ? out.includes(`${lane} (`) : true;
    const ok = r.status === c.want && out.includes(c.wantOut) && laneOk;
    if (!ok) failed += 1;
    console.log(`CASE ${i + 1}  ${c.name} — expected exit ${c.want}, got ${r.status}`);
    console.log(`  expected in the output: ${JSON.stringify(c.wantOut)}${lane ? ` and the lane ${JSON.stringify(lane)}` : ""}`);
    for (const line of out.trimEnd().split("\n")) console.log(`    ${line}`);
    console.log(`  ${ok ? "PASS" : "FAIL"}`);
    rmSync(dir, { recursive: true, force: true });
  }
  rmSync(root, { recursive: true, force: true });
  selftestResult({ name: GATE, cases: cases.length, failed });
}

if (process.argv.slice(2).includes("--selftest")) selftest();

const { files, facts, note, violation, cannotCheck } = evaluate(DIR);

console.log(`migrations: ${files.length} .sql files`);
for (const n of note) console.log(`note: ${n}`);
for (const n of note) annotate("warning", "Migration version shared with a non-.sql file", n);
if (violation.length) {
  console.error(`\nFAIL: ${violation.length} version problem(s) in ${DIR}:`);
  for (const v of violation) {
    console.error(`  ${v}`);
    annotate("error", "Migration version problem", v);
  }
  console.error("\nRename the newer file to a version that is not taken. Do not renumber the older one:");
  console.error("any database that already applied it would run it a second time.");
}
if (!violation.length && !cannotCheck.length)
  console.log("OK: every migration version is unique");
verdict({
  name: GATE,
  title: "Migration version check",
  facts,
  note,
  violation,
  cannotCheck,
});
