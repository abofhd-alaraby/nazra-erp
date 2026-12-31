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
// The reviewer measured this checker against synthetic inputs and found it both
// too loose and too tight: cases passed where the property did not hold, and cases
// were rejected where it did. That measurement was made against an earlier version
// of this file, so it does not describe this one - re-run those cases to get the
// current number. Four of the reported gaps are closed (2026-12-31):
//   - a revoke inside a comment or a string no longer counts: line comments, block
//     comments, strings and dollar-quoted blocks are stripped before the scan
//   - a revoke from anon only no longer counts: the revoke must name PUBLIC, which
//     is the whole point - DROP resets to the PUBLIC default, not to anon
//   - ON ROUTINE is accepted as ON FUNCTION
//   - REVOKE ... ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC at or after the
//     create satisfies it instead of being missed
// The selftest grew to 13 cases, one per behaviour above plus the earlier ones.
//
// Still open, on purpose - limits, not bugs waiting for a fix:
//   - a GRANT EXECUTE ... TO public after the revoke re-opens it, and this does not
//     see it
//   - a function created through dynamic SQL inside a DO block is never matched, so
//     it is treated as never created
//   - argument lists are still not compared: a revoke on one overload satisfies a
//     create of another
//
// The rule: for each function, if any DROP precedes its LAST creation in the
// baseline, a REVOKE naming that function must come at or after that creation - in
// the same file after the CREATE, or in a later migration. A revoke before the
// drop does not count. A function dropped and never re-created is not checked.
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
  appendFileSync,
} from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { tmpdir } from "node:os";

const HERE = dirname(fileURLToPath(import.meta.url));
const DIR = process.env.MIGRATIONS_DIR ?? "supabase/migrations";
const NAME = "(?:public\\.|private\\.)?([\\w]+)";

