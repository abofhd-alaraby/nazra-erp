#!/usr/bin/env node
// Gate: rejects one text pattern in the migrations - a DROP FUNCTION followed by a
// CREATE of the same function with no REVOKE after it.
//
// WHAT THIS IS: a check on the TEXT and ORDER of migration files. Nothing else.
//
// WHAT THIS IS NOT: a measurement of the database's privileges. It never reads a
// database and never sees a proacl. A migration can satisfy this check and still
// leave a function callable by PUBLIC through some other path, and it can pass
// while the privileges on the built database are wrong for a reason this cannot
// see. The final privileges are proven by a clean build plus a proacl reading -
// the two are not substitutes, and this file does not replace that.
//
// PASSING THIS CHECK DOES NOT MEAN THE ACL IS SOUND.
// FAILING IT DOES NOT MEAN THE ACL IS OPEN.
// Both need a measurement on a database; this only saves time before that.
//
// IT DOES NOT READ A DATABASE, but "reads only" would be wrong: it writes two
// things. The selftest writes fixtures under the system temp directory, and a run
// appends a step summary to the file named by GITHUB_STEP_SUMMARY when that
// variable is set. It writes nothing inside the repository and applies nothing.
//
// THREE OUTCOMES PER FUNCTION, AND THE THIRD ONE FAILS:
//   PRESENT    - created, and no DROP comes after its last CREATE: it exists at the
//                end, so the pattern is checked.
//   REMOVED    - a DROP comes after its last CREATE: it does not exist at the end,
//                there is nothing left to grant, and that is not a violation.
//   UNANALYSED - a CREATE or DROP FUNCTION appears somewhere this scan does not
//                parse (dynamic SQL inside a dollar-quoted body), or a file cannot
//                be read. Not analysed is not clean: it fails with exit 2. A
//                construct nobody looked at must not read as a green check.
//
// The limits - file ordering, the precision of a function's identity, the schema
// scope, and the privilege type - are written out in
// docs/governance/GUARD_FINGERPRINTS.md, next to the cases this does not cover.
//
// The rule: for each function present at the end, if any DROP precedes its LAST
// creation in the baseline, a REVOKE naming that function must come at or after
// that creation - in the same file after the CREATE, or in a later migration. The
// revoke must name PUBLIC: DROP resets to the PUBLIC default, not to anon. A
// revoke before the drop does not count.
//
// usage: node scripts/db/check-drop-function-revoke-pattern.mjs [--selftest]
// exit: 0 no pattern found · 1 the pattern is present · 2 cannot check
import {
  readdirSync,
  readFileSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  writeFileSync,
  rmSync,
  symlinkSync,
} from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { tmpdir } from "node:os";
import { createHash } from "node:crypto";
import { spawnSync } from "node:child_process";
import {
  annotate,
  classifySqlEntries,
  readText,
  selftestResult,
  verdict,
} from "./gate-contract.mjs";

const GATE = "drop-function-revoke-pattern";

const HERE = dirname(fileURLToPath(import.meta.url));
const DIR = process.env.MIGRATIONS_DIR ?? "supabase/migrations";
const NAME = "(?:public\\.|private\\.)?([\\w]+)";
const UNANALYSED_BASELINE =
  process.env.UNANALYSED_BASELINE ?? join(HERE, "unanalysed-baseline.txt");
// A cap, because an exception list grows by itself if nobody stops it. When this
// is hit the answer is a better parser, not another line.
const MAX_UNANALYSED = 5;
// The baseline's own sha256. Editing unanalysed-baseline.txt therefore takes two
// files in one commit, which is a deliberate change somebody reviews - not a line
// added in passing.
const BASELINE_SHA256 =
  "4212eb503882c1f4f61f7ec4a48d34e4118c931f53bf85facf2f8f54350a7e55";
const sha256 = (p) =>
  createHash("sha256")
    .update(readFileSync(p, "utf8").replace(/\r\n/g, "\n"), "utf8")
    .digest("hex");

