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
  readText,
  gitRepo,
  gitCommit,
  gitTree,
  gitIsAncestor,
  gitBlobSha256,
  finish,
} from "./gate-contract.mjs";
import {
  readFileSync,
  writeFileSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
} from "node:fs";
import { createHash } from "node:crypto";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { tmpdir } from "node:os";

const HERE = dirname(fileURLToPath(import.meta.url));
const GATE = "guard-fingerprints";
const REGISTRY =
  process.env.GUARD_FINGERPRINTS ?? join(HERE, "guard-fingerprints.txt");
const BASELINE =
  process.env.MIGRATIONS_BASELINE ??
  join(HERE, "migrations-immutability-baseline.txt");
const CLEAN_BUILD = /^db-gates\/build-from-scratch@\d+$/;

const sha256File = (p) =>
  createHash("sha256")
    .update(readFileSync(p, "utf8").replace(/\r\n/g, "\n"), "utf8")
    .digest("hex");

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
    const sql = readFileSync(p, "utf8");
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
  return last;
}

function readRegistry(path) {
  if (!existsSync(path)) return { declared: null, entries: [], lines: [] };
  const r = readText(path);
  if (!r.ok) return { error: r.error, declared: null, entries: [], lines: [] };
  const lines = r.text.split("\n");
  let declared = null;
  const entries = [];
  for (const line of lines) {
    const t = line.trim();
    if (!t) continue;
    if (t.startsWith("#")) {
      const m = t.match(/^#\s*baseline_commit:\s*(\S+)/);
      if (m) declared = m[1];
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
  return { declared, entries, lines };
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
  const errors = [];
  const warnings = [];
  const { declared, entries, error: registryError } = readRegistry(registryPath);
  if (registryError)
    return {
      cannotCheck: `cannot read the registry ${registryPath}: ${registryError}. 1 means "a violation was found"; a registry this tool cannot read is not a clean registry.`,
    };
  if (!declared)
    errors.push(
      'the registry has no "# baseline_commit:" line — an undeclared baseline is the H09 break',
    );

  const baseline = new Map();
  const baseText = readText(baselinePath);
  if (!baseText.ok) {
    // Absence of the source is not a violation: nothing was compared, so nothing was
    // found. 1 says "a violation was found"; 2 says "cannot check". Same convention as
    // the immutability gate, which exits 2 when its baseline is missing.
    return {
      cannotCheck: baseText.error.includes("ENOENT")
        ? `no migration baseline at ${baselinePath} - provenance cannot be checked, and a gate that cannot check is not a gate. This exits 2 (cannot check), not 1.`
        : `cannot read ${baselinePath}: ${baseText.error}. A baseline this tool cannot read is not a clean baseline, so this exits 2 (cannot check).`,
    };
  }
  for (const line of baseText.text.split("\n")) {
    const m = line.trim().match(/^([0-9a-f]{64})\s{2}(\S.*)$/);
    if (m) baseline.set(m[2], m[1]);
  }
  if (!baseline.size)
    return {
      cannotCheck: `${baselinePath} has no fingerprint lines; there is nothing to check provenance against.`,
    };

  // ---- the registry's own baseline_commit, compared and not just declared ----
  const prov = provenance ?? realProvenance();
  if (!prov.ok) return { cannotCheck: prov.error };
  let sealSha = null;
  if (declared) {
    const seal = prov.commit(declared);
    if (!seal.ok)
      return {
        cannotCheck: `the registry declares baseline_commit ${declared}, which is not a commit in this repository (${seal.error}). Fetch it (fetch-depth: 0) or correct the header.`,
      };
    sealSha = seal.sha;
    const head = prov.commit("HEAD");
    if (!head.ok) return { cannotCheck: `cannot resolve HEAD: ${head.error}` };
    const anc = prov.ancestor(sealSha, head.sha);
    if (!anc.ok) return { cannotCheck: anc.error };
    if (!anc.ancestor)
      errors.push(
        `the registry declares baseline_commit ${sealSha.slice(0, 12)}, which is not in the history of HEAD (${head.sha.slice(0, 12)}). A baseline declared somewhere else is not the baseline this run checks.`,
      );
  }

  const sealTree = sealSha ? prov.tree(sealSha) : null;
  if (sealTree && !sealTree.ok) return { cannotCheck: sealTree.error };

  const migrations = [...new Set(entries.map((e) => e.migration).filter(Boolean))];
  const atSeal =
    sealSha && migrations.length
      ? prov.blobs(sealSha, migrations)
      : { ok: true, entries: new Map() };
  if (!atSeal.ok) return { cannotCheck: atSeal.error };

  // one read per head_sha, for every migration at once
  const headShas = [
    ...new Set(
      entries
        .filter((e) => /^[0-9a-f]{40}$/.test(e.headSha))
        .map((e) => e.headSha),
    ),
  ];
  const atHead = new Map();
  for (const h of headShas) {
    const r = prov.blobs(h, migrations);
    if (!r.ok) return { cannotCheck: r.error };
    atHead.set(h, r.entries);
  }

  const seen = new Map();
  const lastDef = lastDefinitions(
    [...new Set(entries.map((e) => e.object))],
    [...baseline.keys()],
  );
  let checked = 0;
  for (const e of entries) {
    const where = `${e.object || "(no object)"} in ${e.migration || "(no migration)"}`;
    if (
      !e.object ||
      !e.status ||
      !e.md5 ||
      !e.length ||
      !e.migration ||
      !e.migrationSha
    ) {
      errors.push(
        `${where}: entry is missing a column (object, status, md5, length, migration, migration_sha256)`,
      );
      continue;
    }
    if (!["guard", "observed"].includes(e.status))
      errors.push(`${where}: status "${e.status}" is not guard|observed`);
    if (!/^[0-9a-f]{32}$/.test(e.md5))
      errors.push(`${where}: "${e.md5}" is not an md5`);
    if (!/^\d+$/.test(e.length))
      errors.push(`${where}: length "${e.length}" is not a number`);

    const was = seen.get(e.object);
    if (was && was !== e.md5)
      errors.push(
        `${where}: ${e.object} already has fingerprint ${was}; one object, one fingerprint`,
      );
    seen.set(e.object, e.md5);

    // chain A: the header names a commit; the migration must be that blob there.
    // A header nobody compares is a claim, and this one is now checked.
    if (sealSha) {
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
      errors.push(`${where}: the migration file does not exist`);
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
    let sqlText;
    const sqlRead = readText(e.migration);
    if (!sqlRead.ok)
      return {
        cannotCheck: `cannot read ${e.migration}: ${sqlRead.error}. An unreadable migration is not a matching fingerprint; this exits 2 (cannot check), not 1 (a violation was found).`,
      };
    sqlText = sqlRead.text;
    const body = bodyOf(sqlText, e.object);
    if (!body) {
      errors.push(
        `${where}: no definition of ${e.object} in that migration — the fingerprint cannot be recomputed`,
      );
      continue;
    }
    checked += 1;
    if (body.md5 !== e.md5) {
      errors.push(
        `${where}: recorded md5 ${e.md5} but the baseline body is ${body.md5} — this fingerprint did not come from the declared baseline`,
      );
    }
    if (String(body.length) !== String(e.length)) {
      errors.push(
        `${where}: recorded length ${e.length} but the baseline body is ${body.length} — the fingerprint is from another body (the #89 shape)`,
      );
    }
    const latest = lastDef.get(e.object.toLowerCase());
    if (latest && latest.path !== e.migration) {
      errors.push(
        `${where}: stale - the baseline's last definition of ${e.object} is in ${latest.path} (${latest.md5}, ${latest.length}); re-register from there`,
      );
    }
    if (e.status === "guard") {
      // A run id alone says a build happened somewhere. The commit says which tree it
      // built. A guard without it is a reference, not evidence (the #90 shape again).
      if (!/^[0-9a-f]{40}$/.test(e.headSha)) {
        errors.push(
          `${where}: a guard fingerprint must record the head_sha its clean build ran on (40 hex); it says "${e.headSha || "nothing"}"`,
        );
      }
      // chain B: the commit, the tree it actually has, and the body it carries.
      if (!/^[0-9a-f]{40}$/.test(e.headTree)) {
        errors.push(
          `${where}: a guard fingerprint must record the tree of the commit its clean build ran on (head_tree, 40 hex); it says "${e.headTree || "nothing"}". A commit that is written and never compared is a claim.`,
        );
      } else if (/^[0-9a-f]{40}$/.test(e.headSha)) {
        const t = prov.tree(e.headSha);
        if (!t.ok)
          return {
            cannotCheck: `${where}: ${t.error}. A commit the registry names is not in this repository; fetch it (fetch-depth: 0) or correct the entry. This exits 2 (cannot check), not 1.`,
          };
        if (t.tree !== e.headTree)
          errors.push(
            `${where}: recorded head_tree ${e.headTree.slice(0, 12)} but ${e.headSha.slice(0, 12)} has tree ${t.tree.slice(0, 12)}. The tree does not hold.`,
          );
      }
      const carried = atHead.get(e.headSha);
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
      if (!CLEAN_BUILD.test(e.builtFrom)) {
        errors.push(
          `${where}: a guard fingerprint must name the clean build that produced it (db-gates/build-from-scratch@<run id>); it says "${e.builtFrom || "nothing"}" (the #90 shape)`,
        );
      }
      if (
        declared &&
        e.builtFrom.includes("@") &&
        !e.builtFrom.endsWith("@0") &&
        !e.readAt
      ) {
        warnings.push(`${where}: no read date`);
      }
    }
  }
  return {
    errors,
    warnings,
    entries,
    checked,
    declared,
    seal: sealSha ? { sha: sealSha, tree: sealTree.tree } : null,
    builds: [...atHead.keys()].map((sha) => ({
      sha,
      tree: entries.find((e) => e.headSha === sha)?.headTree ?? "",
      count: entries.filter((e) => e.headSha === sha).length,
    })),
    cannotCheck: null,
  };
}

function selftest() {
  const dir = mkdtempSync(join(tmpdir(), "guardfp-"));
  const mig = join(dir, "supabase/migrations");
  mkdirSync(mig, { recursive: true });
  const fn = (name, body) =>
    `CREATE OR REPLACE FUNCTION public.${name}()\n RETURNS void\n LANGUAGE plpgsql\nAS $function$\n${body}\n$function$;\n`;
  const file = join(mig, "20260101000000_a.sql");
  writeFileSync(file, fn("alpha", "BEGIN\n  PERFORM 1;\nEND;"));
  writeFileSync(
    join(mig, "20260102000000_b.sql"),
    fn("beta", "BEGIN\n  PERFORM 2;\nEND;"),
  );
  const sha = (p) =>
    createHash("sha256").update(readFileSync(p, "utf8"), "utf8").digest("hex");
  const baselinePath = join(dir, "baseline.txt");
  writeFileSync(
    baselinePath,
    `${sha(file)}  supabase/migrations/20260101000000_a.sql\n${sha(join(mig, "20260102000000_b.sql"))}  supabase/migrations/20260102000000_b.sql\n`,
  );
  const body = bodyOf(readFileSync(file, "utf8"), "public.alpha");
  // the registry stores paths relative to the repository root; make the fixture
  // directory the root so the same code path is exercised
  process.chdir(dir);

  // A stand-in for git: the fixture has no repository, so the provenance the gate
  // would ask git for is answered here. The real path is exercised by
  // scripts/db/check-migration-immutability.mjs --selftest, which builds a real
  // repository; this one exercises the registry rules on top of it.
  const SEAL = "a".repeat(40);
  const SEAL_TREE = "b".repeat(40);
  const BUILD = "c".repeat(40);
  const BUILD_TREE = "d".repeat(40);
  const fixtureProv = {
    ok: true,
    commit: (rev) =>
      rev === SEAL || rev === BUILD || rev === "HEAD"
        ? { ok: true, sha: rev === "HEAD" ? BUILD : rev }
        : { ok: false, error: `${rev} is not a commit in this repository` },
    tree: (rev) =>
      rev === BUILD
        ? { ok: true, tree: BUILD_TREE }
        : rev === SEAL
          ? { ok: true, tree: SEAL_TREE }
          : { ok: false, error: `${rev} has no tree in this repository` },
    ancestor: () => ({ ok: true, ancestor: true }),
    blobs: (commit, paths) => {
      if (commit !== SEAL && commit !== BUILD)
        return { ok: false, error: `${commit} is not a commit in this repository` };
      const entries = new Map();
      for (const p of paths) {
        if (!existsSync(p)) continue;
        entries.set(p, sha(p));
      }
      return { ok: true, entries };
    },
  };

  const reg = (lines) => {
    const p = join(dir, `reg-${Math.random().toString(16).slice(2)}.txt`);
    writeFileSync(p, lines.join("\n") + "\n");
    const r = check({ registryPath: p, baselinePath, provenance: fixtureProv });
    return {
      ...r,
      code: r.cannotCheck ? 2 : r.errors.length ? 1 : 0,
    };
  };
  const entry = (o = {}) =>
    [
      o.object ?? "public.alpha",
      o.status ?? "observed",
      o.md5 ?? body.md5,
      o.length ?? String(body.length),
      o.migration ?? "supabase/migrations/20260101000000_a.sql",
      o.migrationSha ?? sha(file),
      o.builtFrom ?? "repo",
      o.readAt ?? "2026-12-31",
      o.headSha ?? BUILD,
      o.headTree ?? BUILD_TREE,
    ].join("\t");
  const head = `# baseline_commit: ${SEAL}`;
  const GUARD = "db-gates/build-from-scratch@52927797366";

  const cases = [
    ["a clean entry passes", [head, entry()], 0],
    ["no declared baseline fails (H09)", [entry()], 1],
    [
      "a hash from another body fails (#89)",
      [head, entry({ md5: "eece775e000000000000000000000000" })],
      1,
    ],
    ["a length from another body fails (#89)", [head, entry({ length: "5219" })], 1],
    [
      "an edited migration voids the provenance",
      [head, entry({ migrationSha: "0".repeat(64) })],
      1,
    ],
    ["a guard without a clean build fails (#90)", [head, entry({ status: "guard", builtFrom: "b5" })], 1],
    [
      "a guard naming a clean build passes",
      [head, entry({ status: "guard", builtFrom: GUARD })],
      0,
    ],
    [
      "the key is the signature, not the name (an overload does not answer for another)",
      [head, entry({ object: "public.alpha(text)" })],
      1,
    ],
    [
      "a guard with no head_sha fails (a run id is not a tree)",
      [head, entry({ status: "guard", builtFrom: GUARD, headSha: "" })],
      1,
    ],
    [
      "a guard with no head_tree fails (a commit is not a tree either)",
      [head, entry({ status: "guard", builtFrom: GUARD, headTree: "" })],
      1,
    ],
    [
      "a guard whose head_tree is not that commit's tree fails",
      [head, entry({ status: "guard", builtFrom: GUARD, headTree: "e".repeat(40) })],
      1,
    ],
    [
      "a head_sha that is not in the repository cannot be checked",
      [head, entry({ status: "guard", builtFrom: GUARD, headSha: "f".repeat(40) })],
      2,
    ],
    [
      "a baseline_commit that is not a commit cannot be checked",
      [`# baseline_commit: ${"9".repeat(40)}`, entry()],
      2,
    ],
    ["two fingerprints for one object fail", [head, entry(), entry({ md5: "1".repeat(32) })], 1],
    [
      "an unregistered migration fails",
      [head, entry({ migration: "supabase/migrations/20260102000000_b.sql" })],
      1,
    ],
    ["an entry pointing at an earlier body is stale", [head, entry()], 1, true],
  ];
  const word = (n) => (n === 0 ? "accept" : n === 1 ? "reject" : "cannot check");
  let failed = 0;
  for (const [name, lines, want, makeStale] of cases) {
    // a later migration redefines public.alpha: an entry that still points at the
    // earlier file now describes a body the baseline no longer produces
    if (makeStale) {
      writeFileSync(
        join(mig, "20260103000000_c.sql"),
        fn("alpha", "BEGIN\n  PERFORM 3;\nEND;"),
      );
      writeFileSync(
        baselinePath,
        `${sha(file)}  supabase/migrations/20260101000000_a.sql\n${sha(join(mig, "20260102000000_b.sql"))}  supabase/migrations/20260102000000_b.sql\n${sha(join(mig, "20260103000000_c.sql"))}  supabase/migrations/20260103000000_c.sql\n`,
      );
    }
    const got = reg(lines).code;
    if (makeStale) {
      writeFileSync(
        baselinePath,
        `${sha(file)}  supabase/migrations/20260101000000_a.sql\n${sha(join(mig, "20260102000000_b.sql"))}  supabase/migrations/20260102000000_b.sql\n`,
      );
    }
    const ok = got === want;
    if (!ok) failed += 1;
    console.log(
      `${ok ? "PASS" : "FAIL"}  ${name} — expected ${word(want)}, got ${word(got)} (exit ${got})`,
    );
  }
  console.log(
    failed
      ? `SELFTEST FAILED: ${failed}/${cases.length}`
      : `SELFTEST OK: ${cases.length}/${cases.length}`,
  );
  process.exit(failed ? 1 : 0);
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
  const builtFrom = opt("--built-from") ?? "repo";
  const headSha = opt("--head-sha") ?? "";
  if (!object || !migration) {
    console.error("FAIL: --write needs --object and --migration");
    process.exit(2);
  }
  if (!existsSync(migration)) {
    console.error(`FAIL: no such migration: ${migration}`);
    process.exit(2);
  }
  const baseline = new Map();
  for (const line of readFileSync(BASELINE, "utf8").split("\n")) {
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
  if (sha256File(migration) !== baseSha) {
    console.error(
      `FAIL: ${migration} is not the baseline version on disk. A fingerprint recorded from an edited file is provenance with nothing behind it.`,
    );
    process.exit(2);
  }
  const body = bodyOf(readFileSync(migration, "utf8"), object);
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
  const latest = lastDefinitions([object], baselinePaths).get(
    object.toLowerCase(),
  );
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
      new Date().toISOString().slice(0, 10),
      headSha,
      headTree,
    ].join("\t"),
  );
  writeFileSync(REGISTRY, out.join("\n") + "\n");
  console.log(
    `recorded ${object} ${body.md5} len=${body.length} from ${migration}${headTree ? ` (head ${headSha.slice(0, 12)} tree ${headTree.slice(0, 12)})` : ""}`,
  );
  process.exit(0);
}

const result = check({
  registryPath: REGISTRY,
  baselinePath: BASELINE,
});
if (result.cannotCheck) {
  console.error(`FAIL: ${result.cannotCheck}`);
  finish({ name: GATE, code: EXIT.cannotCheck });
}
const { errors, warnings, entries, checked, seal, builds } = result;
for (const w of warnings) console.log(`WARN: ${w}`);
if (errors.length) {
  console.error(
    `FAIL: ${errors.length} problem(s) with the guard fingerprint registry:`,
  );
  for (const e of errors) {
    console.error(`  ${e}`);
    console.error(
      `::error title=Guard fingerprint not from the declared baseline::${e}`,
    );
  }
  console.error(
    "\nA fingerprint is only worth what its source is worth. Record one with --write so this tool",
  );
  console.error(
    "computes it from the baseline file itself; it will not accept a hash pasted from a database.",
  );
}
const summary = [
  "## Guard fingerprints",
  "",
  `- ${entries.length} registered, ${checked} recomputed from the baseline`,
  ...(seal ? [`- baseline seal: ${seal.sha} (tree ${seal.tree})`] : []),
  ...builds.map(
    (b) =>
      `- clean build: ${b.sha} (tree ${b.tree}), ${b.count} fingerprint(s)`,
  ),
  ...(errors.length ? ["", ...errors.map((e) => `- ${e}`)] : []),
  "",
  errors.length ? "**FAILED**" : "**OK**",
  "",
].join("\n") + "\n";
if (!errors.length)
  console.log(
    `OK: ${checked} guard fingerprint(s) recomputed from the declared baseline, all match`,
  );
finish({
  name: GATE,
  code: errors.length ? EXIT.violation : EXIT.clean,
  summary,
});
