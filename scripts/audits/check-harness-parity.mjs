#!/usr/bin/env node
// Compares every function a local test harness defines with the latest definition of that
// function in supabase/migrations, and fails on any difference that is not declared here.
//
// Why this exists: four times in one day a local harness reported green while CI failed, because
// the harness hand-wrote simplified versions of real database functions. A stub without the
// overdraw guard let an under-funded drawer pass locally and fail in CI. A harness that cannot
// say which of its definitions are real is not evidence.
//
//   node scripts/audits/check-harness-parity.mjs supabase/tests/harness/*.sql
//
// Exit 1 when a function differs from the migration and is not in ALLOWED_DIFFERENCES.

import { readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';

const ALLOWED_DIFFERENCES = new Map([
  // name -> reason it may differ from the migration
  ['post_document_atomic', 'stub: the harness has no accounting configuration tables'],
  ['create_journal_for_expense', 'stub: depends on chart_of_accounts, posting_account_map, fiscal_periods and journal_entries'],
  ['get_current_tenant', 'stub: the real body reads a session setting the harness does not model'],
  ['guard_user_roles_custom_role', 'stub: same rule, hand-written; the custom_roles columns it needs are added by the harness'],
  ['pin_cash_register_balance', 'stub: the real body is a trigger on cash_registers the harness replaces'],
  ['recompute_register_balance', 'stub: reads the movement chain the harness simplifies'],
]);

const normalize = (sql) =>
  sql
    .replace(/--[^\n]*/g, ' ')
    .replace(/\s+/g, ' ')
    .replace(/\$\$|\$function\$/g, ' ')
    .trim()
    .toLowerCase();

function functionsIn(text, pattern) {
  const out = new Map();
  const re = new RegExp(pattern, 'gi');
  let m;
  while ((m = re.exec(text)) !== null) {
    const name = m[1].toLowerCase();
    const start = m.index;
    // The body is delimited by the dollar-quote tag this function opened with, and closes at
    // the next occurrence of that same tag. Searching for "$function$;" and "$$;" is not the
    // same thing: a body that ends "$function$" with the ";" on the next line (20261204075100
    // writes them that way) runs past its own end into the next function, and the comparison
    // is then made on text that is not the body. The tag is read from AS <tag>.
    const tagMatch = /\bAS\s+(\$[A-Za-z_]*\$)/i.exec(text.slice(start));
    if (!tagMatch) continue;
    const tag = tagMatch[1];
    const bodyStart = start + tagMatch.index + tagMatch[0].length;
    const close = text.indexOf(tag, bodyStart);
    if (close < 0) continue;
    let end = close + tag.length;
    while (end < text.length && /\s/.test(text[end])) end += 1;
    if (text[end] === ';') end += 1;
    if (end <= start) continue;
    out.set(name, text.slice(start, end)); // last definition wins
  }
  return out;
}

const harnessPaths = process.argv.slice(2);
if (harnessPaths.length === 0) {
  console.error('usage: node scripts/audits/check-harness-parity.mjs <harness.sql> [more.sql ...]');
  process.exit(2);
}

// Later files win, the same order the harness is loaded in.
const harness = harnessPaths.map((p) => readFileSync(p, 'utf8')).join('\n');
const harnessFns = functionsIn(harness, 'create\\s+(?:or\\s+replace\\s+)?function\\s+public\\.(\\w+)');

const migrationsDir = join(process.cwd(), 'supabase', 'migrations');
const migrationText = readdirSync(migrationsDir)
  .filter((f) => f.endsWith('.sql'))
  .sort()
  .map((f) => readFileSync(join(migrationsDir, f), 'utf8'))
  .join('\n');
const migrationFns = functionsIn(migrationText, 'create\\s+(?:or\\s+replace\\s+)?function\\s+public\\.(\\w+)');

let identical = 0;
let allowed = 0;
const unexplained = [];

for (const [name, body] of harnessFns) {
  const real = migrationFns.get(name);
  if (!real) {
    allowed += 1;
    console.log(`ALLOWED  ${name}: no definition in the migrations (harness-only object)`);
    continue;
  }
  if (normalize(body) === normalize(real)) {
    identical += 1;
    continue;
  }
  if (ALLOWED_DIFFERENCES.has(name)) {
    allowed += 1;
    console.log(`ALLOWED  ${name}: ${ALLOWED_DIFFERENCES.get(name)}`);
    continue;
  }
  unexplained.push(name);
}

console.log(`\nchecked ${harnessFns.size} harness functions: ${identical} identical, ${allowed} allowed, ${unexplained.length} unexplained`);
if (unexplained.length > 0) {
  console.error(`\nUNEXPLAINED DIFFERENCES: ${unexplained.join(', ')}`);
  console.error('A harness that differs from the migrations is not evidence. Load the real definition or declare it above.');
  process.exit(1);
}
