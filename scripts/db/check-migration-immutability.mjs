#!/usr/bin/env node
// Gate: a migration that is already on main may not be edited, renamed or deleted.
//
// Why: a migration file is not source code that happens to run once. It is the
// record of what a database already did. Editing one changes what every database
// built AFTER the edit gets, and leaves every database built BEFORE it alone. The
// same file then means two different things, decided by when the database was
// created, and no migration applies the difference.
//
// Measured on 2026-12-31 (main 968946d1):
//   20261209142300_invoice_paid_amount_single_writer.sql has been applied on the
//   published database since 9 December (blob 49e341b8). Six open pull requests
//   carried a version of that file with the one-time data correction put back
//   inside it (blob 9848fd6b). On a clean build that block raises
//   ONETIME_TARGET_ROWS_MISSING, the migration's transaction rolls back, and the
//   five functions and four triggers the file creates are never created at all.
//   20261228181000_33_stock_guard.sql is the same shape: the pull request adds
//   back the line `\set ON_ERROR_STOP on`, which `supabase db reset` rejects with
//   SQLSTATE 42601 (recorded in 20261228261000_33_stock_guard_meta_command_removed).
//
// How: the baseline file holds sha256 of every migration as it stands on main.
//   in baseline, hash equal        -> OK
//   in baseline, hash different    -> FAIL  (edited)
//   in baseline, file gone         -> FAIL  (renamed or deleted)
//   not in baseline                -> OK    (a new migration), counted and reported
//   not in baseline, version older than the newest baseline version -> WARN
//     (a new migration that sorts before one already applied: the database that
//      already applied the newer one will still run this, but in a different
//      order than a database built from scratch)
//
// The same baseline is the provenance source for scripts/db/check-guard-fingerprints.mjs:
// a guard fingerprint records the sha256 of the migration that produced it, taken
// from this file. One baseline, two gates - edit a migration and both go red.
//
// The baseline only ever grows. --write appends new files and REFUSES to rewrite
// an existing entry, so this tool cannot be used to bless an edit. The only way
// to change an applied migration is to edit the baseline by hand in a commit
// somebody reviews, which is a visible decision, not an accident.
//
// usage:
//   node scripts/db/check-migration-immutability.mjs            # the gate
//   node scripts/db/check-migration-immutability.mjs --write    # record new files
//
// exit: 0 clean · 1 violations · 2 cannot check (baseline missing or unreadable)
import {
  readdirSync,
  readFileSync,
  writeFileSync,
  appendFileSync,
  existsSync,
} from "node:fs";
import { createHash } from "node:crypto";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const DIR = process.env.MIGRATIONS_DIR ?? "supabase/migrations";
const BASELINE =
  process.env.MIGRATIONS_BASELINE ??
  join(HERE, "migrations-immutability-baseline.txt");
const WRITE = process.argv.includes("--write");
// A migration that is not in the baseline must be DECLARED, with a reason. An
// undeclared file is a file nothing accounts for: it is neither an applied record
// (checked) nor a declared addition (reviewed), so it passes by being invisible.
const DECLARED =
  process.env.MIGRATIONS_DECLARED ?? join(HERE, "migrations-declared-new.txt");
const VERSION = /^(\d{14})_/;

// Line endings are normalised before hashing: a checkout that rewrites CRLF must
// not read as an edit. A real content change still changes the hash.
const sha256 = (p) =>
  createHash("sha256")
    .update(readFileSync(p, "utf8").replace(/\r\n/g, "\n"), "utf8")
    .digest("hex");

function fail(msg) {
  console.error(msg);
  process.exit(2);
}

if (!existsSync(BASELINE)) {
  fail(
    `FAIL: baseline not found: ${BASELINE}\nA gate without its baseline cannot pass. Restore it from main.`,
  );
}

const baseline = new Map(); // path -> hash
for (const line of readFileSync(BASELINE, "utf8").split("\n")) {
  const t = line.trim();
  if (!t || t.startsWith("#")) continue;
  const m = t.match(/^([0-9a-f]{64})\s{2}(\S.*)$/);
  if (!m) fail(`FAIL: baseline line is not "<sha256>  <path>": ${t}`);
  baseline.set(m[2], m[1]);
}

