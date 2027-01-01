#!/usr/bin/env node
// Compares two live databases and fails on any difference that is not declared below.
//
// Why this replaces the harness text comparison: the old gate compared a hand-written copy of
// the schema (supabase/tests/harness/*.sql) with the text of the migrations. It could be right
// and still tell you nothing, because the copy was not what the tests ran on, and because two
// hand-written bodies can match each other and both be wrong. This gate compares databases: the
// one CI builds with the Supabase CLI and the one the local runner builds from the same
// migrations. If they differ, a local green and a CI green do not mean the same thing.
//
//   node scripts/audits/check-schema-fingerprint.mjs --a "$CI_DB_URL" --b "$LOCAL_DB_URL"
//
// Exit 0 when the two agree (declared differences reported), 1 when something differs, 2 when a
// database cannot be read.

import { execFileSync } from "node:child_process";

const args = process.argv.slice(2);
const opt = (name) => {
  const i = args.indexOf(`--${name}`);
  return i === -1 ? null : args[i + 1];
};
const a = opt("a");
const b = opt("b");
const psql = opt("psql") || process.env.PSQL || "psql";

if (!a || !b) {
  console.error(
    "usage: node scripts/audits/check-schema-fingerprint.mjs --a <db-url> --b <db-url>",
  );
  process.exit(2);
}

// Differences that come from the server, not from the migrations. Each one says what it is and
// why it cannot match. A new line here is a decision, not a convenience.
const DECLARED = [
  {
    kind: "function",
    name: "cron.schedule",
    reason: "pg_cron is a Supabase extension; the local server has a stub",
  },
  {
    kind: "function",
    name: "cron.unschedule",
    reason: "pg_cron is a Supabase extension; the local server has a stub",
  },
  {
    kind: "table",
    name: "storage.*",
    reason: "storage is created by Supabase, not by the migrations",
  },
  {
    kind: "table",
    name: "auth.*",
    reason: "auth is created by Supabase, not by the migrations",
  },
];

const q = (url, sql) =>
  execFileSync(psql, [url, "-Atc", sql], {
    encoding: "utf8",
    maxBuffer: 256 * 1024 * 1024,
  })
    .split("\n")
    .filter(Boolean);

// Functions: the body is compared as md5(prosrc), the same measure everywhere, and the signature
// is part of the key so an overload cannot hide behind its twin.
const FUNCTIONS = `
  select n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')'
         || ' md5=' || md5(p.prosrc)
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'private')
   order by 1`;

const TABLES = `
  select table_schema || '.' || table_name || '.' || column_name || ' ' || data_type
         || ' ' || is_nullable || ' ' || coalesce(column_default, '-')
    from information_schema.columns
   where table_schema in ('public', 'private')
   order by 1`;

const POLICIES = `
  select schemaname || '.' || tablename || ' ' || policyname || ' ' || cmd || ' ' || permissive
         || ' ' || array_to_string(roles, ',') || ' ' || coalesce(qual, '-') || ' ' || coalesce(with_check, '-')
    from pg_policies
   where schemaname in ('public', 'private')
   order by 1`;

const TRIGGERS = `
  select n.nspname || '.' || c.relname || ' ' || t.tgname || ' ' || p.proname
    from pg_trigger t
    join pg_class c on c.oid = t.tgrelid
    join pg_namespace n on n.oid = c.relnamespace
    join pg_proc p on p.oid = t.tgfoid
   where not t.tgisinternal and n.nspname in ('public', 'private')
   order by 1`;

const declared = (kind, line) =>
  DECLARED.find((d) => {
    if (d.kind !== kind) return false;
    if (d.name.endsWith("*")) return line.startsWith(d.name.slice(0, -1));
    return line.startsWith(d.name);
  });

const sections = [
  ["function", FUNCTIONS],
  ["table", TABLES],
  ["policy", POLICIES],
  ["trigger", TRIGGERS],
];

let differences = 0;
let declaredCount = 0;

for (const [kind, sql] of sections) {
  let left;
  let right;
  try {
    left = new Set(q(a, sql));
    right = new Set(q(b, sql));
  } catch (e) {
    console.error(
      `FAIL: could not read the ${kind} list from a database: ${e.message.split("\n")[0]}`,
    );
    process.exit(2);
  }
  const onlyA = [...left].filter((l) => !right.has(l));
  const onlyB = [...right].filter((l) => !left.has(l));
  for (const line of onlyA) {
    if (declared(kind, line)) {
      declaredCount += 1;
      continue;
    }
    console.error(`DIFF   only in A (${kind}): ${line}`);
    differences += 1;
  }
  for (const line of onlyB) {
    if (declared(kind, line)) {
      declaredCount += 1;
      continue;
    }
    console.error(`DIFF   only in B (${kind}): ${line}`);
    differences += 1;
  }
  console.log(
    `${kind}: A ${left.size}, B ${right.size}, differ ${onlyA.length + onlyB.length}`,
  );
}

console.log(`\ndeclared differences: ${declaredCount}`);
for (const d of DECLARED) console.log(`  ${d.kind} ${d.name}: ${d.reason}`);

if (differences) {
  console.error(
    `\nFAIL: ${differences} undeclared difference(s) between the two databases.`,
  );
  console.error(
    "A local green and a CI green that are built differently do not mean the same thing.",
  );
  process.exit(1);
}

console.log(
  "\nOK: the two databases agree on functions, tables, policies and triggers.",
);