// Strip what is not SQL, so a revoke in a comment is not a revoke and a revoke
// inside a function body is not one either. With keepDollar the dollar-quoted
// blocks stay, which is how a construct inside a body gets noticed instead of
// silently disappearing.
function stripNoise(sql, keepDollar = false, keepStrings = false) {
  let out = "";
  let i = 0;
  const n = sql.length;
  while (i < n) {
    const c = sql[i];
    if (c === "-" && sql[i + 1] === "-") {
      const j = sql.indexOf("\n", i);
      i = j < 0 ? n : j;
      continue;
    }
    if (c === "/" && sql[i + 1] === "*") {
      const j = sql.indexOf("*/", i + 2);
      i = j < 0 ? n : j + 2;
      out += " ";
      continue;
    }
    if (c === "'") {
      const start = i;
      i += 1;
      while (i < n) {
        if (sql[i] === "'") {
          if (sql[i + 1] === "'") {
            i += 2;
            continue;
          }
          i += 1;
          break;
        }
        i += 1;
      }
      // with keepStrings the literal stays, so a CREATE inside dynamic SQL is seen
      // and reported as unanalysed instead of vanishing with the string
      out += keepStrings ? sql.slice(start, i) : " ";
      continue;
    }
    if (c === "$" && !keepDollar) {
      const m = /^\$[A-Za-z_0-9]*\$/.exec(sql.slice(i));
      if (m) {
        const tag = m[0];
        const j = sql.indexOf(tag, i + tag.length);
        i = j < 0 ? n : j + tag.length;
        out += " ";
        continue;
      }
    }
    out += c;
    i += 1;
  }
  return out;
}

const count = (text, re) => (text.match(re) ?? []).length;
const CREATE_RE = /CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\b/gi;
const DROP_RE = /DROP\s+FUNCTION\b/gi;

function scan(files) {
  const creates = new Map(); // name -> {file, at} (last one wins)
  const drops = new Map(); // name -> [{file, at}]
  const revokes = new Map(); // name -> [{file, at}] - only revokes FROM public
  const blankets = []; // REVOKE ... ON ALL FUNCTIONS IN SCHEMA <s> FROM public
  const readErrors = []; // file -> message
  const unanalysed = []; // {file, what, count}
  const push = (m, k, v) => (m.get(k) ?? m.set(k, []).get(k)).push(v);
  const ON = "(?:FUNCTION|ROUTINE)"; // ON ROUTINE is the same thing in SQL
  for (const p of files) {
    let raw;
    try {
      raw = readFileSync(p, "utf8");
    } catch (e) {
      readErrors.push({ file: p, message: e.message });
      continue;
    }
    const cleaned = stripNoise(raw);
    const withBodies = stripNoise(raw, true, true);
    // a CREATE or DROP that exists in the file but not in the analysed text lives
    // inside a dollar-quoted body: this scan did not look at it
    for (const [re, what] of [
      [CREATE_RE, "CREATE FUNCTION"],
      [DROP_RE, "DROP FUNCTION"],
    ]) {
      const missing = count(withBodies, re) - count(cleaned, re);
      if (missing > 0) unanalysed.push({ file: p, what, count: missing });
    }
    for (const m of cleaned.matchAll(
      new RegExp(
        `CREATE\\s+(?:OR\\s+REPLACE\\s+)?FUNCTION\\s+${NAME}\\s*\\(`,
        "gi",
      ),
    )) {
      creates.set(m[1].toLowerCase(), { file: p, at: m.index });
    }
    for (const m of cleaned.matchAll(
      new RegExp(`DROP\\s+FUNCTION\\s+(?:IF\\s+EXISTS\\s+)?${NAME}`, "gi"),
    )) {
      push(drops, m[1].toLowerCase(), { file: p, at: m.index });
    }
    // FROM public, or a list containing public. FROM anon alone does not remove the
    // PUBLIC default, and that is the mistake this whole file exists for.
    for (const m of cleaned.matchAll(
      new RegExp(
        `REVOKE\\s+[^;]*?\\s+ON\\s+${ON}\\s+${NAME}[^;]*?\\bFROM\\b[^;]*?\\bPUBLIC\\b`,
        "gi",
      ),
    )) {
      push(revokes, m[1].toLowerCase(), { file: p, at: m.index });
    }
    for (const m of cleaned.matchAll(
      new RegExp(
        `REVOKE\\s+[^;]*?\\s+ON\\s+ALL\\s+(?:FUNCTIONS|ROUTINES)\\s+IN\\s+SCHEMA\\s+(\\w+)[^;]*?\\bFROM\\b[^;]*?\\bPUBLIC\\b`,
        "gi",
      ),
    )) {
      blankets.push({ file: p, at: m.index, schema: m[1].toLowerCase() });
    }
  }
  return { creates, drops, revokes, blankets, readErrors, unanalysed };
}

