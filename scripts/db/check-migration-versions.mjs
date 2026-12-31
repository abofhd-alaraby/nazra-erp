#!/usr/bin/env node
// Gate: every migration in supabase/migrations must have a unique 14-digit version.
// A duplicate version makes `supabase db reset` fail with
//   duplicate key value violates unique constraint "schema_migrations_pkey"
// and the failure names a version number, not the two files that share it.
// This check names the files, before any database is started.
//
// Exit codes: 0 unique, 1 duplicates or unversioned files found.
import { readdirSync } from 'node:fs';
import { join } from 'node:path';

const DIR = process.env.MIGRATIONS_DIR ?? 'supabase/migrations';
const VERSION = /^(\d{14})_/;

const files = readdirSync(DIR).filter((f) => f.endsWith('.sql')).sort();
const byVersion = new Map();
const unversioned = [];

for (const f of files) {
  const m = f.match(VERSION);
  if (!m) { unversioned.push(f); continue; }
  const v = m[1];
  if (!byVersion.has(v)) byVersion.set(v, []);
  byVersion.get(v).push(f);
}

const duplicates = [...byVersion.entries()].filter(([, fs]) => fs.length > 1);

// A non-.sql file sharing a version with a .sql file is not a migration, but it
// confuses anything that keys on the filename. Report it, do not fail on it.
const sidecars = readdirSync(DIR)
  .filter((f) => !f.endsWith('.sql'))
  .map((f) => [f, (f.match(VERSION) ?? [])[1]])
  .filter(([, v]) => v && byVersion.has(v));

console.log(`migrations: ${files.length} .sql files, ${byVersion.size} distinct versions`);

for (const [f, v] of sidecars) {
  console.log(`note: ${f} shares version ${v} with a .sql migration (not applied by the CLI, but ambiguous by name)`);
}

if (unversioned.length) {
  console.error(`\nFAIL: ${unversioned.length} migration file(s) without a 14-digit version prefix:`);
  for (const f of unversioned) console.error(`  ${f}`);
}

if (duplicates.length) {
  console.error(`\nFAIL: ${duplicates.length} version(s) used by more than one migration:`);
  for (const [v, fs] of duplicates) {
    console.error(`  ${v}`);
    for (const f of fs) console.error(`    ${join(DIR, f)}`);
  }
  console.error('\nRename the newer file to a version that is not taken. Do not renumber the older one:');
  console.error('any database that already applied it would run it a second time.');
}

if (duplicates.length || unversioned.length) process.exit(1);
console.log('OK: every migration version is unique');
