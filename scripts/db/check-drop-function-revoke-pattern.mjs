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
// How far off it is, measured by the reviewer on synthetic inputs (2026-12-31):
// 11 cases passed with the property not satisfied, 2 were rejected with the
// property satisfied in the model. The text scope it analyses is narrower than
// the property its name describes. Known blind spots, from reading this file:
//   passes though PUBLIC still has EXECUTE:
//     - a revoke from anon only, with no revoke from public
//     - a revoke naming the same function with a different argument list (an
//       overload) - arguments are not compared
//     - a revoke inside a comment or a string literal - the scan does not strip
//       either
//     - a revoke inside a conditional branch that never runs
//     - a grant execute ... to public after the revoke
//     - a function created through dynamic SQL inside a DO block: never matched,
//       so treated as never created
//   rejects though PUBLIC lost EXECUTE:
//     - REVOKE ... ON ROUTINE instead of ON FUNCTION
//     - REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC after the
//       create - a blanket revoke is not recognised
//
// Why the pattern is worth rejecting anyway: DROP + CREATE is a new object, so its
// privileges reset to the Postgres default, EXECUTE to PUBLIC. CREATE OR REPLACE
// keeps the ACL. A migration that drops a function to change its signature or
// return type therefore brings it back callable by anon and silently undoes
// 20261204089000_revoke_public_execute.sql - and the diff looks correct, because
// the only visible change is the drop. This gate prevents that pattern; it does
// not prove the privileges that result.
//
// It reads files. It applies nothing, and it does not run any migration.
//
// TWO DIFFERENT MEASUREMENTS, KEPT APART:
//   1. A REPORTED ACL MEASUREMENT - not made by this file, not re-measured here.
//      On a clean build, get_inventory_valuation_mv and get_sales_summary_mv were
//      postgres, authenticated, service_role before the package and =X/postgres
//      (PUBLIC) after it. That is a statement about a database.
//   2. THIS CHECKER, reading files. In 20261231220000_cost_precision,
//      20270101000000_mvss and 20261231233000_mv_revival it finds a DROP followed
//      by a CREATE of the same function with no REVOKE after it - four functions,
//      each found when its file is scanned alone. That is a statement about text.
//      It is not evidence that a revoke ran, failed to run, or was ever reached.
// On main@968946d1 the pattern appears twice, and both files carry a revoke after
// the create (get_customer_statement, save_role_field_permissions), so this gate
// starts green there - which is also a statement about text.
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

function scan(files) {
  const creates = new Map(); // name -> {file, at} (last one wins)
  const drops = new Map(); // name -> [{file, at}]
  const revokes = new Map(); // name -> [{file, at}]
  const push = (m, k, v) => (m.get(k) ?? m.set(k, []).get(k)).push(v);
  for (const p of files) {
    const sql = readFileSync(p, "utf8");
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
    for (const m of sql.matchAll(
      new RegExp(`REVOKE\\s+[^;]*?\\s+ON\\s+FUNCTION\\s+${NAME}`, "gi"),
    )) {
      push(revokes, m[1].toLowerCase(), { file: p, at: m.index });
    }
  }
  return { creates, drops, revokes };
}

// returns [{name, createdIn, droppedIn}] - the functions where the pattern is present
function pattern(files) {
  const { creates, drops, revokes } = scan(files);
  const out = [];
  for (const [name, c] of creates) {
    const ds = (drops.get(name) ?? []).filter(
      (d) => d.file < c.file || (d.file === c.file && d.at < c.at),
    );
    if (!ds.length) continue; // created and never dropped: CREATE OR REPLACE keeps the ACL
    const rs = (revokes.get(name) ?? []).filter(
      (r) => r.file > c.file || (r.file === c.file && r.at > c.at),
    );
    if (!rs.length)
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