// [{name, createdIn, droppedIn}] - the functions present at the end where the
// pattern is present; plus the ones that ended up removed, reported separately
function pattern(files) {
  const { creates, drops, revokes, blankets } = scan(files);
  const bad = [];
  const removed = [];
  const after = (x, c) => x.file > c.file || (x.file === c.file && x.at > c.at);
  for (const [name, c] of creates) {
    const ds = (drops.get(name) ?? []).filter(
      (d) => d.file < c.file || (d.file === c.file && d.at < c.at),
    );
    if (!ds.length) continue; // created and never dropped: CREATE OR REPLACE keeps the ACL
    // a drop after the last create means it does not exist at the end: nothing to grant
    const later = (drops.get(name) ?? []).filter((d) => after(d, c));
    if (later.length) {
      removed.push({
        name,
        createdIn: c.file,
        droppedIn: [...new Set(later.map((d) => d.file))],
      });
      continue;
    }
    const rs = (revokes.get(name) ?? []).filter((r) => after(r, c));
    if (rs.length) continue;
    // a blanket revoke over the schema covers every function that exists at that
    // point, so one at or after the create covers this one
    const bl = blankets.filter((b) => after(b, c) && b.schema === "public");
    if (bl.length) continue;
    bad.push({
      name,
      createdIn: c.file,
      droppedIn: [...new Set(ds.map((d) => d.file))],
    });
  }
  return {
    bad: bad.sort((a, b) => a.name.localeCompare(b.name)),
    removed: removed.sort((a, b) => a.name.localeCompare(b.name)),
  };
}

