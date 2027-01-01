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
//      means one of them came from somewhere else.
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
// exit: 0 clean · 1 violations · 2 cannot check
import {
  readFileSync,
  writeFileSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  appendFileSync,
} from "node:fs";
import { createHash } from "node:crypto";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { tmpdir } from "node:os";

const HERE = dirname(fileURLToPath(import.meta.url));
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
  const lines = readFileSync(path, "utf8").split("\n");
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
      raw: line,
    });
  }
  return { declared, entries, lines };
}

function check({ registryPath, baselinePath }) {
  const errors = [];
  const warnings = [];
  const { declared, entries } = readRegistry(registryPath);
  if (!declared)
    errors.push(
      'the registry has no "# baseline_commit:" line — an undeclared baseline is the H09 break',
    );

  const baseline = new Map();
  if (!existsSync(baselinePath)) {
    // Absence of the source is not a violation: nothing was compared, so nothing was
    // found. 1 says "a violation was found"; 2 says "cannot check". Same convention as
    // the immutability gate, which exits 2 when its baseline is missing.
    console.error(
      `FAIL: no migration baseline at ${baselinePath} - provenance cannot be checked, and a gate that cannot check is not a gate. This exits 2 (cannot check), not 1.`,
    );
    process.exit(2);
  }
  let rawRegistry;
  try {
    rawRegistry = readFileSync(baselinePath, "utf8");
  } catch (e) {
    console.error(
      `FAIL: cannot read ${baselinePath}: ${e.message}. 1 means "a violation was found"; a registry this tool cannot read is not a clean registry, so this exits 2 (cannot check).`,
    );
    process.exit(2);
  }
  for (const line of rawRegistry.split("\n")) {
    const m = line.trim().match(/^([0-9a-f]{64})\s{2}(\S.*)$/);
    if (m) baseline.set(m[2], m[1]);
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
    try {
      sqlText = readFileSync(e.migration, "utf8");
    } catch (err) {
      console.error(
        `FAIL: cannot read ${e.migration}: ${err.message}. An unreadable migration is not a matching fingerprint; this exits 2 (cannot check), not 1 (a violation was found).`,
      );
      process.exit(2);
    }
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
  return { errors, warnings, entries, checked, declared };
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

  const reg = (lines) => {
    const p = join(dir, `reg-${Math.random().toString(16).slice(2)}.txt`);
    writeFileSync(p, lines.join("\n") + "\n");
    return check({ registryPath: p, baselinePath });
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
      o.headSha ?? "7e8984d7790629ec19cc3a7bcc76fd1b0271b18d",
    ].join("\t");
  const head = "# baseline_commit: 968946d1";

  const cases = [
    ["a clean entry passes", [head, entry()], 0],
    ["no declared baseline fails (H09)", [entry()], 1],
    [
      "a hash from another body fails (#89)",
      [head, entry({ md5: "eece775e000000000000000000000000" })],
      1,
    ],
    [
      "a length from another body fails (#89)",
      [head, entry({ length: "5219" })],
      1,
    ],
    [
      "an edited migration voids the provenance",
      [head, entry({ migrationSha: "0".repeat(64) })],
      1,
    ],
    [
      "a guard without a clean build fails (#90)",
      [head, entry({ status: "guard", builtFrom: "b5" })],
      1,
    ],
    [
      "a guard naming a clean build passes",
      [
        head,
        entry({
          status: "guard",
          builtFrom: "db-gates/build-from-scratch@52927797366",
        }),
      ],
      0,
    ],
    [
      "the key is the signature, not the name (an overload does not answer for another)",
      [head, entry({ object: "public.alpha(text)" })],
      1,
    ],
    [
      "a guard with no head_sha fails (a run id is not a tree)",
      [
        head,
        entry({
          status: "guard",
          builtFrom: "db-gates/build-from-scratch@52927797366",
          headSha: "",
        }),
      ],
      1,
    ],
    [
      "two fingerprints for one object fail",
      [head, entry(), entry({ md5: "1".repeat(32) })],
      1,
    ],
    [
      "an unregistered migration fails",
      [head, entry({ migration: "supabase/migrations/20260102000000_b.sql" })],
      1,
    ],
    ["an entry pointing at an earlier body is stale", [head, entry()], 1, true],
  ];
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
    const got = reg(lines).errors.length ? 1 : 0;
    if (makeStale) {
      writeFileSync(
        baselinePath,
        `${sha(file)}  supabase/migrations/20260101000000_a.sql\n${sha(join(mig, "20260102000000_b.sql"))}  supabase/migrations/20260102000000_b.sql\n`,
      );
    }
    const ok = got === want;
    if (!ok) failed += 1;
    console.log(
      `${ok ? "PASS" : "FAIL"}  ${name} — expected ${want ? "reject" : "accept"}, got ${got ? "reject" : "accept"}`,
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
  if (!declared) out.unshift("# baseline_commit: 968946d1");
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
    ].join("\t"),
  );
  writeFileSync(REGISTRY, out.join("\n") + "\n");
  console.log(
    `recorded ${object} ${body.md5} len=${body.length} from ${migration}`,
  );
  process.exit(0);
}

const { errors, warnings, entries, checked } = check({
  registryPath: REGISTRY,
  baselinePath: BASELINE,
});
const summary = process.env.GITHUB_STEP_SUMMARY;
if (summary) {
  appendFileSync(
    summary,
    [
      "## Guard fingerprints",
      "",
      `- ${entries.length} registered, ${checked} recomputed from the baseline`,
      ...(errors.length ? ["", ...errors.map((e) => `- ${e}`)] : []),
      "",
      errors.length ? "**FAILED**" : "**OK**",
      "",
    ].join("\n") + "\n",
  );
}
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
  process.exit(1);
}
console.log(
  `OK: ${checked} guard fingerprint(s) recomputed from the declared baseline, all match`,
);
