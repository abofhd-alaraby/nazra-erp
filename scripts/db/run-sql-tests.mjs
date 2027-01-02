#!/usr/bin/env node
// Runs every SQL test that supabase/tests/registry.json marks as a gate, one psql process each,
// and keeps two different outcomes apart: a test FAILED (exit 1) and the suite COULD NOT RUN
// (exit 2). One word for both is how a broken runner reads as a broken product.
//
// Why this exists: on 2027-01-02 there were ten files in supabase/tests and two were wired into
// CI. Five of the ten set ON_ERROR_STOP off inside the file, so psql exited 0 while printing
// errors - accept_measurement_copy.sql printed twenty of them and the run still read as green.
// A file that cannot fail is not a test, and a suite nobody runs is not a gate.
//
//   node scripts/db/run-sql-tests.mjs --url "$DB_URL"
//   node scripts/db/run-sql-tests.mjs --url "$DB_URL" --only test_role_matrix.sql
//   node scripts/db/run-sql-tests.mjs --list
//
// The database comes from --url, then DB_URL, then the usual libpq variables (PGHOST, PGPORT,
// PGDATABASE, PGUSER). psql comes from --psql, then PSQL, then PATH.
//
// Exit codes: 0 every gate passed; 1 at least one gate failed; 2 nothing ran (psql missing, no
// database, a missing file, or a database name this runner refuses to write to).

import { spawnSync } from "node:child_process";
import { readFileSync, existsSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
const testsDir = join(root, "supabase/tests");
const registryPath = join(testsDir, "registry.json");

const args = process.argv.slice(2);
const opt = (name, fallback = null) => {
  const i = args.indexOf(`--${name}`);
  return i === -1 ? fallback : args[i + 1];
};
const many = (name) => args.flatMap((a, i) => (a === `--${name}` ? [args[i + 1]] : []));

const psql = opt("psql", process.env.PSQL || "psql");
const url = opt("url", process.env.DB_URL || null);
const only = many("only");
const listOnly = args.includes("--list");
// The published database is named postgres, and these tests write. A runner that can be pointed
// at it by a stray environment variable is a loaded gun; the flag is there for the day someone
// really does mean to measure the published database, and it is not the default.
const allowPublished = args.includes("--allow-published");

if (!existsSync(registryPath)) {
  console.error(`COULD NOT RUN: ${registryPath} is missing. Every SQL test must be registered.`);
  process.exit(2);
}
const registry = JSON.parse(readFileSync(registryPath, "utf8"));
const gates = (registry.tests || []).filter((t) => t.class === "gate");

if (listOnly) {
  for (const g of gates) console.log(g.file);
  process.exit(0);
}

if (only.length) {
  const known = new Set(gates.map((g) => g.file));
  const unknown = only.filter((f) => !known.has(f));
  if (unknown.length) {
    console.error(`COULD NOT RUN: not registered as a gate: ${unknown.join(", ")}`);
    process.exit(2);
  }
}

const selected = only.length ? gates.filter((g) => only.includes(g.file)) : gates;

if (!selected.length) {
  console.error("COULD NOT RUN: the registry lists no gates. An empty suite is not a pass.");
  process.exit(2);
}

// psql has to be there. Saying so is not the same as a test failing.
const psqlCheck = spawnSync(psql, ["--version"], { encoding: "utf8" });
if (psqlCheck.error || psqlCheck.status !== 0) {
  console.error(
    `COULD NOT RUN: psql (${psql}) is not available: ${psqlCheck.error?.message || "exit " + psqlCheck.status}`,
  );
  process.exit(2);
}

// Where to run. --url / DB_URL first, then libpq's own variables.
const dbArg = [];
if (url) {
  dbArg.push("-d", url);
} else if (!process.env.PGHOST && !process.env.PGDATABASE) {
  console.error("COULD NOT RUN: no database. Pass --url, set DB_URL, or set PGHOST/PGDATABASE.");
  process.exit(2);
}

const databaseName = (() => {
  if (url) {
    try {
      return decodeURIComponent(new URL(url).pathname.replace(/^\//, "")) || "";
    } catch {
      return "";
    }
  }
  return process.env.PGDATABASE || "";
})();

if (!allowPublished && ["postgres", "nazra", "nazra_erp"].includes(databaseName)) {
  console.error(
    `COULD NOT RUN: refusing to run write tests against the database named "${databaseName}". ` +
      "That name is the published database's. Build a copy, or pass --allow-published when " +
      "measuring the published database is exactly what you mean.",
  );
  process.exit(2);
}

// A quick reachability probe, so "the database is down" is not reported as "twelve tests failed".
const probe = spawnSync(psql, [...dbArg, "-Atc", "select 1"], { encoding: "utf8" });
if (probe.status !== 0) {
  console.error(`COULD NOT RUN: cannot reach the database: ${(probe.stderr || "").trim().split("\n")[0]}`);
  process.exit(2);
}

const firstError = (text) =>
  (text || "")
    .split("\n")
    .find((l) => l.includes("ERROR:") || l.includes("FATAL:")) ||
  (text || "").trim().split("\n").find(Boolean) ||
  "no output";

let failed = 0;
const results = [];

for (const gate of selected) {
  const file = join(testsDir, gate.file);
  if (!existsSync(file)) {
    results.push({ file: gate.file, status: "MISSING", detail: "registered but not on disk" });
    failed++;
    continue;
  }
  const run = spawnSync(psql, [...dbArg, "-q", "-v", "ON_ERROR_STOP=1", "-f", file], {
    encoding: "utf8",
    cwd: root,
    maxBuffer: 32 * 1024 * 1024,
  });
  const out = `${run.stdout || ""}${run.stderr || ""}`;
  if (run.status === 0) {
    results.push({ file: gate.file, status: "PASS", detail: gate.asserts || "" });
  } else {
    results.push({ file: gate.file, status: "FAIL", detail: firstError(out) });
    failed++;
  }
}

const width = Math.max(...results.map((r) => r.file.length), 4);
for (const r of results) {
  console.log(`${r.status.padEnd(7)} ${r.file.padEnd(width)}  ${r.detail}`);
}
console.log("");
console.log(
  `sql tests: ${results.length} gates, ${results.length - failed} passed, ${failed} failed` +
    (only.length ? ` (filtered: ${only.join(", ")})` : ""),
);
if (failed) {
  console.log("");
  console.log("A failing test is a result, not a runner problem: read the first ERROR line above.");
}
process.exit(failed ? 1 : 0);
