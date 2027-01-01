#!/usr/bin/env node
// Builds a local database the way CI builds one: from supabase/migrations, in order, with
// nothing hand-written in between.
//
// Why this exists: the tests used to run on a database built from hand-written stand-ins
// (supabase/tests/harness/*.sql). Those stand-ins were wrong three times in one day - a
// permissive expenses policy that hid a broken assertion, audit functions carrying pre-fix
// bodies, and a database built SQL_ASCII so length() counted bytes where CI counted characters.
// Every one of those produced a local green over a CI red. The fix is not a better stand-in; it
// is not having one. This runner applies the real migrations and nothing else.
//
//   node scripts/db/build-local-db.mjs --database nazra_local
//   node scripts/db/build-local-db.mjs --database nazra_local --test supabase/tests/test_expense_decision_actor.sql
//
// Connection comes from the usual libpq variables (PGHOST, PGPORT, PGUSER), or --psql for a
// specific client binary.
//
// Exit codes: 0 built (and every undeclared migration applied), 1 a migration failed that is not
// declared below, 2 a declared exception was skipped in an environment where it must run, 3 the
// database could not be created as UTF8.

import { execFileSync } from "node:child_process";
import { readdirSync, existsSync, mkdtempSync, cpSync } from "node:fs";
import { join, resolve } from "node:path";
import { tmpdir } from "node:os";

// A migration may fail here only for a reason that is the environment's, not the schema's, and
// only on a plain PostgreSQL server. `coveredInCI` says where the thing it checks is still
// checked: the DB gates job builds on Supabase, where pg_cron and the realtime publication
// exist and where the grant defaults the two self-checking migrations assert are in force.
const DECLARED_EXCEPTIONS = new Map([
  [
    "20260331173504_675b7879-c620-4aaa-9ecd-c512715f7758.sql",
    {
      reason:
        "installs the pg_cron extension, which a plain PostgreSQL server does not have",
      coveredInCI: true,
    },
  ],
  [
    "20260514055529_34f4a1fb-68c7-4423-8e45-60f279beb81f.sql",
    {
      reason:
        "installs the pg_cron extension, which a plain PostgreSQL server does not have",
      coveredInCI: true,
    },
  ],
  [
    "20260525144652_387e4121-76f6-4113-889d-0c4b61774015.sql",
    {
      reason:
        "adds tables to the supabase_realtime publication, which only Supabase creates",
      coveredInCI: true,
    },
  ],
  [
    "20260531035131_686d2d73-0fc6-4a25-9059-b8aa7f1e8341.sql",
    {
      reason:
        "adds tables to the supabase_realtime publication, which only Supabase creates",
      coveredInCI: true,
    },
  ],
  [
    "20261204140000_fix051_revoke_public_function_grants.sql",
    {
      reason:
        "self-check: asserts the grant defaults Supabase applies, so it fails on a server with PostgreSQL defaults",
      coveredInCI: true,
    },
  ],
  [
    "20261210400000_revoke_anon_on_public_sequences.sql",
    {
      reason:
        "self-check: asserts the sequence grants Supabase applies, so it fails on a server with PostgreSQL defaults",
      coveredInCI: true,
    },
  ],
]);

const args = process.argv.slice(2);
const opt = (name, fallback = null) => {
  const i = args.indexOf(`--${name}`);
  return i === -1 ? fallback : args[i + 1];
};
const many = (name) =>
  args.flatMap((a, i) => (a === `--${name}` ? [args[i + 1]] : []));

const database = opt("database", "nazra_local");
const psql = opt("psql", process.env.PSQL || "psql");
const environment = opt("env", "local"); // local | supabase
const tests = many("test");

// The migrations come from the commit, not from whatever is on disk. A working tree can be
// missing files - this one was, 448 of them - and a build that reads the disk then reports a
// function "does not exist" while the commit defines it, which is a false alarm dressed as a
// finding. `--worktree` exists for the case where the files on disk are the point.
const fromWorktree = args.includes("--worktree");
let root = process.cwd();
if (!fromWorktree) {
  const commit = opt("commit", "HEAD");
  root = mkdtempSync(join(tmpdir(), "nazra-build-"));
  execFileSync("bash", ["-c", `git archive ${commit} | tar -x -C ${root}`], {
    stdio: "pipe",
  });
  console.log(`source: commit ${commit} exported to ${root}`);
} else {
  console.log("source: the working tree (--worktree)");
}

const migrationsDir = join(root, "supabase/migrations");
const scaffolding = join(
  root,
  "supabase/tests/harness/00_supabase_scaffolding.sql",
);
// The scaffolding may be newer than the commit (it is being written right now); take the file
// from the working tree when the commit does not carry it yet.
if (
  !fromWorktree &&
  !existsSync(scaffolding) &&
  existsSync("supabase/tests/harness/00_supabase_scaffolding.sql")
) {
  cpSync("supabase/tests/harness/00_supabase_scaffolding.sql", scaffolding);
  console.log(
    "scaffolding: taken from the working tree (not in the commit yet)",
  );
}

