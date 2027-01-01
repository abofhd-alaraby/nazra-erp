#!/usr/bin/env node
// Gate: `drop function` resets a function's ACL to the Postgres default, and the
// default for a function is EXECUTE to PUBLIC. A migration that drops and
// recreates a function without revoking afterwards silently re-opens it to every
// role, undoing any earlier revoke_public_execute migration.
//
// Rule: inside one migration file, every dropped function that is created again
// must be followed by a `revoke ... on function <name> ... from <roles>` that
// names public, anon or authenticated. `create or replace` alone is fine: it
// keeps the existing ACL.
//
//   node scripts/db/check-drop-function-revoke.mjs              # check the tree
//   node scripts/db/check-drop-function-revoke.mjs --inventory  # every drop, pass or fail
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

const DIR = process.env.MIGRATIONS_DIR ?? 'supabase/migrations';
const INVENTORY = process.argv.includes('--inventory');
const WIDE = ['public', 'anon', 'authenticated'];

const files = readdirSync(DIR).filter((f) => f.endsWith('.sql')).sort();
const DROP = /drop\s+(?:function|procedure)\s+(?:if\s+exists\s+)?([a-z_"][a-z0-9_".]*)\s*(\([^)]*\))?/gi;
const CREATE = /create\s+(?:or\s+replace\s+)?(?:function|procedure)\s+([a-z_"][a-z0-9_".]*)\s*\(([^)]*)\)/gi;
const bare = (n) => n.replace(/"/g, '').split('.').pop().toLowerCase();

// Blank out -- comments and /* */ blocks without moving any offset, so a line
// number still points at the real line and a comment cannot be mistaken for SQL.
function stripComments(text) {
  const out = text.split('');
  let i = 0;
  while (i < text.length) {
    if (text[i] === '-' && text[i + 1] === '-') {
      while (i < text.length && text[i] !== '\n') { out[i] = ' '; i++; }
    } else if (text[i] === '/' && text[i + 1] === '*') {
      while (i < text.length && !(text[i] === '*' && text[i + 1] === '/')) { if (text[i] !== '\n') out[i] = ' '; i++; }
      out[i] = ' '; if (i + 1 < text.length) out[i + 1] = ' '; i += 2;
    } else i++;
  }
  return out.join('');
}

// Every create in tree order, per function. A drop only matters when a create
// comes AFTER it: dropping a function and never recreating it opens nothing,
// because there is nothing left to execute.
const creates = new Map();
files.forEach((file, fileIndex) => {
  const src = stripComments(readFileSync(join(DIR, file), 'utf8'));
  let m;
  CREATE.lastIndex = 0;
  while ((m = CREATE.exec(src)) !== null) {
    const name = bare(m[1]);
    if (!creates.has(name)) creates.set(name, []);
    creates.get(name).push({ file, fileIndex, at: m.index, src });
  }
});

const rows = [];
for (const file of files) {
  const src = stripComments(readFileSync(join(DIR, file), 'utf8'));
  const drops = [];
  let m;
  DROP.lastIndex = 0;
  while ((m = DROP.exec(src)) !== null) {
    drops.push({ name: bare(m[1]), at: m.index, line: src.slice(0, m.index).split('\n').length });
  }
  for (const d of drops) {
    let createAt = -1;
    CREATE.lastIndex = 0;
    while ((m = CREATE.exec(src)) !== null) {
      if (m.index > d.at && bare(m[1]) === d.name) createAt = m.index;
    }
    // Where the function ends up: the create in this file, or the last one anywhere.
    const fileIndex = files.indexOf(file);
    const later = (creates.get(d.name) ?? []).filter(
      (c) => c.fileIndex > fileIndex || (c.fileIndex === fileIndex && c.at > d.at),
    );
    const last = later.length ? later[later.length - 1] : null;
    const where = last === null ? null : { file: last.file, src: last.src, at: last.at };
    const after = where === null ? '' : where.src.slice(where.at);
    const revokeRe = new RegExp(
      `revoke\\s+[^;]*on\\s+(?:function|procedure)\\s+[a-z_"0-9.]*${d.name}\\s*[^;]*from\\s+([^;]+);`,
      'gi',
    );
    const roles = [];
    let r;
    while ((r = revokeRe.exec(after)) !== null) roles.push(r[1].toLowerCase());
    const wide = roles.some((rs) => WIDE.some((w) => new RegExp(`\\b${w}\\b`).test(rs)));
    rows.push({
      file,
      line: d.line,
      fn: d.name,
      recreated: createAt !== -1,
      revoke_after_create: wide,
      roles: roles.join(' | '),
      created_in: where === null ? '-' : where.file,
      verdict: where === null ? 'dropped, never created again' : wide ? 'ok' : 'FAIL',
    });
  }
}

if (INVENTORY) {
  console.log(['drop_file', 'line', 'function', 'created_in', 'revoke_after_create', 'roles', 'verdict'].join('\t'));
  for (const r of rows) {
    console.log([r.file, r.line, r.fn, r.created_in, r.revoke_after_create, r.roles || '-', r.verdict].join('\t'));
  }
  console.log(`\n${rows.length} drop statement(s) across ${files.length} migrations`);
}

const bad = rows.filter((r) => r.verdict === 'FAIL');
if (bad.length) {
  console.error(`\nFAIL: ${bad.length} function(s) dropped and recreated without a revoke from public/anon/authenticated:`);
  for (const b of bad) console.error(`  dropped in ${b.file}:${b.line}, created in ${b.created_in}  —  ${b.fn}`);
  console.error('\nA drop resets the ACL to the Postgres default, which is EXECUTE to PUBLIC.');
  console.error('After the create, add: revoke execute on function public.<name>(<args>) from public, anon;');
  process.exit(1);
}
console.log(`OK: ${rows.length} drop statement(s), none re-opens a function to PUBLIC`);