// one entry point for the real directory and for the fixtures, so the scope and
// read-failure cases below exercise the same code the gate runs.
//
// Every problem this run has goes into one of two buckets and the code is computed
// once, at the end. An earlier version returned early from the baseline checks,
// which threw away a pattern it had already found: a missing exception list made a
// proven DROP+CREATE report "cannot check" and the finding disappeared.
function evaluate(
  dir,
  { baselinePath = UNANALYSED_BASELINE, pinnedSha = BASELINE_SHA256 } = {},
) {
  const cannotCheck = [];
  const inventory = classifySqlEntries(dir);
  cannotCheck.push(...inventory.cannotCheck);
  const files = inventory.files.map((f) => join(dir, f));
  if (!files.length)
    cannotCheck.push(
      `no .sql files in ${dir} - a gate that checked nothing is not a gate`,
    );

  const { readErrors, unanalysed } = scan(files);
  const { bad, removed } = pattern(files);

  // a construct this scan cannot parse is not clean. The only exception is a file
  // listed by sha256 in unanalysed-baseline.txt with its reason written next to
  // it, and editing that file takes the exception away.
  const grandfathered = new Map();
  let baselineUsable = true;
  if (pinnedSha && pinnedSha !== "PINNED") {
    if (!existsSync(baselinePath)) {
      cannotCheck.push(
        `${baselinePath} is missing; the pinned hash in this script says it should exist. Nothing can be grandfathered until it is back.`,
      );
      baselineUsable = false;
    } else {
      let actual = null;
      try {
        actual = sha256(baselinePath);
      } catch (e) {
        cannotCheck.push(`cannot read ${baselinePath}: ${e.message}`);
        baselineUsable = false;
      }
      if (baselineUsable && actual !== pinnedSha) {
        cannotCheck.push(
          `${baselinePath} changed (pinned ${pinnedSha.slice(0, 12)}, now ${String(actual).slice(0, 12)}). An exception list is edited on purpose: update BASELINE_SHA256 in this script in the same commit and say why in the message.`,
        );
        baselineUsable = false;
      }
    }
  }
  if (baselineUsable && existsSync(baselinePath)) {
    const baselineText = readText(baselinePath);
    if (!baselineText.ok) {
      cannotCheck.push(`cannot read ${baselinePath}: ${baselineText.error}`);
      baselineUsable = false;
    } else {
      for (const line of baselineText.text.split("\n")) {
        const t = line.trim();
        if (!t || t.startsWith("#")) continue;
        const f = line.split("\t");
        const [hash, path, addedBy, reason] = f;
        if (
          f.length !== 4 ||
          !/^[0-9a-f]{64}$/.test(hash ?? "") ||
          !path ||
          !addedBy ||
          !reason
        ) {
          cannotCheck.push(
            `${baselinePath} has a line without four tab-separated fields (sha256, path, added-by, reason): ${t}`,
          );
          baselineUsable = false;
          break;
        }
        if (reason.trim().length < 10) {
          cannotCheck.push(
            `${baselinePath}: the reason for ${path} is too short to be a reason: "${reason}"`,
          );
          baselineUsable = false;
          break;
        }
        grandfathered.set(path, hash);
      }
      if (baselineUsable && grandfathered.size > MAX_UNANALYSED) {
        cannotCheck.push(
          `${baselinePath} has ${grandfathered.size} entries, over the cap of ${MAX_UNANALYSED}. An exception list that keeps growing is a parser that needs work, not a list that needs lines.`,
        );
        baselineUsable = false;
      }
    }
  }

  const known = [];
  const unknown = [];
  for (const u of unanalysed) {
    const h = baselineUsable ? grandfathered.get(u.file) : null;
    let current = null;
    try {
      current = sha256(u.file);
    } catch {
      current = null;
    }
    if (h && h === current) known.push(u);
    else unknown.push(u);
  }
  for (const r of readErrors)
    cannotCheck.push(`${r.file}: ${r.message}`);
  for (const u of unknown)
    cannotCheck.push(
      `${u.file} has ${u.count} ${u.what} statement(s) inside a dollar-quoted body - this scan does not parse them`,
    );

  // A proven violation is not hidden by a file this run could not read, and a
  // file it could not read is not hidden by a violation: both are reported, and
  // the code says the stronger thing that is true (docs/governance/GATE_CONTRACT.md).
  const code = bad.length ? 1 : cannotCheck.length ? 2 : 0;
  return {
    code,
    bad,
    removed,
    readErrors,
    unanalysed: unknown,
    known,
    files,
    dirs: inventory.dirs,
    cannotCheck,
  };
}