if (baseline.size === 0) {
  fail(
    `FAIL: ${BASELINE} has no fingerprint lines. An empty baseline makes every file "new" and nothing "edited", so the gate would pass while checking nothing. A gate with nothing to compare against cannot pass.`,
  );
}

const declared = new Map(); // path -> reason
if (existsSync(DECLARED)) {
  let rawDeclared;
  try {
    rawDeclared = readFileSync(DECLARED, "utf8");
  } catch (e) {
    fail(`FAIL: cannot read ${DECLARED}: ${e.message}`);
  }
  for (const line of rawDeclared.split("\n")) {
    const t = line.replace(/\r$/, "");
    if (!t.trim() || t.trim().startsWith("#")) continue;
    const m = t.match(/^(\S.*?)\t+(.+)$/);
    if (!m) fail(`FAIL: declared-new line is not "<path><TAB><reason>": ${t}`);
    const reason = m[2].trim();
    if (reason.length < 10)
      fail(`FAIL: declared-new entry for ${m[1]} has no reason. A new migration is declared with why it is new, not just that it is.`);
    if (declared.has(m[1]))
      fail(`FAIL: ${m[1]} is declared twice in ${DECLARED}`);
    declared.set(m[1], reason);
  }
}

const present = new Map(); // path -> hash, only .sql under DIR
// The scan is one directory deep on purpose: the runner applies the files in
// supabase/migrations/ and nothing under it. A subdirectory is therefore a file
// that is neither applied nor checked, so it fails here instead of passing unseen.
for (const d of readdirSync(DIR, { withFileTypes: true })) {
  if (d.isDirectory())
    fail(
      `FAIL: ${join(DIR, d.name)} is a directory. A migration in a subdirectory is neither applied by the runner nor checked here. Move it into ${DIR}/ or delete it.`,
    );
}
for (const f of readdirSync(DIR).sort()) {
  if (!f.endsWith(".sql")) continue;
  const p = join(DIR, f);
  present.set(p, sha256(p));
}

const edited = [];
const missing = [];
for (const [p, h] of baseline) {
  if (!present.has(p)) missing.push(p);
  else if (present.get(p) !== h) edited.push([p, h, present.get(p)]);
}
const added = [...present.keys()].filter((p) => !baseline.has(p));

// The inventory is the point: every .sql in the tree is either an applied record or
// a declared addition. Nothing else is allowed to exist.
const undeclared = added.filter((p) => !declared.has(p));
const declaredMissing = [...declared.keys()].filter((p) => !present.has(p));
const declaredApplied = [...declared.keys()].filter((p) => baseline.has(p));

// the version lives in the file name, not in the path: match the basename
const versionOf = (p) => (p.split("/").pop().match(VERSION) ?? [])[1] ?? "";
const baselineVersions = [...baseline.keys()]
  .map(versionOf)
  .filter(Boolean)
  .sort();
const newestBaseline = baselineVersions.at(-1) ?? "";
const backdated = added
  .map((p) => [p, versionOf(p)])
  .filter(([, v]) => v && v < newestBaseline);

if (!WRITE) {
  if (undeclared.length || declaredMissing.length || declaredApplied.length) {
    console.error(
      `FAIL: the inventory does not add up: ${present.size} .sql in ${DIR}, ${baseline.size} applied, ${declared.size} declared new.`,
    );
    for (const p of undeclared)
      console.error(
        `  undeclared  ${p}\n    not in the baseline and not in ${DECLARED}. Declare it with a reason, or record it with --write once it is applied.`,
      );
    for (const p of declaredMissing)
      console.error(
        `  declared but not in the tree  ${p}\n    a declaration for a file that does not exist is a line nothing checks.`,
      );
    for (const p of declaredApplied)
      console.error(
        `  declared and already applied  ${p}\n    remove the declaration: the baseline already covers it.`,
      );
    process.exit(1);
  }
}

const summary = process.env.GITHUB_STEP_SUMMARY;
const summaryLines = [];
const note = (line) => {
  console.log(line);
  summaryLines.push(line);
};

