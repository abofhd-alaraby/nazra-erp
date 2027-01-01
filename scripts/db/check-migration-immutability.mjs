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
// How: the baseline file is a SNAPSHOT OF ONE COMMIT, not a list somebody keeps by
// hand. Its header names the commit and the tree it was sealed at:
//
//   # baseline_commit: 968946d1a6d86e9f566adf2a67ee9c1e40f0d8fe
//   # baseline_tree:   f932bbef040cb3745cb19b2dfdcc8544662d8eb3
//
// and it holds `<sha256>  <path>` for every .sql under supabase/migrations at that
// commit. The gate reads the same tree back out of git and compares both ways:
//
//   every baseline line must be a blob at the sealed commit, same sha256
//   every .sql at the sealed commit must be a line in the baseline
//
// so the file is proven to be that commit's tree and nothing else. Then, against
// the tree being checked:
//
//   in baseline, hash equal        -> OK
//   in baseline, hash different    -> FAIL  (edited)
//   in baseline, file gone         -> FAIL  (renamed or deleted)
//   not in baseline, declared      -> OK    (a new migration, reviewed)
//   not in baseline, not declared  -> FAIL  (a file nothing accounts for)
//   not in baseline, version older than the newest baseline version -> WARN
//     (a new migration that sorts before one already applied: the database that
//      already applied the newer one will still run this, but in a different
//      order than a database built from scratch)
//
// Why the seal is a commit and not a hand-written list: a hash list that anyone
// can append to is a list that can bless an edit. Append the edited file's new
// hash and the gate has nothing to compare it against. With the seal, the only way
// a hash enters the file is `--write`, which reads it out of the object database
// at a commit - never out of the working tree - so an edit in the working tree
// cannot be recorded at all. Changing an applied migration then means committing
// the change, re-sealing at that commit, and changing three files in one reviewed
// commit; and scripts/db/check-guard-fingerprints.mjs goes red anyway, because
// every guard fingerprint carries the sha256 of the migration it was read from.
//
// The same baseline is the provenance source for scripts/db/check-guard-fingerprints.mjs:
// a guard fingerprint records the sha256 of the migration that produced it, taken
// from this file. One baseline, two gates - edit a migration and both go red.
//
// usage:
//   node scripts/db/check-migration-immutability.mjs                     # the gate
//   node scripts/db/check-migration-immutability.mjs --selftest          # prove it bites
//   node scripts/db/check-migration-immutability.mjs --write [--seal-at <commit>]
//   node scripts/db/check-migration-immutability.mjs --declare <path> --reason "..."
//
// --write re-seals the whole file from a commit (default: origin/main). It reads
// git objects, not the working tree, and it refuses to seal at a commit that is
// not in this history.
//
// exit: 0 clean · 1 violation · 2 cannot check (docs/governance/GATE_CONTRACT.md)
import {
  EXIT,
  SELFTEST_ENV,
  annotate,
  classifySqlEntries,
  readText,
  selftestResult,
  verdict,
  listDir,
  sha256Text,
  gitRepo,
  gitCommit,
  gitTree,
  gitIsAncestor,
  gitTreeSqlHashes,
} from "./gate-contract.mjs";
import { join, resolve, relative, sep, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { spawnSync } from "node:child_process";
import {
  mkdirSync,
  mkdtempSync,
  writeFileSync,
  rmSync,
  appendFileSync,
  symlinkSync,
} from "node:fs";
import { tmpdir } from "node:os";

const HERE = dirname(fileURLToPath(import.meta.url));
const GATE = "migration-immutability";
const DIR = process.env.MIGRATIONS_DIR ?? "supabase/migrations";
const BASELINE =
  process.env.MIGRATIONS_BASELINE ??
  join(HERE, "migrations-immutability-baseline.txt");
const DECLARED =
  process.env.MIGRATIONS_DECLARED ??
  join(HERE, "migrations-declared-new.txt");
// A migration that is not in the baseline must be DECLARED, with a reason. An
// undeclared file is a file nothing accounts for: it is neither an applied record
// (checked against the seal) nor a declared addition (reviewed), so it would pass
// by being invisible.
const VERSION = /^(\d{14})_/;
const HEADER_COMMIT = /^#\s*baseline_commit:\s*([0-9a-f]{7,40})\s*$/;
const HEADER_TREE = /^#\s*baseline_tree:\s*([0-9a-f]{7,40})\s*$/;

const argv = process.argv.slice(2);
const opt = (name) => {
  const i = argv.indexOf(name);
  return i >= 0 ? argv[i + 1] : undefined;
};
const WRITE = argv.includes("--write");
const DECLARE = argv.includes("--declare");

function parseBaseline(text) {
  const out = { commit: null, tree: null, sealedAt: null, entries: new Map() };
  for (const raw of text.split("\n")) {
    const line = raw.replace(/\r$/, "");
    const t = line.trim();
    if (!t) continue;
    if (t.startsWith("#")) {
      const c = t.match(HEADER_COMMIT);
      if (c) out.commit = c[1];
      const tr = t.match(HEADER_TREE);
      if (tr) out.tree = tr[1];
      const d = t.match(/^#\s*sealed_at:\s*(\S+)\s*$/);
      if (d) out.sealedAt = d[1];
      continue;
    }
    const m = t.match(/^([0-9a-f]{64})\s{2}(\S.*)$/);
    if (!m)
      return { error: `baseline line is not "<sha256>  <path>": ${t}` };
    out.entries.set(m[2], m[1]);
  }
  return out;
}

function parseDeclared(text) {
  const declared = new Map();
  for (const raw of text.split("\n")) {
    const line = raw.replace(/\r$/, "");
    if (!line.trim() || line.trim().startsWith("#")) continue;
    const m = line.match(/^(\S.*?)\t+(.+)$/);
    if (!m)
      return { error: `declared-new line is not "<path><TAB><reason>": ${line}` };
    const reason = m[2].trim();
    if (reason.length < 10)
      return {
        error: `declared-new entry for ${m[1]} has no reason. A new migration is declared with why it is new, not just that it is.`,
      };
    if (declared.has(m[1]))
      return { error: `${m[1]} is declared twice in ${DECLARED}` };
    declared.set(m[1], reason);
  }
  return { declared };
}

// Paths are compared as repository-relative, because that is what the baseline
// holds and what git reports. A gate run from a subdirectory still compares the
// same strings.
function repoDirOf(repo) {
  const abs = resolve(DIR);
  const rel = relative(repo.root, abs);
  if (!rel || rel.startsWith("..") || rel.split(sep)[0] === "..")
    return {
      error: `${DIR} is not inside the repository at ${repo.root}; the sealed tree cannot be compared with it`,
    };
  return { rel: rel.split(sep).join("/") };
}

function check() {
  const violations = []; // a violation was proven
  const cannot = []; // a check could not run
  const warns = [];
  const notes = [];
  const annotations = []; // run-page annotations, printed as such and never as findings
  // The code is computed from the buckets AFTER any override, so an early return
  // that supplies its own reason cannot report clean: that is exactly the bug a
  // selftest that checks the exit code catches and one that checks a phrase does not.
  const done = (extra = {}) => {
    const v = extra.violations ?? violations;
    const c = extra.cannot ?? cannot;
    return {
      ...extra,
      violations: v,
      cannot: c,
      warns,
      notes,
      annotations,
      code: v.length
        ? EXIT.violation
        : c.length
          ? EXIT.cannotCheck
          : EXIT.clean,
    };
  };

  const baseText = readText(BASELINE);
  if (!baseText.ok)
    return done({
      cannot: [
        `cannot read the baseline: ${baseText.error}. A gate without its baseline cannot pass.`,
      ],
    });
  const parsed = parseBaseline(baseText.text);
  if (parsed.error) return done({ cannot: [`${BASELINE}: ${parsed.error}`] });
  const baseline = parsed.entries;
  if (baseline.size === 0)
    return done({
      cannot: [
        `${BASELINE} has no fingerprint lines. An empty baseline makes every file "new" and nothing "edited", so the gate would pass while checking nothing. A gate with nothing to compare against cannot pass.`,
      ],
    });
  if (!parsed.commit)
    return done({
      cannot: [
        `${BASELINE} does not name the commit it was sealed at. A hash list with no source is a list nobody can check: add "# baseline_commit: <sha>" and re-seal with --write.`,
      ],
    });

  // ---- the tree being checked ----
  // Read first, decide after: a violation found here is reported even when
  // something else in the same run cannot be read. "Cannot check" never hides a
  // finding, and a finding never hides what could not be checked.
  const inventory = classifySqlEntries(DIR);
  cannot.push(...inventory.cannotCheck);
  for (const name of inventory.dirs)
    violations.push(
      `${join(DIR, name)} is a directory. A migration in a subdirectory is neither applied by the runner nor checked here. Move it into ${DIR}/ or delete it.`,
    );

  const repo = gitRepo();
  const dirRel = repo.ok ? repoDirOf(repo) : { error: repo.error };
  const root = repo.ok && !dirRel.error ? repo.root : null;
  const relOf = (abs) =>
    root ? relative(root, abs).split(sep).join("/") : join(DIR, abs);

  const present = new Map(); // repo-relative path -> sha256
  const unreadable = new Set();
  for (const name of inventory.files) {
    const abs = resolve(DIR, name);
    const rel = root
      ? relative(root, abs).split(sep).join("/")
      : join(DIR, name);
    const text = readText(abs);
    if (!text.ok) {
      unreadable.add(rel);
      cannot.push(
        `cannot read ${rel}: ${text.error}. An unreadable migration is not an unchanged one, and it is not a missing one either.`,
      );
      continue;
    }
    present.set(rel, sha256Text(text.text));
  }
  if (!present.size && !unreadable.size)
    return done({
      cannot: [`no .sql files in ${DIR} - a gate that checked nothing is not a gate`],
    });

  // ---- the seal: the baseline must be a snapshot of the commit it names ----
  let seal = null;
  let sealTree = null;
  let sealed = null;
  if (!repo.ok) cannot.push(repo.error);
  else if (repo.shallow)
    cannot.push(
      "this is a shallow clone, so the sealed commit and its ancestry cannot be read. Check out with fetch-depth: 0 (actions/checkout) or run git fetch --unshallow.",
    );
  else if (dirRel.error) cannot.push(dirRel.error);
  else {
    const commit = gitCommit(parsed.commit);
    if (!commit.ok)
      cannot.push(
        `the baseline is sealed at ${parsed.commit}, which is not a commit in this repository. Fetch the commit (fetch-depth: 0) or re-seal with --write --seal-at <commit>.`,
      );
    else {
      seal = commit.sha;
      const tree = gitTree(seal);
      if (!tree.ok) cannot.push(tree.error);
      else {
        sealTree = tree.tree;
        if (
          parsed.tree &&
          parsed.tree !== sealTree &&
          !sealTree.startsWith(parsed.tree)
        )
          violations.push(
            `the baseline names tree ${parsed.tree} but commit ${seal.slice(0, 12)} has tree ${sealTree}. A tree that is written and not compared is a claim; this one does not hold.`,
          );
        const head = gitCommit("HEAD");
        if (!head.ok) cannot.push(`cannot resolve HEAD: ${head.error}`);
        else {
          const ancestry = gitIsAncestor(seal, head.sha);
          if (!ancestry.ok) cannot.push(ancestry.error);
          else if (!ancestry.ancestor)
            violations.push(
              `the baseline is sealed at ${seal.slice(0, 12)}, which is not in the history of HEAD (${head.sha.slice(0, 12)}). A baseline sealed somewhere else describes a tree this run is not checking.`,
            );
        }
        const atSeal = gitTreeSqlHashes(seal, dirRel.rel);
        if (!atSeal.ok)
          cannot.push(`cannot read the migrations at the sealed commit: ${atSeal.error}`);
        else {
          sealed = atSeal.entries;
          for (const [p, h] of baseline) {
            const at = sealed.get(p);
            if (at === undefined)
              violations.push(
                `the baseline records ${p}, which does not exist at the sealed commit ${seal.slice(0, 12)}. A record the source does not have is a line nothing checks.`,
              );
            else if (at !== h)
              violations.push(
                `the baseline records ${p} as ${h.slice(0, 12)}, but at the sealed commit ${seal.slice(0, 12)} it is ${at.slice(0, 12)}. The baseline is not a snapshot of the commit it names.`,
              );
          }
          for (const [p] of sealed)
            if (!baseline.has(p))
              violations.push(
                `the sealed commit ${seal.slice(0, 12)} has ${p}, which the baseline does not record. A snapshot that omits a file it claims to cover is not a snapshot.`,
              );
        }
      }
    }
  }

  // ---- the tree against the baseline ----
  const edited = [];
  const missing = [];
  for (const [p, h] of baseline) {
    if (unreadable.has(p)) continue; // cannot check, not gone
    if (!present.has(p)) missing.push(p);
    else if (present.get(p) !== h) edited.push([p, h, present.get(p)]);
  }
  const added = [...present.keys()].filter((p) => !baseline.has(p));

  // ---- the declared list: only the inventory needs it ----
  let declared = null;
  const declaredText = readText(DECLARED);
  if (declaredText.ok) {
    const d = parseDeclared(declaredText.text);
    if (d.error) cannot.push(d.error);
    else declared = d.declared;
  } else if (declaredText.error.includes("ENOENT")) declared = new Map();
  else cannot.push(`cannot read ${DECLARED}: ${declaredText.error}`);

  if (declared) {
    const undeclared = added.filter((p) => !declared.has(p));
    const declaredMissing = [...declared.keys()].filter((p) => !present.has(p));
    const declaredApplied = [...declared.keys()].filter((p) => baseline.has(p));
    if (undeclared.length || declaredMissing.length || declaredApplied.length) {
      violations.push(
        `the inventory does not add up: ${present.size} .sql in ${DIR}, ${baseline.size} applied, ${declared.size} declared new.`,
      );
      for (const p of undeclared)
        violations.push(
          `undeclared  ${p}\n    not in the baseline and not in ${DECLARED}. Declare it with a reason (node scripts/db/check-migration-immutability.mjs --declare ${p} --reason "..."), or re-seal with --write once it is on main.`,
        );
      for (const p of declaredMissing)
        violations.push(
          `declared but not in the tree  ${p}\n    a declaration for a file that does not exist is a line nothing checks.`,
        );
      for (const p of declaredApplied)
        violations.push(
          `declared and already in the baseline  ${p}\n    remove the declaration: the baseline already covers it.`,
        );
    }
    if (present.size !== baseline.size + declared.size)
      violations.push(
        `the inventory equation does not hold: ${present.size} .sql in ${DIR} != ${baseline.size} applied + ${declared.size} declared new. Every file must be counted exactly once.`,
      );
    notes.push(`declared new migrations: ${declared.size}`);
    notes.push(
      `inventory: ${present.size} .sql = ${baseline.size} applied + ${declared.size} declared new${inventory.cannotCheck.length ? ` · ${inventory.cannotCheck.length} entr(y/ies) in ${DIR} could not be counted` : ""}`,
    );
  }

  for (const [p, was, now] of edited) {
    violations.push(
      `applied migration was edited: ${p}\n    baseline sha256 ${was}\n    now      sha256 ${now}`,
    );
    annotations.push({
      level: "error",
      title: "Applied migration edited",
      message: `${p} is already applied on the published database. Put the change in a NEW migration.`,
    });
  }
  for (const p of missing) {
    violations.push(`applied migration is gone (deleted or renamed): ${p}`);
    annotations.push({
      level: "error",
      title: "Applied migration removed",
      message: `${p} is in the baseline but not in ${DIR}. Renaming an applied migration re-runs it on every database that did not record the new name.`,
    });
  }

  const versionOf = (p) => (p.split("/").pop().match(VERSION) ?? [])[1] ?? "";
  const newestBaseline = [...baseline.keys()]
    .map(versionOf)
    .filter(Boolean)
    .sort()
    .at(-1) ?? "";
  for (const p of added) {
    const v = versionOf(p);
    if (v && v < newestBaseline)
      warns.push(
        `${p} is new but its version ${v} sorts before ${newestBaseline}, which is already applied. A database built from scratch runs it in a different order than one that already applied ${newestBaseline}.`,
      );
  }

  notes.unshift(
    seal
      ? `sealed at ${seal} (tree ${sealTree}), ${sealed ? sealed.size : "?"} migrations at that commit`
      : `sealed at ${parsed.commit} (the commit could not be read in this run)`,
  );
  notes.splice(1, 0, `applied migrations: ${baseline.size} in the baseline · ${present.size} .sql in ${DIR}`);
  for (const p of added) notes.push(`  new: ${p}`);

  return done({
    counts: { baseline: baseline.size, present: present.size },
    seal,
    sealTree,
  });
}

function print(result) {
  for (const w of result.warns)
    annotate("warning", "New migration is back-dated", w);
  for (const a of result.annotations ?? []) annotate(a.level, a.title, a.message);
  if (result.code === EXIT.violation) {
    console.error(
      "\nAn applied migration is the record of what a database already did. Editing it makes the same file",
    );
    console.error(
      "mean two things, decided by when the database was built, and no migration applies the difference.",
    );
    console.error(
      "Write a new migration instead: a new 14-digit version that alters the final state, idempotent so it",
    );
    console.error("runs on a database that has the old file and on a clean build.");
  }
  if (result.code === EXIT.clean)
    console.log("OK: every applied migration is unchanged");
}

// --write: re-seal the whole file from a commit. Reads git objects only.
function write() {
  const wanted = opt("--seal-at") ?? "origin/main";
  const repo = gitRepo();
  if (!repo.ok) {
    console.error(`FAIL: ${repo.error}`);
    process.exit(EXIT.cannotCheck);
  }
  if (repo.shallow) {
    console.error(
      "FAIL: this is a shallow clone, so the commit to seal at cannot be read. Use fetch-depth: 0 or git fetch --unshallow.",
    );
    process.exit(EXIT.cannotCheck);
  }
  const dirRel = repoDirOf(repo);
  if (dirRel.error) {
    console.error(`FAIL: ${dirRel.error}`);
    process.exit(EXIT.cannotCheck);
  }
  const seal = gitCommit(wanted);
  if (!seal.ok) {
    console.error(
      `FAIL: ${wanted} is not a commit in this repository. Fetch it, or pass --seal-at <commit>.`,
    );
    process.exit(EXIT.cannotCheck);
  }
  const head = gitCommit("HEAD");
  if (!head.ok) {
    console.error(`FAIL: cannot resolve HEAD: ${head.error}`);
    process.exit(EXIT.cannotCheck);
  }
  const ancestry = gitIsAncestor(seal.sha, head.sha);
  if (!ancestry.ok) {
    console.error(`FAIL: ${ancestry.error}`);
    process.exit(EXIT.cannotCheck);
  }
  if (!ancestry.ancestor) {
    console.error(
      `FAIL: ${wanted} (${seal.sha}) is not in the history of HEAD (${head.sha}). Sealing at a commit this tree does not contain would record a tree nobody checked.`,
    );
    process.exit(EXIT.cannotCheck);
  }
  const tree = gitTree(seal.sha);
  if (!tree.ok) {
    console.error(`FAIL: ${tree.error}`);
    process.exit(EXIT.cannotCheck);
  }
  const sealed = gitTreeSqlHashes(seal.sha, dirRel.rel);
  if (!sealed.ok) {
    console.error(`FAIL: cannot read the migrations at ${seal.sha}: ${sealed.error}`);
    process.exit(EXIT.cannotCheck);
  }
  const lines = [
    "# migrations-immutability-baseline.txt",
    "# A snapshot of one commit's supabase/migrations, sealed by --write.",
    `# baseline_commit: ${seal.sha}`,
    `# baseline_tree: ${tree.tree}`,
    `# sealed_at: ${new Date().toISOString().slice(0, 10)}`,
    "# <sha256>  <path> for every .sql at that commit. Do not edit a line by hand:",
    "# re-seal with --write --seal-at <commit> instead, so the header and the lines",
    "# always describe the same tree.",
  ];
  for (const p of [...sealed.entries.keys()].sort())
    lines.push(`${sealed.entries.get(p)}  ${p}`);
  try {
    writeFileSync(BASELINE, lines.join("\n") + "\n");
  } catch (e) {
    console.error(
      `FAIL: cannot write ${BASELINE}: ${e.message}. The seal was computed and not recorded; this exits 2 (cannot check), not 1.`,
    );
    process.exit(EXIT.cannotCheck);
  }
  console.log(
    `sealed ${BASELINE} at ${seal.sha} (tree ${tree.tree}): ${sealed.entries.size} migrations`,
  );

  const declaredText = readText(DECLARED);
  if (declaredText.ok) {
    const d = parseDeclared(declaredText.text);
    if (!d.error) {
      const stale = [...d.declared.keys()].filter((p) => sealed.entries.has(p));
      if (stale.length) {
        console.log(
          `\n${stale.length} declaration(s) are now stale (the file is in the baseline). Remove these lines from ${DECLARED}:`,
        );
        for (const p of stale) console.log(`  ${p}`);
      }
    }
  }
  const presentNow = classifySqlEntries(DIR);
  for (const m of presentNow.cannotCheck) console.error(`NOTE: ${m}`);
  if (!presentNow.cannotCheck.length) {
    const diff = presentNow.files
      .map((d) => relative(repo.root, resolve(DIR, d)).split(sep).join("/"))
      .filter((p) => !sealed.entries.has(p));
    if (diff.length)
      console.log(
        `\n${diff.length} .sql in the working tree are not at the sealed commit; they stay new and must be declared:\n  ${diff.join("\n  ")}`,
      );
  }
  process.exit(EXIT.clean);
}

// --declare: append one line, mechanically, with its reason.
function declare() {
  const path = opt("--declare");
  const reason = (opt("--reason") ?? "").trim();
  if (!path) {
    console.error("FAIL: --declare needs a path");
    process.exit(EXIT.cannotCheck);
  }
  if (reason.length < 10) {
    console.error(
      "FAIL: --reason is required and must say why the file is new (at least 10 characters). A declaration without a reason is a line nobody can review.",
    );
    process.exit(EXIT.cannotCheck);
  }
  const text = readText(path);
  if (!text.ok) {
    console.error(`FAIL: ${path} does not exist: ${text.error}`);
    process.exit(EXIT.cannotCheck);
  }
  const base = readText(BASELINE);
  if (!base.ok) {
    console.error(`FAIL: cannot read the baseline: ${base.error}`);
    process.exit(EXIT.cannotCheck);
  }
  const parsed = parseBaseline(base.text);
  if (parsed.error) {
    console.error(`FAIL: ${parsed.error}`);
    process.exit(EXIT.cannotCheck);
  }
  if (parsed.entries.has(path)) {
    console.error(
      `FAIL: ${path} is already in the baseline. A declaration is for a file the baseline does not cover.`,
    );
    process.exit(EXIT.cannotCheck);
  }
  const declaredText = readText(DECLARED);
  const existing = declaredText.ok ? parseDeclared(declaredText.text) : { declared: new Map() };
  if (existing.error) {
    console.error(`FAIL: ${existing.error}`);
    process.exit(EXIT.cannotCheck);
  }
  if (existing.declared.has(path)) {
    console.error(`FAIL: ${path} is already declared in ${DECLARED}`);
    process.exit(EXIT.cannotCheck);
  }
  const body = declaredText.ok ? declaredText.text.replace(/\r$/, "") : "";
  const trimmed = body.endsWith("\n") || !body ? body : body + "\n";
  try {
    appendFileSync(
      DECLARED,
      `${trimmed.endsWith("\n") ? "" : "\n"}${path}\t${reason}\n`,
    );
  } catch (e) {
    console.error(
      `FAIL: cannot write ${DECLARED}: ${e.message}. The declaration was not recorded; this exits 2 (cannot check), not 1.`,
    );
    process.exit(EXIT.cannotCheck);
  }
  console.log(`declared ${path} in ${DECLARED}`);
  process.exit(EXIT.clean);
}

// Every failure the gate can print, as a kind. A case names the kinds it must
// produce, and the test asserts the SET is exactly that: an exit code plus one
// phrase is not proof that the phrase caused the exit - two rules can exit 1, and
// a case that trips the wrong one still reads PASS.
const KINDS = {
  edited: /applied migration was edited/,
  removed: /applied migration is gone/,
  undeclared: /undeclared  /,
  "declared-missing": /declared but not in the tree/,
  "declared-applied": /declared and already in the baseline/,
  inventory: /the inventory does not add up/,
  equation: /the inventory equation does not hold/,
  "seal-absent": /does not exist at the sealed commit/,
  "seal-hash": /is not a snapshot of the commit it names/,
  "seal-omits": /which the baseline does not record/,
  "no-commit": /does not name the commit it was sealed at/,
  "empty-baseline": /has no fingerprint lines/,
  "no-such-commit": /which is not a commit in this repository/,
  "not-a-repo": /not a git repository/,
  shallow: /shallow clone/,
  "unreadable-declared": /cannot read .*declared/,
  "unreadable-baseline": /cannot read the baseline/,
  "unreadable-file": /cannot read .*\.sql/,
  "baseline-tree": /the baseline names tree .* this one does not hold/,
  unclassifiable: /cannot be stat'ed/,
  "summary-unwritable": /cannot append to GITHUB_STEP_SUMMARY/,
};
const kindsOf = (text) =>
  Object.entries(KINDS)
    .filter(([, re]) => re.test(text))
    .map(([k]) => k)
    .sort();

function selftest() {
  const root = mkdtempSync(join(tmpdir(), "migimm-"));
  const script = fileURLToPath(import.meta.url);
  const cases = [];
  const add = (name, want, wantKinds, mutate, extra = {}) =>
    cases.push({ name, want, wantKinds: [...wantKinds].sort(), mutate, ...extra });

  const makeRepo = () => {
    const dir = mkdtempSync(join(root, "r-"));
    const mig = join(dir, "supabase/migrations");
    mkdirSync(mig, { recursive: true });
    const g = (...args) => spawnSync("git", args, { cwd: dir, encoding: "utf8" });
    g("init", "-q");
    g("config", "user.email", "selftest@example.invalid");
    g("config", "user.name", "selftest");
    const a = join(mig, "20260101000000_a.sql");
    writeFileSync(a, "create table a();\n");
    const b = join(mig, "20260102000000_b.sql");
    writeFileSync(b, "create table b();\n");
    g("add", "-A");
    g("commit", "-qm", "seal");
    const seal = g("rev-parse", "HEAD").stdout.trim();
    const tree = g("rev-parse", "HEAD^{tree}").stdout.trim();
    const aSha = sha256Text(readText(a).text);
    const bSha = sha256Text(readText(b).text);
    const baselinePath = join(dir, "baseline.txt");
    const declaredPath = join(dir, "declared.txt");
    const writeBaseline = (entries, header = true) =>
      writeFileSync(
        baselinePath,
        (header ? `# baseline_commit: ${seal}\n# baseline_tree: ${tree}\n` : "") +
          entries.map(([h, p]) => `${h}  ${p}`).join("\n") +
          "\n",
      );
    writeBaseline([
      [aSha, "supabase/migrations/20260101000000_a.sql"],
      [bSha, "supabase/migrations/20260102000000_b.sql"],
    ]);
    writeFileSync(declaredPath, "# nothing declared\n");
    return { dir, mig, g, seal, tree, a, b, aSha, bSha, baselinePath, declaredPath, writeBaseline };
  };

  const run = (cwd, args = [], extraEnv = {}) => {
    const env = { ...extraEnv };
    // "unwritable" means a path that exists and is not a file: the append fails
    if (env.GITHUB_STEP_SUMMARY === "unwritable") env.GITHUB_STEP_SUMMARY = cwd;
    const r = spawnSync(process.execPath, [script, ...args], {
      cwd,
      encoding: "utf8",
      env: {
        ...process.env,
        ...SELFTEST_ENV,
        MIGRATIONS_DIR: "supabase/migrations",
        MIGRATIONS_BASELINE: join(cwd, "baseline.txt"),
        MIGRATIONS_DECLARED: join(cwd, "declared.txt"),
        GITHUB_STEP_SUMMARY: "",
        ...env,
      },
    });
    return { code: r.status, out: (r.stdout ?? "").trimEnd(), err: (r.stderr ?? "").trimEnd() };
  };

  add("a clean tree passes", 0, [], () => {});
  add("an applied migration edited in the tree is rejected", 1, ["edited"], (fx) => {
    writeFileSync(fx.a, "create table a();\n-- edited\n");
  });
  add("an applied migration deleted is rejected", 1, ["removed", "equation"], (fx) => {
    rmSync(fx.a);
  });
  add("a new migration, declared with a reason, passes", 0, [], (fx) => {
    writeFileSync(join(fx.mig, "20260103000000_c.sql"), "create table c();\n");
    appendFileSync(
      fx.declaredPath,
      "supabase/migrations/20260103000000_c.sql\tnew table c, reviewed in this pull request\n",
    );
  });
  add("a new migration that is not declared is rejected", 1, ["inventory", "undeclared", "equation"], (fx) => {
    writeFileSync(join(fx.mig, "20260103000000_c.sql"), "create table c();\n");
  });
  add("an empty baseline cannot be checked", 2, ["empty-baseline"], (fx) => {
    fx.writeBaseline([], false);
  });
  add("a baseline with no declared commit cannot be checked", 2, ["no-commit"], (fx) => {
    fx.writeBaseline(
      [
        [fx.aSha, "supabase/migrations/20260101000000_a.sql"],
        [fx.bSha, "supabase/migrations/20260102000000_b.sql"],
      ],
      false,
    );
  });
  add("a sealed commit that is not in this repository cannot be checked", 2, ["no-such-commit"], (fx) => {
    writeFileSync(fx.baselinePath, readText(fx.baselinePath).text.replace(fx.seal, "0".repeat(40)));
  });
  add("a baseline hash rewritten to match an edited file is rejected", 1, ["seal-hash"], (fx) => {
    writeFileSync(fx.a, "create table a();\n-- edited\n");
    fx.writeBaseline([
      [sha256Text(readText(fx.a).text), "supabase/migrations/20260101000000_a.sql"],
      [fx.bSha, "supabase/migrations/20260102000000_b.sql"],
    ]);
  });
  add("a baseline line the sealed commit does not have is rejected", 1, ["seal-absent", "edited"], (fx) => {
    fx.writeBaseline([
      [fx.aSha, "supabase/migrations/20260101000000_a.sql"],
      [fx.bSha, "supabase/migrations/20260102000000_b.sql"],
      ["b".repeat(64), "supabase/migrations/20250101000000_gone.sql"],
    ]);
    writeFileSync(join(fx.mig, "20250101000000_gone.sql"), "create table gone();\n");
  });
  add("a sealed migration the baseline omits is rejected", 1, ["seal-omits", "undeclared", "inventory", "equation"], (fx) => {
    const c = join(fx.mig, "20260103000000_c.sql");
    writeFileSync(c, "create table c();\n");
    fx.g("add", "-A");
    fx.g("commit", "-qm", "third migration");
    const seal2 = fx.g("rev-parse", "HEAD").stdout.trim();
    const tree2 = fx.g("rev-parse", "HEAD^{tree}").stdout.trim();
    writeFileSync(
      fx.baselinePath,
      `# baseline_commit: ${seal2}\n# baseline_tree: ${tree2}\n${fx.aSha}  supabase/migrations/20260101000000_a.sql\n${fx.bSha}  supabase/migrations/20260102000000_b.sql\n`,
    );
  });
  add("a declaration for a file that is not in the tree is rejected", 1, ["inventory", "declared-missing", "equation"], (fx) => {
    appendFileSync(fx.declaredPath, "supabase/migrations/20260103000000_c.sql\tdeclared but never added\n");
  });
  add("a declaration for a file already in the baseline is rejected", 1, ["inventory", "declared-applied", "equation"], (fx) => {
    appendFileSync(fx.declaredPath, "supabase/migrations/20260101000000_a.sql\talready applied\n");
  });
  add("outside a git repository it cannot check", 2, ["not-a-repo"], (fx) => {
    rmSync(join(fx.dir, ".git"), { recursive: true, force: true });
  });
  add("a shallow clone cannot check", 2, ["shallow"], (fx) => {
    const clone = mkdtempSync(join(root, "shallow-"));
    spawnSync("git", ["clone", "-q", "--depth", "1", `file://${fx.dir}`, clone], { encoding: "utf8" });
    writeFileSync(join(clone, "baseline.txt"), readText(fx.baselinePath).text);
    writeFileSync(join(clone, "declared.txt"), "# nothing declared\n");
    fx.cwd = clone;
  });
  // ---- the priority rule: a violation that was proven is not hidden by a check
  // that could not run, and a check that could not run is not hidden by a violation
  add("an edited migration in a shallow clone is still a violation (1, not 2)", 1, ["edited", "shallow"], (fx) => {
    writeFileSync(fx.a, "create table a();\n-- edited\n");
    const clone = mkdtempSync(join(root, "shallow-"));
    spawnSync("git", ["clone", "-q", "--depth", "1", `file://${fx.dir}`, clone], { encoding: "utf8" });
    writeFileSync(join(clone, "supabase/migrations/20260101000000_a.sql"), "create table a();\n-- edited\n");
    writeFileSync(join(clone, "baseline.txt"), readText(fx.baselinePath).text);
    writeFileSync(join(clone, "declared.txt"), "# nothing declared\n");
    fx.cwd = clone;
  });
  add("an edited migration with an unreadable declared list is still a violation", 1, ["edited", "unreadable-declared"], (fx) => {
    writeFileSync(fx.a, "create table a();\n-- edited\n");
    spawnSync("chmod", ["000", fx.declaredPath], { encoding: "utf8" });
  });
  add("an entry that cannot be stat'ed cannot be checked", 2, ["unclassifiable"], (fx) => {
    symlinkSync(join(fx.mig, "gone.sql"), join(fx.mig, "20260103000000_dangling.sql"));
  });
  add("a violation is not hidden by an entry that cannot be stat'ed (1, not 2)", 1, ["edited", "unclassifiable"], (fx) => {
    writeFileSync(fx.a, "create table a();\n-- edited\n");
    symlinkSync(join(fx.mig, "gone.sql"), join(fx.mig, "20260103000000_dangling.sql"));
  });
  // ---- the baseline_tree column: a tree that is written and not compared is a claim
  add("a baseline_tree that does not hold is rejected", 1, ["baseline-tree"], (fx) => {
    writeFileSync(
      fx.baselinePath,
      `# baseline_commit: ${fx.seal}\n# baseline_tree: ${"e".repeat(40)}\n` +
        `${fx.aSha}  supabase/migrations/20260101000000_a.sql\n` +
        `${fx.bSha}  supabase/migrations/20260102000000_b.sql\n`,
    );
  });
  // ---- the summary write: a record that cannot be written is not a clean run
  add("an unwritable summary turns a clean verdict into 2", 2, ["summary-unwritable"], () => {}, {
    env: { GITHUB_STEP_SUMMARY: "unwritable" },
  });
  add("an unwritable summary does not hide a violation", 1, ["edited", "summary-unwritable"], (fx) => {
    writeFileSync(fx.a, "create table a();\n-- edited\n");
  }, { env: { GITHUB_STEP_SUMMARY: "unwritable" } });

  let failed = 0;
  const report = (label, want, wantKinds, got) => {
    const both = `${got.out}\n${got.err}`;
    const matched = kindsOf(both);
    const codeOk = got.code === want;
    const kindsOk = JSON.stringify(matched) === JSON.stringify(wantKinds);
    if (!codeOk || !kindsOk) failed += 1;
    const word = (n) => (n === 0 ? "clean" : n === 1 ? "violation" : "cannot check");
    console.log(
      `CASE ${label} — expected exit ${want} (${word(want)}) with ${JSON.stringify(wantKinds)}, got ${got.code} with ${JSON.stringify(matched)}`,
    );
    console.log(`  stdout:`);
    for (const line of (got.out || "(nothing)").split("\n")) console.log(`    ${line}`);
    console.log(`  stderr:`);
    for (const line of (got.err || "(nothing)").split("\n")) console.log(`    ${line}`);
    console.log(`  ${codeOk && kindsOk ? "PASS" : "FAIL"}`);
  };

  for (const [i, c] of cases.entries()) {
    const fx = makeRepo();
    if (c.mutate) c.mutate(fx);
    report(`${i + 1}  ${c.name}`, c.want, c.wantKinds, run(fx.cwd ?? fx.dir, [], c.env ?? {}));
    rmSync(fx.dir, { recursive: true, force: true });
    if (fx.cwd) rmSync(fx.cwd, { recursive: true, force: true });
  }

  // ---- the generation cycle: generate, accept, modify, reject, regenerate ----
  // Two files agreeing on the column layout proves they were written together. It
  // does not prove the loop works. This runs the loop.
  {
    const fx = makeRepo();
    writeFileSync(fx.baselinePath, ""); // --write must build it from git, not read it
    const steps = [];
    const step = (label, args, want, wantKinds) =>
      steps.push({ label, got: run(fx.dir, args), want, wantKinds });

    step(`${cases.length + 1}  --write generates the baseline from the commit`, ["--write", "--seal-at", fx.seal], 0, []);
    step(`${cases.length + 2}  the gate accepts what --write generated`, [], 0, []);
    const generated = readText(fx.baselinePath).text;
    writeFileSync(
      fx.baselinePath,
      generated.replace(/^([0-9a-f]{64})/m, (h) => (h[0] === "a" ? "b" : "a") + h.slice(1)),
    );
    step(`${cases.length + 3}  a hand-edited hash in the generated file is rejected`, [], 1, ["edited", "seal-hash"]);
    step(`${cases.length + 4}  --write puts the file back, and the gate accepts it again`, ["--write", "--seal-at", fx.seal], 0, []);
    step(`${cases.length + 5}  the gate accepts the regenerated baseline`, [], 0, []);

    // a commit that is not in this history cannot be sealed at
    fx.g("checkout", "-q", "-b", "side");
    writeFileSync(join(fx.mig, "20260109000000_side.sql"), "create table side();\n");
    fx.g("add", "-A");
    fx.g("commit", "-qm", "side");
    const side = fx.g("rev-parse", "HEAD").stdout.trim();
    fx.g("checkout", "-q", "-");
    step(`${cases.length + 6}  --write refuses a commit that is not in this history`, ["--write", "--seal-at", side], 2, []);

    for (const s of steps) report(s.label, s.want, s.wantKinds, s.got);
    rmSync(fx.dir, { recursive: true, force: true });
  }

  rmSync(root, { recursive: true, force: true });
  selftestResult({ name: GATE, cases: cases.length, steps: 6, failed });
}
if (argv.includes("--selftest")) selftest();
if (DECLARE) declare();
if (WRITE) write();

const result = check();
print(result);
verdict({
  name: GATE,
  title: "Migration immutability",
  facts: result.notes,
  note: result.warns,
  violation: result.violations,
  cannotCheck: result.cannot,
});