// strip what is not SQL: line comments, block comments, single-quoted strings and
// dollar-quoted blocks. A revoke inside a comment is not a revoke, and neither is
// one inside a function body that only runs if somebody calls it.
function stripNoise(sql) {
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
      out += " ";
      continue;
    }
    if (c === "$") {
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

function scan(files) {
  const creates = new Map(); // name -> {file, at} (last one wins)
  const drops = new Map(); // name -> [{file, at}]
  const revokes = new Map(); // name -> [{file, at}] - only revokes FROM public
  const blankets = []; // REVOKE ... ON ALL FUNCTIONS IN SCHEMA <s> FROM public
  const push = (m, k, v) => (m.get(k) ?? m.set(k, []).get(k)).push(v);
  const ON = "(?:FUNCTION|ROUTINE)"; // ON ROUTINE is the same thing in SQL
  for (const p of files) {
    const sql = stripNoise(readFileSync(p, "utf8"));
    for (const m of sql.matchAll(
      new RegExp(
        `CREATE\\s+(?:OR\\s+REPLACE\\s+)?FUNCTION\\s+${NAME}\\s*\\(`,
        "gi",
      ),
    )) {
      creates.set(m[1].toLowerCase(), { file: p, at: m.index });
    }
    for (const m of sql.matchAll(
      new RegExp(`DROP\\s+FUNCTION\\s+(?:IF\\s+EXISTS\\s+)?${NAME}`, "gi"),
    )) {
      push(drops, m[1].toLowerCase(), { file: p, at: m.index });
    }
    // FROM public, or a list containing public. FROM anon alone does not remove the
    // PUBLIC default, and that is the mistake this whole file exists for.
    for (const m of sql.matchAll(
      new RegExp(
        `REVOKE\\s+[^;]*?\\s+ON\\s+${ON}\\s+${NAME}[^;]*?\\bFROM\\b[^;]*?\\bPUBLIC\\b`,
        "gi",
      ),
    )) {
      push(revokes, m[1].toLowerCase(), { file: p, at: m.index });
    }
    for (const m of sql.matchAll(
      new RegExp(
        `REVOKE\\s+[^;]*?\\s+ON\\s+ALL\\s+(?:FUNCTIONS|ROUTINES)\\s+IN\\s+SCHEMA\\s+(\\w+)[^;]*?\\bFROM\\b[^;]*?\\bPUBLIC\\b`,
        "gi",
      ),
    )) {
      blankets.push({ file: p, at: m.index, schema: m[1].toLowerCase() });
    }
  }
  return { creates, drops, revokes, blankets };
}

// returns [{name, createdIn, droppedIn}] - the functions where the pattern is present
function pattern(files) {
  const { creates, drops, revokes, blankets } = scan(files);
  const out = [];
  const after = (x, c) => x.file > c.file || (x.file === c.file && x.at > c.at);
  for (const [name, c] of creates) {
    const ds = (drops.get(name) ?? []).filter(
      (d) => d.file < c.file || (d.file === c.file && d.at < c.at),
    );
    if (!ds.length) continue; // created and never dropped: CREATE OR REPLACE keeps the ACL
    const rs = (revokes.get(name) ?? []).filter((r) => after(r, c));
    // a blanket revoke over the schema covers every function that exists at that
    // point, so one at or after the create covers this one
    const bl = blankets.filter((b) => after(b, c) && b.schema === "public");
    if (!rs.length && !bl.length)
      out.push({
        name,
        createdIn: c.file,
        droppedIn: [...new Set(ds.map((d) => d.file))],
      });
  }
  return out.sort((a, b) => a.name.localeCompare(b.name));
}

// one entry point for the real directory and for the fixtures, so the scope cases
// below exercise the same code the gate runs
function evaluate(dir) {
  if (!existsSync(dir))
    return {
      code: 2,
      reason: `cannot read ${dir} - a gate that checked nothing is not a gate`,
    };
  const files = readdirSync(dir)
    .filter((f) => f.endsWith(".sql"))
    .sort()
    .map((f) => join(dir, f));
  if (!files.length)
    return {
      code: 2,
      reason: `no .sql files in ${dir} - a gate that checked nothing is not a gate`,
    };
  const bad = pattern(files);
  return { code: bad.length ? 1 : 0, bad, files };
}

function selftest() {
  const dir = mkdtempSync(join(tmpdir(), "droprev-"));
  const mig = join(dir, "m");
  mkdirSync(mig, { recursive: true });
  const clear = () => {
    for (const f of readdirSync(mig)) writeFileSync(join(mig, f), "");
  };
  const write = (n, body) => writeFileSync(join(mig, n), body);
  const fn = (sig, args) =>
    `create or replace function public.${sig} returns void as $f$ begin end $f$;\n`;
  const cases = [
    // [name, files, expected exit, expected function names]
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
    ["an empty migrations directory fails (exit 2)", [], 2, []],
    ["a missing migrations directory fails (exit 2)", null, 2, []],
  ];
  let failed = 0;
  for (const [name, files, wantCode, wantNames] of cases) {
    clear();
    let target = mig;
    if (files === null) {
      target = join(dir, "does-not-exist");
    } else if (!files.length) {
      // a real empty directory, not a directory full of empty files
      target = join(dir, `empty-${Math.random().toString(16).slice(2)}`);
      mkdirSync(target, { recursive: true });
    } else {
      for (const [n, body] of files) write(n, body);
    }
    const r = evaluate(target);
    const gotNames = (r.bad ?? []).map((b) => b.name).sort();
    const namesOk =
      JSON.stringify(gotNames) === JSON.stringify([...wantNames].sort());
    const ok = r.code === wantCode && namesOk;
    if (!ok) failed += 1;
    console.log(
      `${ok ? "PASS" : "FAIL"}  ${name} — expected exit ${wantCode} ${wantNames.length ? `on ${wantNames.join(",")}` : ""}, got exit ${r.code} ${gotNames.length ? `on ${gotNames.join(",")}` : ""}`,
    );
  }
  console.log(
    failed
      ? `SELFTEST FAILED: ${failed}/${cases.length}`
      : `SELFTEST OK: ${cases.length}/${cases.length}`,
  );
  process.exit(failed ? 1 : 0);
}

if (process.argv.includes("--selftest")) selftest();

const { code, reason, bad, files } = evaluate(DIR);
const summary = process.env.GITHUB_STEP_SUMMARY;
if (summary) {
  appendFileSync(
    summary,
    [
      "## Drop function revoke pattern",
      "",
      "- text pattern only; the database's proacl is not read here",
      `- ${files?.length ?? 0} migrations scanned`,
      `- ${bad?.length ?? 0} DROP+CREATE site(s) with no following REVOKE`,
      "",
      code ? "**FAILED**" : "**OK**",
      "",
    ].join("\n") + "\n",
  );
}
if (code === 2) {
  console.error(`FAIL: ${reason}`);
  process.exit(2);
}
if (code === 1) {
  console.error(
    `PATTERN PRESENT: ${bad.length} function(s) are dropped and re-created with no REVOKE after the CREATE:`,
  );
  for (const b of bad) {
    console.error(
      `  ${b.name} - created in ${b.createdIn}, dropped in ${b.droppedIn.join(", ")}`,
    );
    console.error(
      `::error title=DROP+CREATE with no following REVOKE::${b.name} (${b.createdIn}) is dropped and re-created with no revoke after the create. Add: revoke all on function ${b.name}(...) from public, anon;`,
    );
  }
  console.error(
    "\nThis says the pattern is missing, not that the privileges are safe. To prove the privileges,",
  );
  console.error(
    "build from scratch and read proacl for these functions - this gate cannot do that.",
  );
  process.exit(1);
}
console.log(
  `OK: no DROP+CREATE site without a following REVOKE in ${files.length} migrations (text pattern only; proacl is not measured here)`,
);
