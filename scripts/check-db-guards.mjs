#!/usr/bin/env node
/**
 * Database guard checks.
 *
 * Fails the build when a schema change opens a hole that RLS alone does not close:
 *   - a public table without row level security
 *   - a permissive policy (USING (true)) on a table that carries tenant_id
 *   - EXECUTE on a SECURITY DEFINER function for the anon role
 *   - SELECT on a public table granted to anon
 *
 * Usage:  DATABASE_URL=postgres://... node scripts/check-db-guards.mjs
 * Needs the `psql` client on PATH.
 */
import { execFileSync } from "node:child_process";

const url = process.env.DATABASE_URL;
if (!url) {
  console.error("DATABASE_URL is not set");
  process.exit(2);
}

const checks = [
  {
    name: "public tables without RLS",
    sql: `select c.relname from pg_class c
            join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity
           order by 1`,
  },
  {
    name: "permissive policies on tenant tables",
    sql: `select p.tablename || '.' || p.policyname
            from pg_policies p
            join information_schema.columns col
              on col.table_schema = 'public' and col.table_name = p.tablename and col.column_name = 'tenant_id'
           where p.schemaname = 'public'
             and (p.qual = 'true' or p.with_check = 'true')
             -- service_role bypasses RLS anyway; a policy aimed only at it is not a hole
             and not (p.roles = '{service_role}')
           order by 1`,
  },
  {
    name: "SECURITY DEFINER functions executable by anon",
    sql: `select p.proname from pg_proc p
            join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.prosecdef
             and has_function_privilege('anon', p.oid, 'EXECUTE')
           order by 1`,
  },
  {
    name: "public tables readable by anon",
    sql: `select table_name from information_schema.role_table_grants
           where grantee = 'anon' and table_schema = 'public' and privilege_type = 'SELECT'
           order by 1`,
  },
];

let failed = false;
for (const check of checks) {
  let out = "";
  try {
    out = execFileSync("psql", [url, "-At", "-c", check.sql], {
      encoding: "utf8",
    });
  } catch (err) {
    console.error(`could not run "${check.name}": ${err.message}`);
    process.exit(2);
  }
  const rows = out
    .split("\n")
    .map((line) => line.trim())
    .filter(Boolean);
  if (rows.length > 0) {
    failed = true;
    console.error(`FAIL ${check.name}`);
    for (const row of rows) console.error(`  - ${row}`);
  } else {
    console.log(`ok   ${check.name}`);
  }
}

process.exit(failed ? 1 : 0);
