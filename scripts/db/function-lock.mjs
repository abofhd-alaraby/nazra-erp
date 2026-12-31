#!/usr/bin/env node
// function-lock.mjs — catches a migration that silently replaces an earlier definition.
//
// What it does
//   Every `create or replace function` in supabase/migrations is a definition. The one in the
//   highest-numbered migration wins at build time, whatever the earlier ones said. That is how a
//   fix can disappear: someone merges a branch whose migration carries an older body under a
//   higher version, nothing conflicts, and the fix is gone.
//
//   This script records the last definition of every function — the version that supplies it and
//   an md5 of its body — in scripts/db/function-lock.json. It then recomputes that record from
//   the tree and fails when the two disagree. Changing which definition is last therefore has to
//   be deliberate: you regenerate the lock and commit it with the migration.
//
// Usage
//   node scripts/db/function-lock.mjs           check; exit 1 on any difference
//   node scripts/db/function-lock.mjs --write   regenerate the lock after an intended change
//
// Deliberately NOT checked here
//   - files outside supabase/migrations (seeds, repairs, pending, rollbacks) — the CLI does not
//     apply them, so they cannot be the last definition of anything
//   - anything applied to a database outside this repository
//   - whether the new body is correct; only that its arrival is visible

import { readFileSync, readdirSync, writeFileSync, existsSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const repoRoot = join(here, '..', '..');
const migrationsDir = join(repoRoot, 'supabase', 'migrations');
const lockPath = join(here, 'function-lock.json');
const write = process.argv.includes('--write');

// ---------- parsing ----------

// Canonical argument list: comments and DEFAULT clauses removed, whitespace collapsed, lowercased.
// `text` and `text default null::text` are the same signature; `uuid` and `uuid, uuid` are not.
function canonicalArgs(raw) {
  let a = raw.replace(/--[^\n]*/g, ' ');
  a = a.replace(/\/\*[\s\S]*?\*\//g, ' ');
  a = a.replace(/\bdefault\s+[^,]+/gi, ' ');
  return a.replace(/\s+/g, ' ').replace(/\s*,\s*/g, ', ').trim().toLowerCase();
}

// Balanced-paren scan: a regex cannot do this, because defaults contain parens (numeric(15,2))
// and bodies contain both parentheses and dollar tags.
function argList(text, openIdx) {
  let depth = 0;
  for (let i = openIdx; i < text.length; i++) {
    const c = text[i];
    if (c === '(') depth++;
    else if (c === ')') {
      depth--;
      if (depth === 0) return text.slice(openIdx + 1, i);
    }
  }
  return null;
}

function bodyAfter(text, from) {
  const tag = /\bas\s+(\$[a-z0-9_]*\$)/i.exec(text.slice(from));
  if (!tag) return null;
  const tagText = tag[1];
  const start = from + tag.index + tag[0].length;
  const end = text.indexOf(tagText, start);
  if (end < 0) return null;
  return text.slice(start, end);
}

function definitions(file) {
  const text = readFileSync(file, 'utf8');
  const head = /create\s+or\s+replace\s+function\s+(?:([a-z0-9_]+)\.)?([a-z0-9_]+)\s*\(/gi;
  const out = [];
  let m;
  while ((m = head.exec(text))) {
    const openIdx = m.index + m[0].length - 1;
    const args = argList(text, openIdx);
    if (args === null) continue;
    const body = bodyAfter(text, openIdx);
    if (body === null) continue;
    const schema = (m[1] || 'public').toLowerCase();
    const name = m[2].toLowerCase();
    out.push({ key: `${schema}.${name}(${canonicalArgs(args)})`, body });
  }
  return out;
}

// ---------- lock ----------

function buildLock() {
  const files = readdirSync(migrationsDir)
    .filter((f) => /^\d{14}.*\.sql$/.test(f))
    .sort();
  const lock = {};
  for (const f of files) {
    const version = f.slice(0, 14);
    for (const def of definitions(join(migrationsDir, f))) {
      lock[def.key] = {
        version,
        md5: createHash('md5').update(def.body.replace(/\s+/g, ' ').trim()).digest('hex'),
      };
    }
  }
  return lock;
}

const derived = buildLock();

if (write) {
  const ordered = {};
  for (const k of Object.keys(derived).sort()) ordered[k] = derived[k];
  writeFileSync(lockPath, JSON.stringify(ordered, null, 2) + '\n');
  console.log(`function-lock: wrote ${Object.keys(ordered).length} functions to scripts/db/function-lock.json`);
  process.exit(0);
}

if (!existsSync(lockPath)) {
  console.error('function-lock: FAIL — scripts/db/function-lock.json is missing.');
  console.error('');
  console.error('  Create it and commit it with this change:');
  console.error('    node scripts/db/function-lock.mjs --write');
  console.error('    git add scripts/db/function-lock.json');
  process.exit(1);
}

const locked = JSON.parse(readFileSync(lockPath, 'utf8'));
const changed = [];
const added = [];
const removed = [];

for (const [key, now] of Object.entries(derived)) {
  const was = locked[key];
  if (!was) added.push({ key, now });
  else if (was.md5 !== now.md5 || was.version !== now.version) changed.push({ key, was, now });
}
for (const key of Object.keys(locked)) if (!derived[key]) removed.push({ key, was: locked[key] });

if (!changed.length && !added.length && !removed.length) {
  console.log(`function-lock: OK — ${Object.keys(derived).length} functions match the lock.`);
  process.exit(0);
}

const line = (k, was, now) =>
  `    ${k}\n      locked:  ${was.version}  ${was.md5.slice(0, 8)}\n      in tree: ${now.version}  ${now.md5.slice(0, 8)}`;

console.error('function-lock: FAIL — the last definition of one or more functions changed,');
console.error('and scripts/db/function-lock.json was not updated with it.');
console.error('');

if (changed.length) {
  console.error(`  REPLACED (${changed.length}) — a later migration now supplies the body:`);
  for (const c of changed) console.error(line(c.key, c.was, c.now));
  console.error('');
}
if (added.length) {
  console.error(`  NEW (${added.length}) — functions no migration defined before:`);
  for (const a of added) console.error(`    ${a.key}\n      in tree: ${a.now.version}  ${a.now.md5.slice(0, 8)}`);
  console.error('');
}
if (removed.length) {
  console.error(`  GONE (${removed.length}) — the lock has them, no migration defines them now:`);
  for (const r of removed) console.error(`    ${r.key}\n      locked: ${r.was.version}  ${r.was.md5.slice(0, 8)}`);
  console.error('');
}

console.error('If the change is intended — a fix, a new function, a function removed on purpose —');
console.error('regenerate the lock and commit it in the same change:');
console.error('');
console.error('    node scripts/db/function-lock.mjs --write');
console.error('    git add scripts/db/function-lock.json');
console.error('');
console.error('If it is not intended: a migration numbered above the locked version is overriding');
console.error('an earlier definition. Open the migration named on the "in tree" line and decide');
console.error('which body should be last. Do not regenerate the lock to make this go away.');
process.exit(1);
