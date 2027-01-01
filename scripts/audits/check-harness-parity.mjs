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

import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";

const ALLOWED_DIFFERENCES = new Map([
  // name -> reason it may differ from the migration
  [
    "post_document_atomic",
    "stub: the harness has no accounting configuration tables",
  ],
  [
    "create_journal_for_expense",
    "stub: depends on chart_of_accounts, posting_account_map, fiscal_periods and journal_entries",
  ],
  [
    "check_permission_item",
    "stub: the real body pulls in effective_permission_item and the permission tables, which the harness does not carry",
  ],
  [
    "has_role",
    "stub: the real body reads user_roles with tenant scoping the harness simplifies",
  ],
  [
    "get_current_tenant",
    "stub: the real body reads a session setting the harness does not model",
  ],
  [
    "guard_user_roles_custom_role",
    "stub: same rule, hand-written; the custom_roles columns it needs are added by the harness",
  ],
  [
    "pin_cash_register_balance",
    "stub: the real body is a trigger on cash_registers the harness replaces",
  ],
  [
    "recompute_register_balance",
    "stub: reads the movement chain the harness simplifies",
  ],
]);

const normalize = (sql) =>
  sql
    .replace(/--[^\n]*/g, " ")
    .replace(/\s+/g, " ")
    .replace(/\$\$|\$function\$/g, " ")
    .trim()
    .toLowerCase();

function functionsIn(text, pattern) {
  const out = new Map();
  const re = new RegExp(pattern, "gi");
  let m;
  while ((m = re.exec(text)) !== null) {
    const name = m[1].toLowerCase();
    const start = m.index;
    // A function body ends at whichever terminator comes first: $function$; or $$;.
    // The offset belongs to the terminator that was actually found, so it is added per
    // candidate rather than by position in a filtered array.
    const ends = [];
    const a = text.indexOf("$function$;", start);
    const b = text.indexOf("$$;", start);
    if (a >= 0) ends.push(a + "$function$;".length);
    if (b >= 0) ends.push(b + "$$;".length);
    if (ends.length === 0) continue;
    const end = Math.min(...ends);
    if (end <= start) continue;
    out.set(name, text.slice(start, end)); // last definition wins
  }
  return out;
}

const harnessPaths = process.argv.slice(2);
if (harnessPaths.length === 0) {
  console.error(
    "usage: node scripts/audits/check-harness-parity.mjs <harness.sql> [more.sql ...]",
  );
  process.exit(2);
}

// Later files win, the same order the harness is loaded in.
const harness = harnessPaths.map((p) => readFileSync(p, "utf8")).join("\n");
const harnessFns = functionsIn(
  harness,
  "create\\s+(?:or\\s+replace\\s+)?function\\s+public\\.(\\w+)",
);

const migrationsDir = join(process.cwd(), "supabase", "migrations");
const migrationText = readdirSync(migrationsDir)
  .filter((f) => f.endsWith(".sql"))
  .sort()
  .map((f) => readFileSync(join(migrationsDir, f), "utf8"))
  .join("\n");
const migrationFns = functionsIn(
  migrationText,
  "create\\s+(?:or\\s+replace\\s+)?function\\s+public\\.(\\w+)",
);

let identical = 0;
let allowed = 0;
const unexplained = [];

for (const [name, body] of harnessFns) {
  const real = migrationFns.get(name);
  if (!real) {
    allowed += 1;
    console.log(
      `ALLOWED  ${name}: no definition in the migrations (harness-only object)`,
    );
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

console.log(
  `\nchecked ${harnessFns.size} harness functions: ${identical} identical, ${allowed} allowed, ${unexplained.length} unexplained`,
);
if (unexplained.length > 0) {
  console.error(`\nUNEXPLAINED DIFFERENCES: ${unexplained.join(", ")}`);
  console.error(
    "A harness that differs from the migrations is not evidence. Load the real definition or declare it above.",
  );
  process.exit(1);
}
