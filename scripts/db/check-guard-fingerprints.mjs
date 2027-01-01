#!/usr/bin/env node
// Gate: a guard fingerprint must be reproducible from the declared baseline.
//
// A "guard fingerprint" is md5(prosrc) + length of a function body, recorded so a
// check can say "the database has the body we expect". It is only worth anything
// if the body it was read from is the body the declared baseline produces. Read it
// from a database that still carries the leftovers of an experiment, and the guard
// goes green on the wrong database — which is worse than no guard, because people
// stop looking.
//
// This happened three times in two days (reported 2026-12-31):
//   H09    a baseline that was never declared
//   #89    a guard of 5,219 characters taken from branch `b5`, against 3,314 on main
//   #90    a provision_tenant_core guard accepting eece775e from `b5` against
//          04d6b1d8 from a clean build
// The shape is the same in all three: the fingerprint came from a database that
// was not a clean build of the declared baseline, so it accepts something that
// build does not produce.
//
// The rule, enforced here:
//   1. every fingerprint in the registry is RECOMPUTED from the migration that
//      produced it, and must match md5 and length exactly;
//   2. that migration must still be the version recorded in
//      scripts/db/migrations-immutability-baseline.txt — a fingerprint whose
//      migration was edited is provenance with nothing behind it;
//   3. an entry marked `guard` (a fingerprint something accepts or rejects on)
//      must also name a clean build of the declared baseline commit:
//      `db-gates/build-from-scratch@<run id>`;
//   4. one object, one fingerprint: two different hashes for the same function
//      means one of them came from somewhere else;
//   5. the registry's `# baseline_commit:` is COMPARED, not just declared: the
//      commit must exist in this repository, and every entry's migration_sha256
//      must be the sha256 of that migration AT that commit. The header names the
//      tree the fingerprints were read from, and git is asked whether it does;
//   6. a `guard` entry names the commit its clean build ran on AND that commit's
//      tree (`head_tree`). The tree is checked against `git rev-parse <sha>^{tree}`,
//      and the migration at that commit must still be the body the fingerprint was
//      computed from. A commit that is written and never compared is a claim.
//
// What 5 and 6 still do NOT prove: that the GitHub run id in `built_from` ran on
// that commit. That needs a read from GitHub, and this gate does no network. The
// run id stays a pointer to the evidence; the commit and the tree are now checked
// against the object database, so the body behind a fingerprint is a body that a
// real tree in this repository carries.
//
// --write can only record a fingerprint THIS TOOL computed from the baseline
// file. There is no way to paste in a hash read from a database, which is how the
// three breaks above got in. It refuses to change an existing entry: a new body
// is a new migration, and a new migration means a new entry next to it.
//
// usage:
//   node scripts/db/check-guard-fingerprints.mjs                  # the gate
//   node scripts/db/check-guard-fingerprints.mjs --selftest       # prove it bites
//   node scripts/db/check-guard-fingerprints.mjs --write \
//        --object public.get_current_tenant \
//        --migration supabase/migrations/20261209193000_repo_sync_live_functions_six.sql \
//        [--status guard --built-from db-gates/build-from-scratch@52927797366 \
//         --head-sha <40 hex>]
//
// --head-tree is computed from --head-sha; nobody types it.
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
  gitRepo,
  gitCommit,
  gitTree,
  gitIsAncestor,
  gitBlobSha256,
  listDir,
  sha256File,
} from "./gate-contract.mjs";
import {
  readFileSync,
  writeFileSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  rmSync,
  symlinkSync,
} from "node:fs";
import { createHash } from "node:crypto";
import { join, dirname } from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { tmpdir } from "node:os";
import { sha256Text } from "./gate-contract.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const GATE = "guard-fingerprints";
const REGISTRY =
  process.env.GUARD_FINGERPRINTS ?? join(HERE, "guard-fingerprints.txt");
const BASELINE =
  process.env.MIGRATIONS_BASELINE ??
  join(HERE, "migrations-immutability-baseline.txt");
const DIR = process.env.MIGRATIONS_DIR ?? "supabase/migrations";
const CLEAN_BUILD = /^db-gates\/build-from-scratch@\d+$/;
// The read time is the instant the fingerprints were read in the run that produced
// them, or the word "unrecorded". A date this tool writes from its own clock next
// to a run id it was handed is two claims that can disagree, and did: measured
// 2027-01-01, the registry's read date preceded the run it names.
const ISO_READ_AT = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?Z$/;
const UNRECORDED = "unrecorded";

// the body Postgres stores as prosrc: the text between the dollar-quote tags of
// the last definition of the function in the file
// The key of a registry entry is the full signature, not the bare name: two overloads
// of one name are two different functions, and a name-keyed registry lets one hide the
// other while the gate reports the object as guarded.
const normArgs = (t) => t.replace(/\s+/g, " ").trim().toLowerCase();
const sigOf = (object) => {
  const m = object.match(/^\s*([\w.]+)\s*(?:\(((?:[^()]|\([^()]*\))*)\))?\s*$/);
  if (!m) return null;
  return { name: m[1].split(".").pop(), args: normArgs(m[2] ?? "") };
};

function bodyOf(sql, object) {
  const sig = sigOf(object);
  if (!sig) return null;
  const name = sig.name;
  const re = new RegExp(
    `CREATE\\s+(?:OR\\s+REPLACE\\s+)?FUNCTION\\s+(?:[\\w]+\\.)?${name}\\s*\\(((?:[^()]|\\([^()]*\\))*)\\)`,
    "gi",
  );
  let found = null;
  let m;
  while ((m = re.exec(sql))) {
    if (normArgs(m[1]) !== sig.args) continue; // a different overload, not this one
    const rest = sql.slice(m.index + m[0].length);
    const a = rest.match(/\bAS\s+(\$[A-Za-z_0-9]*\$)/i);
    if (!a) continue;
    const tag = a[1];
    const start = m.index + m[0].length + a.index + a[0].length;
    const end = sql.indexOf(tag, start);
    if (end < 0) continue;
    found = sql.slice(start, end);
  }
  if (found === null) return null;
  return {
    md5: createHash("md5").update(found, "utf8").digest("hex"),
    length: found.length,
  };
}

// the body the declared baseline actually ends up with: the last migration in
// version order that defines the object. An entry pointing at an earlier one
// describes a body the baseline no longer produces - green, and out of date.
function lastDefinitions(objects, migrations) {
  const want = new Map(objects.map((o) => [o.toLowerCase(), o]));
  const last = new Map();
  for (const p of [...migrations].sort()) {
    if (!existsSync(p)) continue;
    const read = readText(p);
    if (!read.ok)
      return { error: `cannot read ${p}: ${read.error}. An unreadable migration is not an absent one; this exits 2 (cannot check).` };
    const sql = read.text;
    if (!/CREATE\s+(OR\s+REPLACE\s+)?FUNCTION/i.test(sql)) continue;
    for (const [key, object] of want) {
      const sig = sigOf(object);
      if (!sig) continue;
      if (
        !new RegExp(`FUNCTION\\s+(?:[\\w]+\\.)?${sig.name}\\s*\\(`, "i").test(sql)
      )
        continue;
      const b = bodyOf(sql, object);
      if (b) last.set(key, { path: p, ...b });
    }
  }
  return { last };
}

