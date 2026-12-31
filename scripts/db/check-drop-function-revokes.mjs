#!/usr/bin/env node
// Gate: dropping and re-creating a function resets its privileges to the Postgres
// default, which is EXECUTE to PUBLIC. A migration that does it must re-revoke.
//
// DROP + CREATE is a new object: the ACL of the old one does not follow it. So a
// migration that drops a function to change its signature or return type silently
// undoes 20261204089000_revoke_public_execute.sql for that function - the function
// comes back callable by anon. CREATE OR REPLACE does not do this: it keeps the
// ACL. The distinction is invisible in the diff and the migration looks correct.
//
// Measured on a clean build, 2026-12-31 (reported): get_inventory_valuation_mv and
// get_sales_summary_mv were postgres, authenticated, service_role before the
// package and =X/postgres (PUBLIC) after it, from 20261231220000_cost_precision
// and 20270101000000_mvss. Nobody intended it.
//
// The rule: for each function, if any DROP precedes its LAST creation in the
// baseline, a REVOKE naming that function must come at or after that creation -
// in the same file after the CREATE, or in any later migration. A function that is
// dropped and never re-created is not checked: there is nothing left to grant.
//
// Measured on main@968946d1 before writing this: 7 files carry a DROP FUNCTION
// statement (10 statements, 8 functions), 2 functions are re-created, and both
// re-revoke. Zero violations, so this gate starts green and only bites on new work.
//
// usage: node scripts/db/check-drop-function-revokes.mjs [--selftest]
// exit: 0 clean · 1 a re-created function was not re-revoked · 2 cannot check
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
  const creates = new Map(); // name -> {file, at}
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

function violations(files) {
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
  return out;
}

function selftest() {
  const dir = mkdtempSync(join(tmpdir(), "droprev-"));
  const mig = join(dir, "m");
  mkdirSync(mig, { recursive: true });
  const w = (n, body) => writeFileSync(join(mig, n), body);
  const files = () =>
    readdirSync(mig)
      .filter((f) => f.endsWith(".sql"))
      .sort()
      .map((f) => join(mig, f));
  const cases = [
    [
      "drop + create with a revoke passes",
      [
        [
          "20260101000000_a.sql",
          "drop function if exists public.f(uuid);\ncreate or replace function public.f(a uuid) returns void as $f$ begin end $f$;\nrevoke all on function public.f(uuid) from public, anon;\n",
        ],
      ],
      0,
    ],
    [
      "drop + create without a revoke fails",
      [
        [
          "20260101000000_a.sql",
          "drop function if exists public.f(uuid);\ncreate or replace function public.f(a uuid) returns void as $f$ begin end $f$;\n",
        ],
      ],
      1,
    ],
    [
      "drop only, never re-created, passes",
      [["20260101000000_a.sql", "drop function if exists public.f(uuid);\n"]],
      0,
    ],
    [
      "create or replace only, passes",
      [
        [
          "20260101000000_a.sql",
          "create or replace function public.f(a uuid) returns void as $f$ begin end $f$;\n",
        ],
      ],
      0,
    ],
    [
      "a revoke in a later migration passes",
      [
        [
          "20260101000000_a.sql",
          "drop function if exists public.f(uuid);\ncreate or replace function public.f(a uuid) returns void as $f$ begin end $f$;\n",
        ],
        [
          "20260102000000_b.sql",
          "revoke all on function public.f(uuid) from public;\n",
        ],
      ],
      0,
    ],
    [
      "a revoke before the drop does not count",
      [
        [
          "20260101000000_a.sql",
          "revoke all on function public.f(uuid) from public;\ndrop function if exists public.f(uuid);\ncreate or replace function public.f(a uuid) returns void as $f$ begin end $f$;\n",
        ],
      ],
      1,
    ],
  ];
  let failed = 0;
  for (const [name, setup, want] of cases) {
    for (const f of readdirSync(mig)) writeFileSync(join(mig, f), "");
    for (const [n, body] of setup) w(n, body);
    const got = violations(files()).length ? 1 : 0;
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

if (process.argv.includes("--selftest")) selftest();

if (!existsSync(DIR)) {
  console.error(
    `FAIL: cannot read ${DIR} — a gate that checked nothing is not a gate`,
  );
  process.exit(2);
}
const files = readdirSync(DIR)
  .filter((f) => f.endsWith(".sql"))
  .sort()
  .map((f) => join(DIR, f));
if (!files.length) {
  console.error(`FAIL: no .sql files in ${DIR}`);
  process.exit(2);
}
const bad = violations(files);
const summary = process.env.GITHUB_STEP_SUMMARY;
if (summary) {
  appendFileSync(
    summary,
    [
      "## Drop function revokes",
      "",
      `- ${files.length} migrations scanned`,
      `- ${bad.length} re-created function(s) without a revoke`,
      "",
      bad.length ? "**FAILED**" : "**OK**",
      "",
    ].join("\n") + "\n",
  );
}
if (bad.length) {
  console.error(
    `FAIL: ${bad.length} function(s) dropped and re-created without a REVOKE after the CREATE:`,
  );
  for (const b of bad) {
    console.error(
      `  ${b.name} — created in ${b.createdIn}, dropped in ${b.droppedIn.join(", ")}`,
    );
    console.error(
      `::error title=Re-created function keeps PUBLIC execute::${b.name} (${b.createdIn}) was dropped and re-created without a revoke. DROP + CREATE resets privileges to PUBLIC execute. Add: revoke all on function ${b.name}(...) from public, anon;`,
    );
  }
  console.error(
    "\nCREATE OR REPLACE keeps the ACL; DROP + CREATE does not. Add the revoke after the create, or",
  );
  console.error("in a later migration in the same package.");
  process.exit(1);
}
console.log(
  `OK: no function is dropped and re-created without a revoke (${files.length} migrations scanned)`,
);