function selftest() {
  const dir = mkdtempSync(join(tmpdir(), "droprev-"));
  const mig = join(dir, "m");
  mkdirSync(mig, { recursive: true });
  const clear = () => {
    // rmSync, not writeFileSync(""): one fixture is a directory whose name ends in
    // .sql, and leaving it behind made every later case look unreadable
    for (const f of readdirSync(mig))
      rmSync(join(mig, f), { recursive: true, force: true });
  };
  const write = (n, body) => writeFileSync(join(mig, n), body);
  const fn = (sig) =>
    `create or replace function public.${sig} returns void as $f$ begin end $f$;\n`;
  const cases = [
    // [name, files, expected exit, expected violating names]
    [
      "drop + create with a revoke passes",
      [
        [
          "20260101000000_a.sql",
          `drop function if exists public.f(uuid);\n${fn("f(a uuid)")}revoke all on function public.f(uuid) from public, anon;\n`,
        ],
      ],
      0,
      [],
    ],
    [
      "drop + create without a revoke is rejected",
      [
        [
          "20260101000000_a.sql",
          `drop function if exists public.f(uuid);\n${fn("f(a uuid)")}`,
        ],
      ],
      1,
      ["f"],
    ],
    [
      "the rejection names the right function",
      [
        [
          "20260101000000_a.sql",
          `drop function if exists public.alpha(uuid);\n${fn("alpha(a uuid)")}\ndrop function if exists public.beta(uuid);\n${fn("beta(a uuid)")}\nrevoke all on function public.beta(uuid) from public;\n`,
        ],
      ],
      1,
      ["alpha"],
    ],
    [
      "drop only, never re-created, passes",
      [["20260101000000_a.sql", "drop function if exists public.f(uuid);\n"]],
      0,
      [],
    ],
    [
      "create or replace only, passes",
      [["20260101000000_a.sql", fn("f(a uuid)")]],
      0,
      [],
    ],
    [
      "a revoke in a later migration passes",
      [
        [
          "20260101000000_a.sql",
          `drop function if exists public.f(uuid);\n${fn("f(a uuid)")}`,
        ],
        [
          "20260102000000_b.sql",
          "revoke all on function public.f(uuid) from public;\n",
        ],
      ],
      0,
      [],
    ],
    [
      "a revoke before the drop does not count",
      [
        [
          "20260101000000_a.sql",
          `revoke all on function public.f(uuid) from public;\ndrop function if exists public.f(uuid);\n${fn("f(a uuid)")}`,
        ],
      ],
      1,
      ["f"],
    ],
    [
      "a revoke inside a comment does not count",
      [
        [
          "20260101000000_a.sql",
          `drop function if exists public.f(uuid);\n${fn("f(a uuid)")}-- revoke all on function public.f(uuid) from public;\n`,
        ],
      ],
      1,
      ["f"],
    ],
    [
      "a revoke from anon only does not count",
      [
        [
          "20260101000000_a.sql",
          `drop function if exists public.f(uuid);\n${fn("f(a uuid)")}revoke all on function public.f(uuid) from anon;\n`,
        ],
      ],
      1,
      ["f"],
    ],
    [
      "ON ROUTINE is accepted",
      [
        [
          "20260101000000_a.sql",
          `drop function if exists public.f(uuid);\n${fn("f(a uuid)")}revoke all on routine public.f(uuid) from public, anon;\n`,
        ],
      ],
      0,
      [],
    ],
    [
      "a blanket revoke over the schema after the create is accepted",
      [
        [
          "20260101000000_a.sql",
          `drop function if exists public.f(uuid);\n${fn("f(a uuid)")}revoke execute on all functions in schema public from public;\n`,
        ],
      ],
      0,
      [],
    ],
    [
      "a function dropped again after its last create is REMOVED, not a violation",
      [
        [
          "20260101000000_a.sql",
          `drop function if exists public.f(uuid);\n${fn("f(a uuid)")}`,
        ],
        ["20260102000000_b.sql", "drop function if exists public.f(uuid);\n"],
      ],
      0,
      [],
    ],
    [
      "a create inside a dollar-quoted body is UNANALYSED, not clean",
      [
        [
          "20260101000000_a.sql",
          `do $do$ begin execute 'create function public.g() returns void as $g$ begin end $g$'; end $do$;\n`,
        ],
      ],
      2,
      [],
    ],
    [
      "a pattern is not hidden by an unreadable file next to it (1, not 2)",
      [
        [
          "20260101000000_a.sql",
          `drop function if exists public.f(uuid);\n${fn("f(a uuid)")}`,
        ],
        ["20260199000000_broken.sql", "UNREADABLE"],
      ],
      1,
      ["f"],
    ],
    [
      "an unreadable file is a read failure, not a clean run",
      [
        ["20260101000000_a.sql", fn("f(a uuid)")],
        ["20260199000000_broken.sql", "UNREADABLE"],
      ],
      2,
      [],
    ],
    [
      "a directory whose name ends in .sql is a note, not a scan",
      [
        ["20260101000000_a.sql", fn("f(a uuid)")],
        ["20260199000000_dir.sql", null],
      ],
      0,
      [],
    ],
    [
      "an unanalysed construct listed in the baseline by sha256 is grandfathered",
      [
        [
          "20260101000000_a.sql",
          `do $do$ begin execute 'create function public.g() returns void as $g$ begin end $g$'; end $do$;\n`,
        ],
      ],
      0,
      [],
      (f) => {
        const content = `${sha256(f)}\t${f}\tInstinct 2026-12-31\tfixture for the grandfathering path\n`;
        return {
          content,
          pinned: sha256(join(dir, "unanalysed-baseline.txt")),
        };
      },
    ],
    [
      "the same construct fails once the file is edited after being listed",
      [
        [
          "20260101000000_a.sql",
          `do $do$ begin execute 'create function public.g() returns void as $g$ begin end $g$'; end $do$;\n`,
        ],
      ],
      2,
      [],
      () => {
        const content = `${"0".repeat(64)}\tsupabase/migrations/20260101000000_a.sql\tInstinct 2026-12-31\tlisted, then the file was edited\n`;
        return {
          content,
          pinned: sha256(join(dir, "unanalysed-baseline.txt")),
        };
      },
    ],
    [
      "a baseline line without a reason is rejected",
      [["20260101000000_a.sql", fn("f(a uuid)")]],
      2,
      [],
      () => ({
        content: `${"a".repeat(64)}\tsupabase/migrations/20260101000000_a.sql\tInstinct 2026-12-31\tshort\n`,
      }),
    ],
    [
      "a baseline over the cap is rejected",
      [["20260101000000_a.sql", fn("f(a uuid)")]],
      2,
      [],
      () => ({
        content: Array.from(
          { length: 6 },
          (_, i) =>
            `${"b".repeat(64)}\tsupabase/migrations/2026010${i}000000_x.sql\tInstinct 2026-12-31\tentry number ${i}\n`,
        ).join(""),
      }),
    ],
    [
      "an entry that cannot be stat'ed cannot be checked",
      [
        ["20260101000000_a.sql", fn("f(a uuid)")],
        ["20260199000000_dangling.sql", "DANGLING"],
      ],
      2,
      [],
    ],
    [
      "a pattern is not hidden by an unusable exception list (1, not 2)",
      [
        [
          "20260101000000_a.sql",
          `drop function if exists public.f(uuid);\n${fn("f(a uuid)")}`,
        ],
      ],
      1,
      ["f"],
      () => ({
        content: `${"a".repeat(64)}\tsupabase/migrations/20260101000000_a.sql\tno-reason-field\n`,
      }),
    ],
    ["an empty migrations directory fails (exit 2)", [], 2, []],
    ["a missing migrations directory fails (exit 2)", null, 2, []],
  ];
  let failed = 0;
  for (const [name, files, wantCode, wantNames, baselineFor] of cases) {
    clear();
    let target = mig;
    if (files === null) {
      target = join(dir, "does-not-exist");
    } else if (!files.length) {
      target = join(dir, `empty-${Math.random().toString(16).slice(2)}`);
      mkdirSync(target, { recursive: true });
    } else {
      for (const [n, body] of files) {
        if (body === null) {
          // a directory whose name ends in .sql: readdirSync lists it, readFileSync
          // fails on it. That is the unreadable-input case, for real.
          mkdirSync(join(mig, n), { recursive: true });
        } else if (body === "UNREADABLE") {
          // a real file the gate cannot open: the read-failure case
          write(n, "select 1;\n");
          spawnSync("chmod", ["000", join(mig, n)], { encoding: "utf8" });
        } else if (body === "DANGLING") {
          // listed by readdir, and stat cannot follow it: the entry the gate can
          // neither count nor clear
          symlinkSync(join(mig, "gone.sql"), join(mig, n));
        } else {
          write(n, body);
        }
      }
    }
    const bp = join(dir, "unanalysed-baseline.txt");
    const built = baselineFor
      ? baselineFor(join(mig, files?.[0]?.[0] ?? "x"))
      : null;
    writeFileSync(bp, built?.content ?? "");
    const r = evaluate(target, {
      baselinePath: bp,
      // the pin is the baseline's own hash, taken after it is written
      pinnedSha: built ? sha256(bp) : null,
    });
    const gotNames = (r.bad ?? []).map((b) => b.name).sort();
    const namesOk =
      JSON.stringify(gotNames) === JSON.stringify([...wantNames].sort());
    const ok = r.code === wantCode && namesOk;
    if (!ok) failed += 1;
    console.log(
      `${ok ? "PASS" : "FAIL"}  ${name} — expected exit ${wantCode} ${wantNames.length ? `on ${wantNames.join(",")}` : ""}, got exit ${r.code} ${gotNames.length ? `on ${gotNames.join(",")}` : ""}`,
    );
    if (!ok && r.reason) console.log(`        reason: ${r.reason}`);
  }
  // ---- the summary write: a record that cannot be written is not a clean run ---
  // finish() decides the exit code after the summary is written, so these two run
  // the gate as a process instead of calling evaluate().
  const summaryCases = [
    [
      "an unwritable summary turns a clean verdict into 2",
      fn("f(a uuid)"),
      2,
    ],
    [
      "an unwritable summary does not hide a pattern",
      `drop function if exists public.f(uuid);\n${fn("f(a uuid)")}`,
      1,
    ],
  ];
  for (const [name, body, want] of summaryCases) {
    const d = mkdtempSync(join(dir, "s-"));
    writeFileSync(join(d, "20260101000000_a.sql"), body);
    const r = spawnSync(process.execPath, [fileURLToPath(import.meta.url)], {
      encoding: "utf8",
      env: {
        ...process.env,
        GATE_SELFTEST: "1",
        MIGRATIONS_DIR: d,
        GITHUB_STEP_SUMMARY: d,
      },
    });
    const out = `${r.stdout ?? ""}\n${r.stderr ?? ""}`;
    const ok = r.status === want && out.includes("cannot append to GITHUB_STEP_SUMMARY");
    if (!ok) failed += 1;
    console.log(
      `${ok ? "PASS" : "FAIL"}  ${name} — expected exit ${want}, got ${r.status}`,
    );
    if (!ok) for (const line of out.trimEnd().split("\n")) console.log(`    ${line}`);
    rmSync(d, { recursive: true, force: true });
  }
  // The last two entries of `cases` are entry conditions, not pattern cases: they
  // ask whether the gate can look at its input at all.
  const scopeNames = new Set([
    "an empty migrations directory fails (exit 2)",
    "a missing migrations directory fails (exit 2)",
  ]);
  const scope = cases.filter((c) => scopeNames.has(c[0])).length;
  selftestResult({
    name: GATE,
    cases: cases.length - scope + summaryCases.length,
    scope,
    failed,
  });
}

