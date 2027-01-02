#!/usr/bin/env node
// The registry gate: every file in supabase/tests is either a gate that CI runs, or a
// measurement with a written reason, and no file may switch ON_ERROR_STOP off.
//
// Why this exists: the SQL tests drifted into two piles that looked the same. On 2027-01-02,
// ten files sat in supabase/tests, two were wired into CI, and five set ON_ERROR_STOP off
// inside the file so psql exited 0 no matter what they printed. Nothing in the pipeline could
// tell a test from a note to self. Fixing today's ten files without this check means the same
// drift is back with the eleventh.
//
//   node scripts/db/check-sql-test-registry.mjs
//
// Exit codes: 0 the registry and the directory agree; 1 a violation (listed by file); 2 the
// check could not run (no supabase/tests directory, no registry file, unreadable JSON). A
// violation and a check that did not run are different results and are reported separately.

import { readFileSync, readdirSync, existsSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
const testsDir = join(root, "supabase/tests");
const registryPath = join(testsDir, "registry.json");
const workflowsDir = join(root, ".github/workflows");

const couldNotRun = (why) => {
  console.error(`COULD NOT RUN: ${why}`);
  process.exit(2);
};

if (!existsSync(testsDir)) couldNotRun(`no ${testsDir}`);
if (!existsSync(registryPath)) couldNotRun(`no ${registryPath} - every SQL test must be registered`);

let registry;
try {
  registry = JSON.parse(readFileSync(registryPath, "utf8"));
} catch (e) {
  couldNotRun(`${registryPath} is not valid JSON: ${e.message}`);
}
const entries = registry.tests;
if (!Array.isArray(entries)) couldNotRun(`${registryPath} has no "tests" array`);

const onDisk = readdirSync(testsDir)
  .filter((f) => f.endsWith(".sql") || f.endsWith(".sh"))
  .sort();
const registered = new Map();
const violations = [];

const CLASSES = new Set(["gate", "measurement", "runner"]);

for (const entry of entries) {
  const { file, class: kind } = entry || {};
  if (!file) {
    violations.push(`registry entry without a "file": ${JSON.stringify(entry)}`);
    continue;
  }
  if (registered.has(file)) violations.push(`${file}: registered twice`);
  registered.set(file, entry);
  if (!CLASSES.has(kind)) {
    violations.push(`${file}: class "${kind}" is not one of gate, measurement, runner`);
  }
  if (!existsSync(join(testsDir, file))) {
    violations.push(`${file}: registered but not on disk`);
  }
  if (kind === "measurement") {
    const reason = (entry.reason || "").trim();
    if (reason.length < 40) {
      violations.push(
        `${file}: a measurement needs a written reason (why it cannot run on a clean database) of at least 40 characters; got ${reason.length}`,
      );
    }
  }
  if (kind === "gate" && !(entry.asserts || "").trim()) {
    violations.push(`${file}: a gate must say what it asserts ("asserts")`);
  }
  if (kind === "runner") {
    const runs = entry.runs || [];
    if (!runs.length) violations.push(`${file}: a runner must list what it runs ("runs")`);
    for (const target of runs) {
      const t = registered.get(target) || entries.find((e) => e && e.file === target);
      if (!t) violations.push(`${file}: runs ${target}, which is not registered`);
      else if (t.class !== "gate") violations.push(`${file}: runs ${target}, which is not a gate`);
    }
  }
}

// The other direction: a new file that nobody registered is exactly the drift this gate exists
// for, so it fails here rather than waiting for someone to notice it never ran.
for (const f of onDisk) {
  if (!registered.has(f)) violations.push(`${f}: on disk but not in registry.json`);
}

// No file may silence psql. The runner passes ON_ERROR_STOP=1, and a file that turns it off
// inside itself wins over the flag - that is the mechanism that made five files unfailable.
for (const f of onDisk) {
  if (!f.endsWith(".sql")) continue;
  const lines = readFileSync(join(testsDir, f), "utf8").split("\n");
  lines.forEach((line, i) => {
    // A comment cannot silence psql, so a comment is not a violation. The check reads the
    // statement, not the prose that explains why the statement is gone.
    const statement = line.trim().startsWith("--") ? "" : line;
    if (/\\set\s+ON_ERROR_STOP\s+(off|false)/i.test(statement)) {
      violations.push(`${f}:${i + 1}: sets ON_ERROR_STOP off - a file that cannot fail is not a test`);
    }
  });
}

// And the suite has to be reachable: some workflow must invoke the runner. Without this, a
// registry full of gates that nothing calls reads as coverage.
const workflowFiles = existsSync(workflowsDir)
  ? readdirSync(workflowsDir).filter((f) => f.endsWith(".yml") || f.endsWith(".yaml"))
  : [];
const callsRunner = workflowFiles.filter((f) =>
  readFileSync(join(workflowsDir, f), "utf8").includes("scripts/db/run-sql-tests.mjs"),
);
if (!callsRunner.length) {
  violations.push(
    "no workflow in .github/workflows invokes scripts/db/run-sql-tests.mjs - the registered gates are not run by CI",
  );
}

const gates = entries.filter((e) => e && e.class === "gate").length;
const measurements = entries.filter((e) => e && e.class === "measurement").length;
const runners = entries.filter((e) => e && e.class === "runner").length;

console.log(
  `sql test registry: ${onDisk.length} files on disk, ${gates} gates, ${measurements} measurements, ${runners} runners`,
);
console.log(`run by: ${callsRunner.length ? callsRunner.join(", ") : "(nothing)"}`);

if (violations.length) {
  console.log("");
  for (const v of violations) console.log(`VIOLATION ${v}`);
  console.log("");
  for (const v of violations) console.log(`::error title=SQL test registry::${v}`);
  process.exit(1);
}

console.log("no violations");
process.exit(0);