function readRegistry(path) {
  if (!existsSync(path))
    return { missing: true, declared: null, entries: [], lines: [] };
  const r = readText(path);
  if (!r.ok) return { error: r.error, declared: null, entries: [], lines: [] };
  const lines = r.text.split("\n");
  let declared = null;
  let declaredTree = null;
  const entries = [];
  for (const line of lines) {
    const t = line.trim();
    if (!t) continue;
    if (t.startsWith("#")) {
      const m = t.match(/^#\s*baseline_commit:\s*(\S+)/);
      if (m) declared = m[1];
      const tr = t.match(/^#\s*baseline_tree:\s*([0-9a-f]{7,40})\s*$/);
      if (tr) declaredTree = tr[1];
      continue;
    }
    const f = line.split("\t");
    entries.push({
      object: f[0] ?? "",
      status: f[1] ?? "",
      md5: f[2] ?? "",
      length: f[3] ?? "",
      migration: f[4] ?? "",
      migrationSha: f[5] ?? "",
      builtFrom: f[6] ?? "",
      readAt: f[7] ?? "",
      headSha: f[8] ?? "",
      headTree: f[9] ?? "",
      raw: line,
    });
  }
  return { declared, declaredTree, entries, lines };
}

// Everything this gate asks git, in one place, so --selftest can answer from a
// fixture and the real run has a single surface to get wrong.
function realProvenance() {
  const repo = gitRepo();
  if (!repo.ok) return { ok: false, error: repo.error };
  if (repo.shallow)
    return {
      ok: false,
      error:
        "this is a shallow clone, so the commits the registry names cannot be read. Check out with fetch-depth: 0 (actions/checkout) or git fetch --unshallow. A gate that cannot read its own reference cannot pass.",
    };
  return {
    ok: true,
    commit: (rev) => gitCommit(rev),
    tree: (rev) => gitTree(rev),
    ancestor: (a, b) => gitIsAncestor(a, b),
    blobs: (commit, paths) => gitBlobSha256(commit, paths),
  };
}

function check({ registryPath, baselinePath, provenance }) {
  const errors = []; // a violation was proven
  const cannot = []; // a check could not run
  const warnings = [];
  const unrecorded = []; // guard entries that do not claim a read time
  const sources = []; // the source of every row, stated per row
  const done = (extra = {}) => {
    const e = extra.errors ?? errors;
    const c = extra.cannot ?? cannot;
    return {
      ...extra,
      errors: e,
      cannot: c,
      warnings,
      code: e.length ? EXIT.violation : c.length ? EXIT.cannotCheck : EXIT.clean,
    };
  };

  const {
    missing: registryMissing,
    declared,
    declaredTree,
    entries,
    error: registryError,
  } = readRegistry(registryPath);
  if (registryMissing)
    return done({
      cannot: [
        `the registry does not exist at ${registryPath}. A registry that is not there has not been read: this is cannot-check, not a violation and not a clean run.`,
      ],
    });
  if (registryError)
    return done({
      cannot: [
        `cannot read the registry ${registryPath}: ${registryError}. A registry this tool cannot read is not a clean registry.`,
      ],
    });
  if (!declared)
    errors.push(
      'the registry has no "# baseline_commit:" line — an undeclared baseline is the H09 break',
    );

  const baseline = new Map();
  const baseText = readText(baselinePath);
  if (!baseText.ok)
    return done({
      cannot: [
        baseText.error.includes("ENOENT")
          ? `no migration baseline at ${baselinePath} - provenance cannot be checked, and a gate that cannot check is not a gate.`
          : `cannot read ${baselinePath}: ${baseText.error}. A baseline this tool cannot read is not a clean baseline.`,
      ],
    });
  for (const line of baseText.text.split("\n")) {
    const m = line.trim().match(/^([0-9a-f]{64})\s{2}(\S.*)$/);
    if (m) baseline.set(m[2], m[1]);
  }
  if (!baseline.size)
    return done({
      cannot: [
        `${baselinePath} has no fingerprint lines; there is nothing to check provenance against.`,
      ],
    });

  // ---- the candidate tree: the last definition of each object is looked for
  // across every .sql that will be merged, not only across the baseline. A new
  // migration in this pull request can redefine a registered object, and a
  // fingerprint that stops at the baseline would keep guarding the old body.
  // The inventory comes from the shared classifier: an entry that cannot be
  // classified is "cannot check" here too, because the last definition of an object
  // may be in the file that was skipped.
  const tree = classifySqlEntries(DIR);
  cannot.push(...tree.cannotCheck);
  const treeFiles = tree.files.map((n) => join(DIR, n));

  // ---- the registry's own baseline_commit, compared and not just declared ----
  const prov = provenance ?? realProvenance();
  if (!prov.ok) cannot.push(prov.error);
  let sealSha = null;
  let sealTree = null;
  if (declared && prov.ok) {
    const seal = prov.commit(declared);
    if (!seal.ok)
      cannot.push(
        `the registry declares baseline_commit ${declared}, which is not a commit in this repository (${seal.error}). Fetch it (fetch-depth: 0) or correct the header.`,
      );
    else {
      sealSha = seal.sha;
      const head = prov.commit("HEAD");
      if (!head.ok) cannot.push(`cannot resolve HEAD: ${head.error}`);
      else {
        const anc = prov.ancestor(sealSha, head.sha);
        if (!anc.ok) cannot.push(anc.error);
        else if (!anc.ancestor)
          errors.push(
            `the registry declares baseline_commit ${sealSha.slice(0, 12)}, which is not in the history of HEAD (${head.sha.slice(0, 12)}). A baseline declared somewhere else is not the baseline this run checks.`,
          );
      }
      const t = prov.tree(sealSha);
      if (!t.ok) cannot.push(t.error);
      else {
        sealTree = t.tree;
        // A tree in the header that is written and never compared is a claim, not
        // a check. If it is declared, it has to hold.
        if (declaredTree && declaredTree !== sealTree && !sealTree.startsWith(declaredTree))
          errors.push(
            `the registry names baseline_tree ${declaredTree}, but baseline_commit ${sealSha.slice(0, 12)} has tree ${sealTree}. The tree in the header does not hold.`,
          );
      }
    }
  }

  const migrations = [...new Set(entries.map((e) => e.migration).filter(Boolean))];
  let atSeal = { ok: true, entries: new Map() };
  if (sealSha && migrations.length) {
    atSeal = prov.blobs(sealSha, migrations);
    if (!atSeal.ok) {
      cannot.push(atSeal.error);
      atSeal = { ok: true, entries: new Map() };
    }
  }
  const headShas = [
    ...new Set(
      entries.filter((e) => /^[0-9a-f]{40}$/.test(e.headSha)).map((e) => e.headSha),
    ),
  ];
  const atHead = new Map();
  for (const h of prov.ok ? headShas : []) {
    const r = prov.blobs(h, migrations);
    if (!r.ok) cannot.push(r.error);
    else atHead.set(h, r.entries);
  }

  const seen = new Map();
  const objects = [...new Set(entries.map((e) => e.object))];
  const lastDefs = lastDefinitions(objects, treeFiles);
  if (lastDefs.error) cannot.push(lastDefs.error);
  const lastDef = lastDefs.last ?? new Map();

  let checked = 0;
  for (const e of entries) {
    const where = `${e.object || "(no object)"} in ${e.migration || "(no migration)"}`;
    // Every row states its own source. The registry is not evidence about itself:
    // the commit, the tree and the migration blob are read out of git, and the run
    // id is named as a pointer that this gate cannot verify without the network.
    sources.push(
      `${where}: source = ${
        e.status === "guard"
          ? `run ${e.builtFrom || "(none)"} (a pointer, not verified offline) · head ${e.headSha || "(none)"} tree ${e.headTree || "(none)"} (verified against git) · read_at ${e.readAt || "(none)"}`
          : `repo text of ${e.migration || "(no migration)"} (fingerprint recomputed)`
      }`,
    );
    if (!e.object || !e.status || !e.md5 || !e.length || !e.migration || !e.migrationSha) {
      errors.push(
        `${where}: entry is missing a column (object, status, md5, length, migration, migration_sha256)`,
      );
      continue;
    }
    if (!["guard", "observed"].includes(e.status))
      errors.push(`${where}: status "${e.status}" is not guard|observed`);
    if (
      e.status === "observed" &&
      e.builtFrom !== "repo" &&
      e.builtFrom !== UNRECORDED
    )
      errors.push(
        `${where}: an observed entry's source is "repo" (the migration text this tool recomputed it from) or "${UNRECORDED}"; it says "${e.builtFrom}". A row with no stated source is a row nobody can check.`,
      );
    if (!/^[0-9a-f]{32}$/.test(e.md5)) errors.push(`${where}: "${e.md5}" is not an md5`);
    if (!/^\d+$/.test(e.length)) errors.push(`${where}: length "${e.length}" is not a number`);

    const was = seen.get(e.object);
    if (was && was !== e.md5)
      errors.push(
        `${where}: ${e.object} already has fingerprint ${was}; one object, one fingerprint`,
      );
    seen.set(e.object, e.md5);

    // chain A: the header names a commit; the migration must be that blob there
    if (sealSha && atSeal.entries.size) {
      const at = atSeal.entries.get(e.migration);
      if (at === undefined)
        errors.push(
          `${where}: the declared baseline_commit ${sealSha.slice(0, 12)} does not carry this migration. The header names a tree that does not have the file the fingerprint was read from.`,
        );
      else if (at !== e.migrationSha)
        errors.push(
          `${where}: recorded migration_sha256 ${e.migrationSha.slice(0, 12)} but at the declared baseline_commit ${sealSha.slice(0, 12)} it is ${at.slice(0, 12)}. The header does not describe the migration this fingerprint came from.`,
        );
    }

    if (!existsSync(e.migration)) {
      // The body cannot be recomputed from a file that is not there, so nothing is
      // proven about the fingerprint. Absent evidence is "cannot check", not a
      // finding: calling it a violation sends the reader to look at a body instead
      // of at the file that went missing.
      cannot.push(
        `${where}: the migration file does not exist, so the fingerprint cannot be recomputed. The evidence for this entry is absent, not wrong.`,
      );
      continue;
    }
    const baseSha = baseline.get(e.migration);
    if (!baseSha) {
      errors.push(
        `${where}: the migration is not in the immutability baseline — undeclared provenance (H09)`,
      );
      continue;
    }
    if (baseSha !== e.migrationSha) {
      errors.push(
        `${where}: the migration was edited since the fingerprint was recorded (baseline ${baseSha.slice(0, 12)}, recorded ${e.migrationSha.slice(0, 12)}) — the provenance is void`,
      );
      continue;
    }
    const sqlRead = readText(e.migration);
    if (!sqlRead.ok) {
      cannot.push(
        `cannot read ${e.migration}: ${sqlRead.error}. An unreadable migration is not a matching fingerprint.`,
      );
      continue;
    }
    const body = bodyOf(sqlRead.text, e.object);
    if (!body) {
      errors.push(
        `${where}: no definition of ${e.object} in that migration — the fingerprint cannot be recomputed`,
      );
      continue;
    }
    checked += 1;
    if (body.md5 !== e.md5)
      errors.push(
        `${where}: recorded md5 ${e.md5} but the baseline body is ${body.md5} — this fingerprint did not come from the declared baseline`,
      );
    if (String(body.length) !== String(e.length))
      errors.push(
        `${where}: recorded length ${e.length} but the baseline body is ${body.length} — the fingerprint is from another body (the #89 shape)`,
      );
    const latest = lastDef.get(e.object.toLowerCase());
    if (latest && latest.path !== e.migration)
      errors.push(
        `${where}: stale - the last definition of ${e.object} in the tree being merged is in ${latest.path} (${latest.md5}, ${latest.length}); re-register from there`,
      );
    if (e.status === "guard") {
      if (!/^[0-9a-f]{40}$/.test(e.headSha))
        errors.push(
          `${where}: a guard fingerprint must record the head_sha its clean build ran on (40 hex); it says "${e.headSha || "nothing"}"`,
        );
      // chain B: the commit, the tree it actually has, and the body it carries
      if (!/^[0-9a-f]{40}$/.test(e.headTree)) {
        errors.push(
          `${where}: a guard fingerprint must record the tree of the commit its clean build ran on (head_tree, 40 hex); it says "${e.headTree || "nothing"}". A commit that is written and never compared is a claim.`,
        );
      } else if (prov.ok && /^[0-9a-f]{40}$/.test(e.headSha)) {
        const t = prov.tree(e.headSha);
        if (!t.ok)
          cannot.push(
            `${where}: ${t.error}. A commit the registry names is not in this repository; fetch it (fetch-depth: 0) or correct the entry.`,
          );
        else if (t.tree !== e.headTree)
          errors.push(
            `${where}: recorded head_tree ${e.headTree.slice(0, 12)} but ${e.headSha.slice(0, 12)} has tree ${t.tree.slice(0, 12)}. The tree does not hold.`,
          );
      }
      const carried = prov.ok ? atHead.get(e.headSha) : null;
      if (carried) {
        const at = carried.get(e.migration);
        if (at === undefined)
          errors.push(
            `${where}: head_sha ${e.headSha.slice(0, 12)} does not carry this migration at all.`,
          );
        else if (at !== e.migrationSha)
          errors.push(
            `${where}: at head_sha ${e.headSha.slice(0, 12)} this migration is ${at.slice(0, 12)}, not the recorded ${e.migrationSha.slice(0, 12)}. The clean build did not carry the body the fingerprint was computed from.`,
          );
      }
      if (!CLEAN_BUILD.test(e.builtFrom))
        errors.push(
          `${where}: a guard fingerprint must name the clean build that produced it (db-gates/build-from-scratch@<run id>); it says "${e.builtFrom || "nothing"}" (the #90 shape)`,
        );
      // ---- provenance: the run id, the checkout and the read time -------------
      // One run reads one tree once. Two run ids, or two read times, mean at least
      // one entry describes a different read from the one its header names.
      if (e.readAt && e.readAt !== UNRECORDED && !ISO_READ_AT.test(e.readAt))
        errors.push(
          `${where}: read_at "${e.readAt}" is not the run's timestamp. Record the ISO 8601 instant the fingerprints were read in that run, or "${UNRECORDED}". A date typed by hand is not a read time, and it is what let the registry disagree with its own run id.`,
        );
      if (e.readAt === UNRECORDED) unrecorded.push(e.object);
    }
  }

  // ---- one run, one read ---------------------------------------------------
  const guards = entries.filter((e) => e.status === "guard");
  const runs = [...new Set(guards.map((e) => e.builtFrom))];
  const reads = [...new Set(guards.map((e) => e.readAt))];
  if (runs.length > 1)
    errors.push(
      `the guard entries name ${runs.length} different clean builds (${runs.join(", ")}). One read of one tree is one run; entries from different runs were not read together and cannot vouch for each other.`,
    );
  if (reads.length > 1)
    errors.push(
      `the guard entries name ${reads.length} different read times (${reads.join(", ")}). One run reads its fingerprints once; two times means one of them was not read in the run it names.`,
    );

  return done({
    entries,
    checked,
    unrecorded,
    sources,
    declared,
    seal: sealSha ? { sha: sealSha, tree: sealTree } : null,
    builds: [...atHead.keys()].map((sha) => ({
      sha,
      tree: entries.find((e) => e.headSha === sha)?.headTree ?? "",
      count: entries.filter((e) => e.headSha === sha).length,
    })),
  });
}

// Every failure the gate can print, as a kind. A case names the kinds it must
// produce and the test asserts the SET is exactly that: an exit code plus one
// phrase is not proof that the phrase caused the exit.
const KINDS = {
  md5: /did not come from the declared baseline/,
  length: /is from another body \(the #89 shape\)/,
  "edited-migration": /the migration was edited since the fingerprint was recorded/,
  "no-clean-build": /must name the clean build that produced it/,
  "no-definition": /no definition of .* in that migration/,
  "no-head-sha": /must record the head_sha/,
  "no-head-tree": /must record the tree of the commit/,
  "head-tree": /The tree does not hold\./,
  "head-blob": /The clean build did not carry the body/,
  "one-fingerprint": /one object, one fingerprint/,
  unregistered: /not in the immutability baseline/,
  stale: /stale - the last definition of/,
  h09: /the registry has no "# baseline_commit:" line/,
  "seal-commit": /which is not a commit in this repository/,
  "seal-blob": /does not carry this migration|at the declared baseline_commit .* it is/,
  ancestry: /is not in the history of HEAD/,
  "no-baseline": /no migration baseline at/,
  "unreadable-registry": /cannot read the registry/,
  "not-a-repo": /not a git repository/,
  shallow: /shallow clone/,
  "missing-file": /the migration file does not exist, so the fingerprint cannot be recomputed/,
  "unreadable-migration": /cannot read .*\.sql/,
  "head-not-blob": /is not a blob in this repository/,
  "write-refuses-rewrite": /this tool will not rewrite it/,
  "registry-missing": /the registry does not exist at/,
  "read-at": /is not the run's timestamp/,
  "one-run": /name .* different clean builds|name .* different read times/,
  "run-mismatch": /is not the run this process is in/,
  "summary-unwritable": /cannot append to GITHUB_STEP_SUMMARY/,
  unclassifiable: /cannot be stat'ed/,
  "source-unknown": /A row with no stated source/,
  "baseline-tree": /the registry names baseline_tree .* does not hold/,
};
const kindsOf = (text) =>
  Object.entries(KINDS)
    .filter(([, re]) => re.test(text))
    .map(([k]) => k)
    .sort();

// The selftest runs THIS GATE as a separate process, on a real git repository, and
// asserts the exit code AND the exact set of failures. An earlier version called
// check() in process with a stand-in for git: that exercised the rules, but not
// the gate - not its reads, not its git calls, not its summary, not its exit path.
function selftest() {
  const root = mkdtempSync(join(tmpdir(), "guardfp-"));
  const script = fileURLToPath(import.meta.url);
  const fn = (name, body) =>
    `CREATE OR REPLACE FUNCTION public.${name}()\n RETURNS void\n LANGUAGE plpgsql\nAS $function$\n${body}\n$function$;\n`;

  const makeRepo = () => {
    const dir = mkdtempSync(join(root, "r-"));
    const mig = join(dir, "supabase/migrations");
    mkdirSync(mig, { recursive: true });
    const g = (...args) => spawnSync("git", args, { cwd: dir, encoding: "utf8" });
    g("init", "-q");
    g("config", "user.email", "selftest@example.invalid");
    g("config", "user.name", "selftest");
    const a = join(mig, "20260101000000_a.sql");
    writeFileSync(a, fn("alpha", "BEGIN\n  PERFORM 1;\nEND;"));
    const b = join(mig, "20260102000000_b.sql");
    writeFileSync(b, fn("beta", "BEGIN\n  PERFORM 2;\nEND;"));
    g("add", "-A");
    g("commit", "-qm", "seal");
    const seal = g("rev-parse", "HEAD").stdout.trim();
    const tree = g("rev-parse", "HEAD^{tree}").stdout.trim();
    const sha = (p) => sha256Text(readText(p).text);
    const baselinePath = join(dir, "baseline.txt");
    const registryPath = join(dir, "registry.txt");
    const writeBaseline = (entries, header = `# baseline_commit: ${seal}\n`) =>
      writeFileSync(
        baselinePath,
        header + entries.map(([h, p]) => `${h}  ${p}`).join("\n") + "\n",
      );
    writeBaseline([
      [sha(a), "supabase/migrations/20260101000000_a.sql"],
      [sha(b), "supabase/migrations/20260102000000_b.sql"],
    ]);
    const body = bodyOf(readText(a).text, "public.alpha");
    const entry = (o = {}) =>
      [
        o.object ?? "public.alpha",
        o.status ?? "observed",
        o.md5 ?? body.md5,
        o.length ?? String(body.length),
        o.migration ?? "supabase/migrations/20260101000000_a.sql",
        o.migrationSha ?? sha(a),
        o.builtFrom ?? "repo",
        o.readAt ?? "2027-01-01T00:00:00.000Z",
        o.headSha ?? seal,
        o.headTree ?? tree,
      ].join("\t");
    return { dir, mig, g, a, b, seal, tree, sha, body, entry, baselinePath, registryPath, writeBaseline };
  };

  // two placeholders so a case can say "the summary path is a directory" and "the
  // checkout is this fixture's seal" without reaching into the fixture builder
  const run = (fx, args = [], extraEnv = {}) => {
    const env = { ...extraEnv };
    if (env.GITHUB_STEP_SUMMARY === "unwritable") env.GITHUB_STEP_SUMMARY = fx.dir;
    if (env.GITHUB_SHA === "SEAL") env.GITHUB_SHA = fx.seal;
    const r = spawnSync(process.execPath, [script, ...args], {
      cwd: fx.dir,
      encoding: "utf8",
      env: {
        ...process.env,
        ...SELFTEST_ENV,
        MIGRATIONS_DIR: "supabase/migrations",
        MIGRATIONS_BASELINE: fx.baselinePath,
        GUARD_FINGERPRINTS: fx.registryPath,
        GITHUB_STEP_SUMMARY: "",
        GITHUB_RUN_ID: "",
        GITHUB_SHA: "",
        ...env,
      },
    });
    return { code: r.status, out: (r.stdout ?? "").trimEnd(), err: (r.stderr ?? "").trimEnd() };
  };

  const GUARD = "db-gates/build-from-scratch@52927797366";
  const cases = [];
  const add = (name, want, wantKinds, mutate, extra = {}) =>
    cases.push({ name, want, wantKinds: [...wantKinds].sort(), mutate, ...extra });
  const reg = (fx, line) =>
    writeFileSync(fx.registryPath, `# baseline_commit: ${fx.seal}\n${line}\n`);

  add("a clean guard entry passes", 0, [], (fx) => reg(fx, fx.entry({ status: "guard", builtFrom: GUARD })));
  add("no declared baseline fails (H09)", 1, ["h09"], (fx) => writeFileSync(fx.registryPath, `${fx.entry()}\n`));
  add("a hash from another body fails (#89)", 1, ["md5"], (fx) => reg(fx, fx.entry({ md5: "eece775e000000000000000000000000" })));
  add("a length from another body fails (#89)", 1, ["length"], (fx) => reg(fx, fx.entry({ length: "5219" })));
  add("an edited migration voids the provenance", 1, ["edited-migration", "seal-blob"], (fx) =>
    reg(fx, fx.entry({ migrationSha: "0".repeat(64) })),
  );
  add("a guard without a clean build fails (#90)", 1, ["no-clean-build"], (fx) =>
    reg(fx, fx.entry({ status: "guard", builtFrom: "b5" })),
  );
  add("the key is the signature, not the name", 1, ["no-definition"], (fx) =>
    reg(fx, fx.entry({ object: "public.alpha(text)" })),
  );
  add("a guard with no head_sha fails", 1, ["no-head-sha"], (fx) =>
    reg(fx, fx.entry({ status: "guard", builtFrom: GUARD, headSha: "" })),
  );
  add("a guard with no head_tree fails", 1, ["no-head-tree"], (fx) =>
    reg(fx, fx.entry({ status: "guard", builtFrom: GUARD, headTree: "" })),
  );
  add("a head_tree that is not that commit's tree fails", 1, ["head-tree"], (fx) =>
    reg(fx, fx.entry({ status: "guard", builtFrom: GUARD, headTree: "e".repeat(40) })),
  );
  add("a head_sha that is not in the repository cannot be checked", 2, ["head-not-blob"], (fx) =>
    reg(fx, fx.entry({ status: "guard", builtFrom: GUARD, headSha: "f".repeat(40) })),
  );
  add("a baseline_tree in the header that does not hold is rejected", 1, ["baseline-tree"], (fx) => {
    writeFileSync(
      fx.registryPath,
      `# baseline_commit: ${fx.seal}\n# baseline_tree: ${"e".repeat(40)}\n${fx.entry()}\n`,
    );
  });
  add("a baseline_commit that is not a commit cannot be checked", 2, ["seal-commit"], (fx) =>
    writeFileSync(fx.registryPath, `# baseline_commit: ${"9".repeat(40)}\n${fx.entry()}\n`),
  );
  add("two fingerprints for one object fail", 1, ["md5", "one-fingerprint"], (fx) =>
    writeFileSync(fx.registryPath, `# baseline_commit: ${fx.seal}\n${fx.entry()}\n${fx.entry({ md5: "1".repeat(32) })}\n`),
  );
  add("an unregistered migration fails", 1, ["unregistered"], (fx) => {
    const c = join(fx.mig, "20260103000000_c.sql");
    writeFileSync(c, fn("gamma", "BEGIN\n  PERFORM 3;\nEND;"));
    fx.g("add", "-A");
    fx.g("commit", "-qm", "unrecorded migration");
    const seal2 = fx.g("rev-parse", "HEAD").stdout.trim();
    const tree2 = fx.g("rev-parse", "HEAD^{tree}").stdout.trim();
    fx.writeBaseline(
      [
        [fx.sha(fx.a), "supabase/migrations/20260101000000_a.sql"],
        [fx.sha(fx.b), "supabase/migrations/20260102000000_b.sql"],
      ],
      `# baseline_commit: ${seal2}\n`,
    );
    const gamma = bodyOf(readText(c).text, "public.gamma");
    writeFileSync(
      fx.registryPath,
      `# baseline_commit: ${seal2}\n` +
        ["public.gamma", "observed", gamma.md5, String(gamma.length), "supabase/migrations/20260103000000_c.sql", fx.sha(c), "repo", "2026-12-31", seal2, tree2].join("\t") +
        "\n",
    );
  });
  add("an entry pointing at an earlier body is stale", 1, ["stale"], (fx) => {
    const c = join(fx.mig, "20260103000000_c.sql");
    writeFileSync(c, fn("alpha", "BEGIN\n  PERFORM 3;\nEND;"));
    fx.g("add", "-A");
    fx.g("commit", "-qm", "redefine alpha");
    const seal2 = fx.g("rev-parse", "HEAD").stdout.trim();
    fx.writeBaseline(
      [
        [fx.sha(fx.a), "supabase/migrations/20260101000000_a.sql"],
        [fx.sha(fx.b), "supabase/migrations/20260102000000_b.sql"],
        [fx.sha(c), "supabase/migrations/20260103000000_c.sql"],
      ],
      `# baseline_commit: ${seal2}\n`,
    );
    reg(fx, fx.entry({ headSha: seal2, headTree: fx.g("rev-parse", "HEAD^{tree}").stdout.trim() }));
  });
  // the candidate tree, not just the baseline: a NEW migration that redefines a
  // registered object makes the old fingerprint stale before it is ever applied
  add("a new migration in the tree that redefines the object makes the entry stale", 1, ["stale"], (fx) => {
    writeFileSync(join(fx.mig, "20260103000000_c.sql"), fn("alpha", "BEGIN\n  PERFORM 9;\nEND;"));
    reg(fx, fx.entry());
  });
  add("a clean build that carried another body fails", 1, ["head-blob"], (fx) => {
    const v1 = readText(fx.a).text;
    writeFileSync(fx.a, v1 + "-- rewritten after the seal\n");
    fx.g("add", "-A");
    fx.g("commit", "-qm", "rewrite alpha");
    const head2 = fx.g("rev-parse", "HEAD").stdout.trim();
    const tree2 = fx.g("rev-parse", "HEAD^{tree}").stdout.trim();
    fx.g("checkout", "-q", fx.seal, "--", ".");
    reg(fx, fx.entry({ status: "guard", builtFrom: GUARD, headSha: head2, headTree: tree2 }));
  });
  add("a violation is not hidden by a check that could not run (1, not 2)", 1, ["md5", "head-not-blob"], (fx) =>
    reg(fx, fx.entry({ md5: "eece775e000000000000000000000000", headSha: "f".repeat(40) })),
  );
  add("a missing migration baseline cannot be checked", 2, ["no-baseline"], (fx) => {
    reg(fx, fx.entry());
    fx.baselinePath = join(fx.dir, "does-not-exist.txt");
  });
  add("an unreadable registry cannot be checked", 2, ["unreadable-registry"], (fx) => {
    const p = join(fx.dir, "registry-unreadable.txt");
    writeFileSync(p, `# baseline_commit: ${fx.seal}\n${fx.entry()}\n`);
    spawnSync("chmod", ["000", p], { encoding: "utf8" });
    fx.registryPath = p;
  });
  add("outside a git repository it cannot check", 2, ["not-a-repo"], (fx) => {
    reg(fx, fx.entry());
    rmSync(join(fx.dir, ".git"), { recursive: true, force: true });
  });
  add("a shallow clone cannot check", 2, ["shallow"], (fx) => {
    const clone = mkdtempSync(join(root, "shallow-"));
    spawnSync("git", ["clone", "-q", "--depth", "1", `file://${fx.dir}`, clone], { encoding: "utf8" });
    writeFileSync(join(clone, "baseline.txt"), readText(fx.baselinePath).text);
    writeFileSync(join(clone, "registry.txt"), `# baseline_commit: ${fx.seal}\n${fx.entry()}\n`);
    fx.dir = clone;
    fx.baselinePath = join(clone, "baseline.txt");
    fx.registryPath = join(clone, "registry.txt");
  });

  add("an entry that cannot be stat'ed cannot be checked", 2, ["unclassifiable"], (fx) => {
    reg(fx, fx.entry());
    symlinkSync(join(fx.mig, "gone.sql"), join(fx.mig, "20260103000000_dangling.sql"));
  });
  add("an observed row with no stated source is rejected", 1, ["source-unknown"], (fx) =>
    reg(fx, fx.entry({ builtFrom: "somewhere" })),
  );
  add("a registry that is not there cannot be checked", 2, ["registry-missing"], (fx) => {
    rmSync(fx.registryPath, { force: true });
  });
  add("a missing migration is absent evidence, not a violation", 2, ["missing-file"], (fx) => {
    reg(fx, fx.entry());
    rmSync(fx.a, { force: true });
  });
  add("a bare read date is rejected: it is not the run's timestamp", 1, ["read-at"], (fx) =>
    reg(fx, fx.entry({ status: "guard", builtFrom: GUARD, readAt: "2026-12-31" })),
  );
  add("two guard entries from different runs are rejected", 1, ["one-run"], (fx) => {
    const beta = bodyOf(readText(fx.b).text, "public.beta");
    writeFileSync(
      fx.registryPath,
      `# baseline_commit: ${fx.seal}\n${fx.entry({ status: "guard", builtFrom: GUARD })}\n${fx.entry({ status: "guard", builtFrom: "db-gates/build-from-scratch@52927797367", object: "public.beta", migration: "supabase/migrations/20260102000000_b.sql", migrationSha: fx.sha(fx.b), md5: beta.md5, length: String(beta.length) })}\n`,
    );
  });
  add("a violation is not hidden by a migration this run cannot read (1, not 2)", 1, ["md5", "unreadable-migration"], (fx) => {
    writeFileSync(
      fx.registryPath,
      `# baseline_commit: ${fx.seal}\n${fx.entry({ md5: "eece775e000000000000000000000000" })}\n${fx.entry({ object: "public.beta", migration: "supabase/migrations/20260102000000_b.sql", migrationSha: fx.sha(fx.b), md5: bodyOf(readText(fx.b).text, "public.beta").md5, length: String(bodyOf(readText(fx.b).text, "public.beta").length) })}\n`,
    );
    spawnSync("chmod", ["000", fx.b], { encoding: "utf8" });
  });
  add("an unwritable summary turns a clean verdict into 2", 2, ["summary-unwritable"], (fx) => {
    reg(fx, fx.entry({ status: "guard", builtFrom: GUARD }));
  }, { env: { GITHUB_STEP_SUMMARY: "unwritable" } });
  add("an unwritable summary does not hide a violation", 1, ["md5", "summary-unwritable"], (fx) => {
    reg(fx, fx.entry({ md5: "eece775e000000000000000000000000" }));
  }, { env: { GITHUB_STEP_SUMMARY: "unwritable" } });
  add("--write takes the run id, the checkout sha and the read time from one run", 0, [], (fx) => {
    rmSync(fx.registryPath, { force: true });
  }, {
    args: ["--write", "--object", "public.alpha", "--migration", "supabase/migrations/20260101000000_a.sql", "--status", "guard"],
    env: { GITHUB_RUN_ID: "53120232223", GITHUB_SHA: "SEAL" },
    after: (fx) => {
      const line = readText(fx.registryPath).text.split("\n").find((l) => l.startsWith("public.alpha"));
      const f = (line ?? "").split("\t");
      if (f[6] !== "db-gates/build-from-scratch@53120232223")
        return `the run id column is "${f[6]}", not the run this process is in`;
      if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?Z$/.test(f[7] ?? ""))
        return `the read time column is "${f[7]}", not the run's ISO timestamp`;
      if (f[8] !== fx.seal) return `the checkout column is "${f[8]}", not this run's sha`;
      return "";
    },
  });
  add("--write refuses a --built-from that is not this run", 2, ["run-mismatch"], (fx) => {
    rmSync(fx.registryPath, { force: true });
  }, {
    args: ["--write", "--object", "public.alpha", "--migration", "supabase/migrations/20260101000000_a.sql", "--status", "guard", "--built-from", "db-gates/build-from-scratch@99999999999"],
    env: { GITHUB_RUN_ID: "53120232223" },
  });

  let failed = 0;
  const report = (label, want, wantKinds, got, extra = "") => {
    const matched = kindsOf(`${got.out}\n${got.err}`);
    const codeOk = got.code === want;
    const kindsOk = JSON.stringify(matched) === JSON.stringify(wantKinds);
    if (!codeOk || !kindsOk || extra) failed += 1;
    const word = (n) => (n === 0 ? "clean" : n === 1 ? "violation" : "cannot check");
    console.log(
      `CASE ${label} — expected exit ${want} (${word(want)}) with ${JSON.stringify(wantKinds)}, got ${got.code} with ${JSON.stringify(matched)}`,
    );
    console.log(`  stdout:`);
    for (const line of (got.out || "(nothing)").split("\n")) console.log(`    ${line}`);
    console.log(`  stderr:`);
    for (const line of (got.err || "(nothing)").split("\n")) console.log(`    ${line}`);
    if (extra) console.log(`  post-check: ${extra}`);
    console.log(`  ${codeOk && kindsOk && !extra ? "PASS" : "FAIL"}`);
  };

  for (const [i, c] of cases.entries()) {
    const fx = makeRepo();
    if (c.mutate) c.mutate(fx);
    const got = run(fx, c.args ?? [], c.env ?? {});
    report(`${i + 1}  ${c.name}`, c.want, c.wantKinds, got, c.after ? c.after(fx, got) : "");
    rmSync(fx.dir, { recursive: true, force: true });
  }

  // ---- the generation cycle: generate, accept, modify, reject ----
  {
    const fx = makeRepo();
    const steps = [];
    const step = (label, args, want, wantKinds) =>
      steps.push({ label, got: run(fx, args), want, wantKinds: [...wantKinds].sort() });
    const n = cases.length;
    step(`${n + 1}  --write generates a guard entry from the repository`, [
      "--write",
      "--object",
      "public.alpha",
      "--migration",
      "supabase/migrations/20260101000000_a.sql",
      "--status",
      "guard",
      "--built-from",
      GUARD,
      "--head-sha",
      fx.seal,
    ], 0, []);
    step(`${n + 2}  the gate accepts what --write generated`, [], 0, []);
    const generated = readText(fx.registryPath).text;
    writeFileSync(fx.registryPath, generated.replace(/\t([0-9a-f]{32})\t/, "\t" + "1".repeat(32) + "\t"));
    step(`${n + 3}  a hand-edited md5 in the generated registry is rejected`, [], 1, ["md5"]);
    writeFileSync(
      fx.registryPath,
      generated.replace(/(\t)[0-9a-f]{40}(\n)$/, "$1" + "e".repeat(40) + "$2"),
    );
    step(`${n + 4}  a hand-edited head_tree in the generated registry is rejected`, [], 1, ["head-tree"]);
    writeFileSync(fx.registryPath, generated);
    step(`${n + 5}  a second --write of the same body is a no-op`, [
      "--write",
      "--object",
      "public.alpha",
      "--migration",
      "supabase/migrations/20260101000000_a.sql",
      "--status",
      "guard",
      "--built-from",
      GUARD,
      "--head-sha",
      fx.seal,
    ], 0, []);
    step(`${n + 6}  the gate still accepts the untouched entry`, [], 0, []);
    // --write will not bless a changed body: a new body is a new migration
    const c = join(fx.mig, "20260103000000_c.sql");
    writeFileSync(c, fn("alpha", "BEGIN\n  PERFORM 7;\nEND;"));
    fx.g("add", "-A");
    fx.g("commit", "-qm", "new body");
    const seal3 = fx.g("rev-parse", "HEAD").stdout.trim();
    // the new body has to be in the baseline before --write will look at it: a
    // fingerprint needs a declared, unmodified migration behind it
    fx.writeBaseline(
      [
        [fx.sha(fx.a), "supabase/migrations/20260101000000_a.sql"],
        [fx.sha(fx.b), "supabase/migrations/20260102000000_b.sql"],
        [fx.sha(c), "supabase/migrations/20260103000000_c.sql"],
      ],
      `# baseline_commit: ${seal3}\n`,
    );
    step(`${n + 7}  --write refuses to rewrite an entry for a new body`, [
      "--write",
      "--object",
      "public.alpha",
      "--migration",
      "supabase/migrations/20260103000000_c.sql",
      "--status",
      "guard",
      "--built-from",
      GUARD,
      "--head-sha",
      seal3,
    ], 1, ["write-refuses-rewrite"]);
    for (const s of steps) report(s.label, s.want, s.wantKinds, s.got);
    rmSync(fx.dir, { recursive: true, force: true });
  }

  rmSync(root, { recursive: true, force: true });
  selftestResult({ name: GATE, cases: cases.length, steps: 7, failed });
}

const argv = process.argv.slice(2);
const opt = (name) => {
  const i = argv.indexOf(name);
  return i >= 0 ? argv[i + 1] : undefined;
};

if (argv.includes("--selftest")) selftest();

if (argv.includes("--write")) {
  const object = opt("--object");
  const migration = opt("--migration");
  const status = opt("--status") ?? "observed";
  // ---- provenance: one process, one run, one read ---------------------------
  // The run id, the checkout sha and the read time are taken from the same
  // environment in the same process, so a registry line cannot name a run and a
  // time that came from somewhere else. A flag that disagrees with the environment
  // is refused instead of written: two sources for three fields is how the
  // registry ended up with a read date that preceded the run it names.
  const runId = (process.env.GITHUB_RUN_ID ?? "").trim();
  const envSha = (process.env.GITHUB_SHA ?? "").trim();
  const derivedBuild = runId ? `db-gates/build-from-scratch@${runId}` : null;
  const builtFrom = opt("--built-from") ?? derivedBuild ?? "repo";
  let headSha = opt("--head-sha") ?? envSha ?? "";
  const readAt =
    status === "guard" && runId ? new Date().toISOString() : "unrecorded";
  if (runId && opt("--built-from") && opt("--built-from") !== derivedBuild) {
    console.error(
      `FAIL: --built-from ${opt("--built-from")} is not the run this process is in (${derivedBuild}). The run id and the read time have to come from the same run; this tool will not write one from each. This exits 2 (cannot check).`,
    );
    process.exit(EXIT.cannotCheck);
  }
  if (envSha && opt("--head-sha") && opt("--head-sha") !== envSha) {
    console.error(
      `FAIL: --head-sha ${opt("--head-sha")} is not the checkout this process is in (${envSha}). A fingerprint recorded against a commit this run did not check out is provenance from somewhere else. This exits 2 (cannot check).`,
    );
    process.exit(EXIT.cannotCheck);
  }
  if (!object || !migration) {
    console.error("FAIL: --write needs --object and --migration");
    process.exit(2);
  }
  if (!existsSync(migration)) {
    console.error(`FAIL: no such migration: ${migration}`);
    process.exit(2);
  }
  const baselineText = readText(BASELINE);
  if (!baselineText.ok) {
    console.error(`FAIL: cannot read ${BASELINE}: ${baselineText.error}`);
    process.exit(EXIT.cannotCheck);
  }
  const baseline = new Map();
  for (const line of baselineText.text.split("\n")) {
    const m = line.trim().match(/^([0-9a-f]{64})\s{2}(\S.*)$/);
    if (m) baseline.set(m[2], m[1]);
  }
  const baseSha = baseline.get(migration);
  if (!baseSha) {
    console.error(
      `FAIL: ${migration} is not in ${BASELINE}. A fingerprint needs a declared, unmodified migration behind it.`,
    );
    process.exit(2);
  }
  const onDisk = sha256File(migration);
  if (!onDisk.ok) {
    console.error(`FAIL: cannot read ${migration}: ${onDisk.error}`);
    process.exit(EXIT.cannotCheck);
  }
  if (onDisk.sha !== baseSha) {
    console.error(
      `FAIL: ${migration} is not the baseline version on disk. A fingerprint recorded from an edited file is provenance with nothing behind it.`,
    );
    process.exit(2);
  }
  const migrationText = readText(migration);
  if (!migrationText.ok) {
    console.error(`FAIL: cannot read ${migration}: ${migrationText.error}`);
    process.exit(EXIT.cannotCheck);
  }
  const body = bodyOf(migrationText.text, object);
  if (!body) {
    console.error(`FAIL: no definition of ${object} in ${migration}`);
    process.exit(2);
  }
  if (status === "guard" && !CLEAN_BUILD.test(builtFrom)) {
    console.error(
      "FAIL: a guard fingerprint must name the clean build that produced it: --built-from db-gates/build-from-scratch@<run id>",
    );
    process.exit(2);
  }
  if (status === "guard" && !/^[0-9a-f]{40}$/.test(headSha)) {
    console.error(
      "FAIL: a guard fingerprint must record the head_sha its clean build ran on: --head-sha <40 hex>. A run id alone does not say which tree was built.",
    );
    process.exit(2);
  }
  // The tree is derived from the commit, never typed: a tree somebody types is a
  // tree nobody checked.
  let headTree = "";
  if (/^[0-9a-f]{40}$/.test(headSha)) {
    const t = gitTree(headSha);
    if (!t.ok) {
      console.error(
        `FAIL: ${headSha} has no tree in this repository (${t.error}). Fetch the commit before recording it.`,
      );
      process.exit(2);
    }
    headTree = t.tree;
  }
  const baselinePaths = [...baseline.keys()];
  const lastDefs = lastDefinitions([object], baselinePaths);
  if (lastDefs.error) {
    console.error(`FAIL: ${lastDefs.error}`);
    process.exit(EXIT.cannotCheck);
  }
  const latest = lastDefs.last.get(object.toLowerCase());
  if (latest && latest.path !== migration) {
    console.error(
      `FAIL: ${migration} is not the last definition of ${object} in the baseline; it is ${latest.path}.`,
    );
    console.error(
      "Registering an earlier body records a fingerprint the baseline no longer produces.",
    );
    process.exit(2);
  }
  const { entries, lines, declared } = readRegistry(REGISTRY);
  const existing = entries.find((e) => e.object === object);
  if (existing) {
    if (existing.md5 !== body.md5) {
      console.error(
        `FAIL: ${object} is already registered with ${existing.md5}; this tool will not rewrite it.`,
      );
      console.error(
        "A changed body is a new migration. Record the new body next to the old entry, or retire the old one by hand in a reviewed commit.",
      );
      process.exit(1);
    }
    console.log(
      `nothing to do: ${object} is already registered with the fingerprint the baseline produces`,
    );
    process.exit(0);
  }
  const out = [...lines];
  while (out.length && out[out.length - 1] === "") out.pop();
  if (!declared) {
    // One seal, two files: the registry names the same commit the immutability
    // baseline is a snapshot of, so the two cannot drift apart unnoticed.
    const base = readText(BASELINE);
    const seal = base.ok
      ? (base.text.match(/^#\s*baseline_commit:\s*([0-9a-f]{7,40})\s*$/m) ??
        [])[1]
      : null;
    if (!seal) {
      console.error(
        `FAIL: ${BASELINE} names no baseline_commit, so there is no seal to write into the registry. Re-seal the baseline first.`,
      );
      process.exit(2);
    }
    out.unshift(`# baseline_commit: ${seal}`);
  }
  out.push(
    [
      object,
      status,
      body.md5,
      String(body.length),
      migration,
      baseSha,
      builtFrom,
      readAt,
      headSha,
      headTree,
    ].join("\t"),
  );
  try {
    writeFileSync(REGISTRY, out.join("\n") + "\n");
  } catch (e) {
    console.error(
      `FAIL: cannot write ${REGISTRY}: ${e.message}. The fingerprint was computed and not recorded; this exits 2 (cannot check), not 1.`,
    );
    process.exit(EXIT.cannotCheck);
  }
  console.log(
    `recorded ${object} ${body.md5} len=${body.length} from ${migration}${headTree ? ` (head ${headSha.slice(0, 12)} tree ${headTree.slice(0, 12)})` : ""}${status === "guard" ? ` run ${builtFrom} read_at ${readAt}` : ""}`,
  );
  if (status === "guard" && readAt === "unrecorded")
    console.log(
      "WARN: this write did not run inside a GitHub run, so the entry records read_at unrecorded. It does not claim a read time it cannot attest.",
    );
  process.exit(0);
}

const result = check({
  registryPath: REGISTRY,
  baselinePath: BASELINE,
});
const {
  errors = [],
  cannot = [],
  warnings = [],
  unrecorded = [],
  sources = [],
  entries = [],
  checked = 0,
  seal = null,
  builds = [],
} = result;

const facts = [
  `${entries.length} registered, ${checked} recomputed from the baseline`,
  ...sources,
  ...(seal ? [`baseline seal: ${seal.sha} (tree ${seal.tree})`] : []),
  ...builds.map(
    (b) => `clean build: ${b.sha} (tree ${b.tree}), ${b.count} fingerprint(s)`,
  ),
];
const note = [
  ...warnings,
  ...(unrecorded.length
    ? [
        `${unrecorded.length} guard entr(y/ies) record read_at "${UNRECORDED}": the write did not run inside the run whose id the entry names, so no read time is claimed. A run id with a hand-typed date next to it is what made the registry disagree with its own run; the tool now takes the run id, the checkout sha and the read time from one process or records none of them.`,
      ]
    : []),
];

for (const w of warnings) console.log(`note: ${w}`);
if (errors.length) {
  console.error(
    `FAIL: ${errors.length} problem(s) with the guard fingerprint registry:`,
  );
  for (const e of errors)
    annotate("error", "Guard fingerprint not from the declared baseline", e);
  console.error(
    "\nA fingerprint is only worth what its source is worth. Record one with --write so this tool",
  );
  console.error(
    "computes it from the baseline file itself; it will not accept a hash pasted from a database.",
  );
}
if (!errors.length && !cannot.length)
  console.log(
    `OK: ${checked} guard fingerprint(s) recomputed from the declared baseline, all match`,
  );
verdict({
  name: GATE,
  title: "Guard fingerprints",
  facts,
  note,
  violation: errors,
  cannotCheck: cannot,
});