if (process.argv.includes("--selftest")) selftest();

const { bad, removed, known, files, dirs, cannotCheck } = evaluate(DIR);

const violation = (bad ?? []).map(
  (b) =>
    `${b.name} - created in ${b.createdIn}, dropped in ${b.droppedIn.join(", ")}: dropped and re-created with no REVOKE from PUBLIC after the CREATE. Add: revoke all on function ${b.name}(...) from public, anon;`,
);
const note = [
  ...(known ?? []).map(
    (k) =>
      `${k.file} has ${k.count} ${k.what} this scan does not parse, grandfathered in unanalysed-baseline.txt by sha256 - editing that file takes the exception away`,
  ),
  ...(removed ?? []).map(
    (r) =>
      `${r.name} was dropped after its last create in ${r.droppedIn.join(", ")} - removed, not a violation`,
  ),
  ...(dirs ?? []).map(
    (d) =>
      `${join(DIR, d)} is a directory whose name ends in .sql: nothing applies it and this scan does not read it. Not a migration, and not scanned.`,
  ),
];
const facts = [
  `${files?.length ?? 0} migration(s) scanned`,
  "text pattern only; the database's proacl is not read here",
  `${bad?.length ?? 0} DROP+CREATE site(s) with no following REVOKE`,
  `${removed?.length ?? 0} function(s) removed by a later DROP (not a violation)`,
];

if (violation.length) {
  console.error(
    `PATTERN PRESENT: ${violation.length} function(s) are dropped and re-created with no REVOKE from PUBLIC after the CREATE:`,
  );
  for (const v of violation)
    annotate("error", "DROP+CREATE with no following REVOKE", v);
  console.error(
    "\nThis says the pattern is missing, not that the privileges are safe. To prove the privileges,",
  );
  console.error(
    "build from scratch and read proacl for these functions - this gate cannot do that.",
  );
}
if (!violation.length && !cannotCheck.length)
  console.log(
    `OK: no DROP+CREATE site without a following REVOKE in ${files.length} migrations (text pattern only; proacl is not measured here)`,
  );
verdict({
  name: GATE,
  title: "Drop function revoke pattern",
  facts,
  note,
  violation,
  cannotCheck,
});