note(
  `applied migrations: ${baseline.size} in the baseline · ${present.size} .sql in ${DIR}`,
);
note(`declared new migrations: ${declared.size}`);
note(
  `inventory: ${present.size} .sql = ${baseline.size} applied + ${declared.size} declared new`,
);
// The equation is a condition, not a report. If it does not hold, some file is
// counted twice or not at all, and the inventory above is decoration.
if (present.size !== baseline.size + declared.size) {
  console.error(
    `FAIL: the inventory equation does not hold: ${present.size} .sql in ${DIR} != ${baseline.size} applied + ${declared.size} declared new. Every file must be counted exactly once.`,
  );
  process.exit(1);
}

if (WRITE) {
  if (edited.length || missing.length) {
    console.error(
      "\nFAIL: --write only records NEW migrations. It will not rewrite an applied one:",
    );
    for (const [p, was, now] of edited)
      console.error(
        `  edited   ${p}\n    baseline ${was}\n    now      ${now}`,
      );
    for (const p of missing) console.error(`  missing  ${p}`);
    console.error(
      "\nAn applied migration is a record, not source. Put the change in a NEW migration.",
    );
    process.exit(1);
  }
  if (!added.length) {
    note(
      "nothing to record: the baseline already covers every migration in this tree",
    );
    if (summary)
      appendFileSync(
        summary,
        `## Migration immutability\n\n- ${baseline.size} applied migrations, no new files\n\n**OK**\n`,
      );
    process.exit(0);
  }
  const lines = [...baseline.entries()].map(([p, h]) => `${h}  ${p}`);
  for (const p of added) lines.push(`${present.get(p)}  ${p}`);
  lines.sort((a, b) => a.slice(66).localeCompare(b.slice(66)));
  writeFileSync(BASELINE, lines.join("\n") + "\n");
  note(`recorded ${added.length} new migration(s) in ${BASELINE}`);
  for (const p of added) note(`  + ${p}`);
  if (summary) {
    appendFileSync(
      summary,
      `## Migration immutability\n\n- recorded ${added.length} new migration(s)\n\n**OK**\n`,
    );
  }
  process.exit(0);
}

for (const [p, was, now] of edited) {
  console.error(`FAIL: applied migration was edited: ${p}`);
  console.error(`  baseline sha256 ${was}`);
  console.error(`  now      sha256 ${now}`);
  console.error(
    `::error title=Applied migration edited::${p} is already applied on the published database. Put the change in a NEW migration.`,
  );
  summaryLines.push(`- edited: \`${p}\``);
}
for (const p of missing) {
  console.error(`FAIL: applied migration is gone (deleted or renamed): ${p}`);
  console.error(
    `::error title=Applied migration removed::${p} is in the baseline but not in ${DIR}. Renaming an applied migration re-runs it on every database that did not record the new name.`,
  );
  summaryLines.push(`- removed: \`${p}\``);
}
for (const p of added) note(`  new: ${p}`);
for (const [p, v] of backdated) {
  console.log(
    `WARN: ${p} is new but its version ${v} sorts before ${newestBaseline}, which is already applied. A database built from scratch runs it in a different order than one that already applied ${newestBaseline}.`,
  );
  console.log(
    `::warning title=New migration is back-dated::${p} (${v}) sorts before ${newestBaseline}.`,
  );
  summaryLines.push(
    `- back-dated new file: \`${p}\` (${v} < ${newestBaseline})`,
  );
}

if (summary) {
  appendFileSync(
    summary,
    [
      "## Migration immutability",
      "",
      `- ${baseline.size} applied migrations in the baseline, ${present.size} in the tree`,
      `- ${added.length} new migration(s)`,
      ...(summaryLines.some((l) => l.startsWith("- "))
        ? ["", ...summaryLines.filter((l) => l.startsWith("- "))]
        : []),
      "",
      edited.length || missing.length ? "**FAILED**" : "**OK**",
      "",
    ].join("\n") + "\n",
  );
}

if (edited.length || missing.length) {
  console.error(
    "\nAn applied migration is the record of what a database already did. Editing it makes the same file",
  );
  console.error(
    "mean two things, decided by when the database was built, and no migration applies the difference.",
  );
  console.error(
    "Write a new migration instead: a new 14-digit version that alters the final state, idempotent so it",
  );
  console.error(
    "runs on a database that has the old file and on a clean build.",
  );
  process.exit(1);
}

console.log("OK: every applied migration is unchanged");