if (environment === "supabase") DECLARED_EXCEPTIONS.clear();

// A full connection URL, when CI has one (Supabase prints DB_URL). The database name is swapped
// in the path, so the same server serves the CI database and the local one being compared to it.
const baseUrl = opt("url");
const dbArg = (name) =>
  baseUrl ? baseUrl.replace(/\/[^/?]*(\?|$)/, `/${name}$1`) : name;

const run = (dbName, file) => {
  try {
    execFileSync(
      psql,
      ["-d", dbArg(dbName), "-q", "-v", "ON_ERROR_STOP=1", "-f", file],
      { stdio: "pipe" },
    );
    return { ok: true };
  } catch (e) {
    const out = `${e.stdout || ""}${e.stderr || ""}`;
    const firstError =
      out.split("\n").find((l) => l.includes("ERROR:")) ||
      out.trim().split("\n")[0] ||
      "no output";
    return {
      ok: false,
      error: firstError.replace(/^psql:[^:]*:\d*:\s*/, "").trim(),
    };
  }
};

const query = (dbName, sql) =>
  execFileSync(psql, ["-d", dbArg(dbName), "-Atc", sql], {
    encoding: "utf8",
  }).trim();

// 1. The database, explicitly UTF8. initdb's default is SQL_ASCII, and in SQL_ASCII length()
//    counts bytes: the same Arabic body is 5734 "characters" there and 5209 in CI, and a guard
//    that compares lengths then fails locally and passes in CI for no schema reason at all.
execFileSync(
  psql,
  ["-d", dbArg("postgres"), "-q", "-c", `DROP DATABASE IF EXISTS ${database}`],
  { stdio: "pipe" },
);
execFileSync(
  psql,
  [
    "-d",
    dbArg("postgres"),
    "-q",
    "-c",
    `CREATE DATABASE ${database} ENCODING 'UTF8' TEMPLATE template0`,
  ],
  { stdio: "pipe" },
);

// The extensions schema is on the search path, as it is on Supabase, so an unqualified digest()
// resolves the same way in both builds.
execFileSync(
  psql,
  [
    "-d",
    dbArg("postgres"),
    "-q",
    "-c",
    `ALTER DATABASE ${database} SET search_path = "$user", public, extensions`,
  ],
  { stdio: "pipe" },
);

const encoding = query(
  database,
  "select pg_encoding_to_char(encoding) from pg_database where datname = current_database()",
);
if (encoding !== "UTF8") {
  console.error(
    `FAIL: the database is ${encoding}, not UTF8. length() would count bytes, not characters.`,
  );
  process.exit(3);
}

// 2. What Supabase provides before any migration runs, and nothing else.
const scaffold = run(database, scaffolding);
if (!scaffold.ok) {
  console.error(
    `FAIL: the Supabase scaffolding did not apply: ${scaffold.error}`,
  );
  process.exit(1);
}

// 3. Every migration, in order.
const files = readdirSync(migrationsDir)
  .filter((f) => f.endsWith(".sql"))
  .sort();
const applied = [];
const skipped = [];
const undeclared = [];

for (const f of files) {
  const result = run(database, join(migrationsDir, f));
  if (result.ok) {
    applied.push(f);
    if (DECLARED_EXCEPTIONS.has(f)) {
      // A declared exception that now applies is not a failure, but it is news: the declaration
      // has gone stale and should be removed.
      console.log(`NOTE   ${f} now applies; its declaration can go`);
    }
    continue;
  }
  const declared = DECLARED_EXCEPTIONS.get(f);
  if (declared) skipped.push({ file: f, ...declared, error: result.error });
  else undeclared.push({ file: f, error: result.error });
}

console.log(
  `\nmigrations: ${applied.length} applied, ${skipped.length} declared exceptions, ${undeclared.length} undeclared`,
);

if (skipped.length) {
  console.log("\ndeclared exceptions (environment only, checked in CI):");
  console.log("  file".padEnd(66) + "covered in CI  reason");
  for (const s of skipped) {
    console.log(
      `  ${s.file.padEnd(64)} ${String(s.coveredInCI).padEnd(13)} ${s.reason}`,
    );
  }
}

if (undeclared.length) {
  console.error("\nFAIL: migrations that failed and are not declared:");
  for (const u of undeclared) console.error(`  ${u.file}\n    ${u.error}`);
  process.exit(1);
}

// 4. The test files the caller asked for, against this database.
let testFailures = 0;
for (const t of tests) {
  const file = existsSync(t) ? t : join(root, t);
  if (!existsSync(file)) {
    console.error(`FAIL: no such test file: ${t}`);
    testFailures += 1;
    continue;
  }
  const result = run(database, file);
  if (result.ok) console.log(`PASS   ${t}`);
  else {
    console.error(`FAIL   ${t}\n    ${result.error}`);
    testFailures += 1;
  }
}

process.exit(testFailures === 0 ? 0 : 1);
