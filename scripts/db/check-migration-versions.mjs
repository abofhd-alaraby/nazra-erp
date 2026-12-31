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
// A non-.sql file that shares a version with a migration is not applied by the
// Supabase CLI, so it cannot break a build. It is still ambiguous by name, and
// whether that is a warning or a hard failure belongs to the caller.
const FAIL_ON_SIDECAR = process.argv.includes('--fail-on-sidecar-collision');

const all = readdirSync(DIR).sort();
const files = all.filter((f) => f.endsWith('.sql'));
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
const otherFiles = all.filter((f) => !f.endsWith('.sql'));
const sidecars = otherFiles
  .map((f) => [f, (f.match(VERSION) ?? [])[1]])
  .filter(([, v]) => v && byVersion.has(v));

console.log(`migrations: ${files.length} .sql files, ${byVersion.size} distinct versions`);
console.log(`ignored: ${otherFiles.length} non-.sql file(s) in ${DIR} — not applied by the CLI, so not checked for duplicate versions`);

for (const [f, v] of sidecars) {
  console.log(`WARN: ${f} shares version ${v} with a .sql migration (not applied by the CLI, but ambiguous by name)`);
}
if (sidecars.length) {
  console.log(`WARN: ${sidecars.length} non-.sql file(s) share a version with a migration`);
  if (FAIL_ON_SIDECAR) console.error('FAIL: a non-.sql file shares a version with a migration (--fail-on-sidecar-collision)');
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
if (FAIL_ON_SIDECAR && sidecars.length) process.exit(1);
console.log('OK: every migration version is unique');
