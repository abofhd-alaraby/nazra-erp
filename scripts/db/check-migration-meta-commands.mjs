#!/usr/bin/env node
// Gate: no psql meta-command in a migration.
//
// A line that starts with a backslash is a psql client command, not SQL. `psql -f`
// executes it; `supabase db reset` sends the file to the server as SQL and the
// server rejects it:
//   ERROR: syntax error at or near "\" (SQLSTATE 42601)
// The migration stops there and everything after it in the build never applies.
//
// Measured case (2026-12-31): pull request #40 adds `\set ON_ERROR_STOP on` back
// into 20261228181000_33_stock_guard.sql. The file worked on every path that used
// psql -f and failed on the only path that builds from scratch, which is why it
// lived from 28 December until 20261228261000 removed it. `supabase db reset`
// passes ON_ERROR_STOP=1 itself, so the line was also redundant.
//
// This runs the one rule from scripts/deploy/self-check.sh (rule 8) that has no
// pre-existing findings on main, so it can be a blocking gate today. The rest of
// self-check is not wired into CI: it reports 29 pre-existing issues on main
// (22 files with transaction control, 6 files replacing save_invoice_with_items
// without naming the live body md5, 1 file whose last statement has no `;`),
// and a gate that is red before your change teaches people to ignore it.
//
// exit: 0 clean · 1 a meta-command was found · 2 cannot check
// (docs/governance/GATE_CONTRACT.md)
import { EXIT, listDir, readText, finish } from "./gate-contract.mjs";
import { join } from "node:path";

const DIR = process.env.MIGRATIONS_DIR ?? "supabase/migrations";

const listing = listDir(DIR);
if (!listing.ok) {
  console.error(
    `FAIL: cannot read ${DIR}: ${listing.error} — a gate that checked nothing is not a gate. This exits 2 (cannot check), not 1.`,
  );
  finish({ name: "migration-meta-commands", code: EXIT.cannotCheck });
}
const files = listing.entries
  .filter((d) => d.isFile() && d.name.endsWith(".sql"))
  .map((d) => d.name)
  .sort();
if (!files.length) {
  console.error(
    `FAIL: no .sql files in ${DIR} — a gate that checked nothing is not a gate`,
  );
  finish({ name: "migration-meta-commands", code: EXIT.cannotCheck });
}

const hits = [];
for (const f of files) {
  const p = join(DIR, f);
  const text = readText(p);
  if (!text.ok) {
    console.error(
      `FAIL: cannot read ${p}: ${text.error}. A file this gate cannot read is not a file it cleared; this exits 2 (cannot check), not 1.`,
    );
    finish({ name: "migration-meta-commands", code: EXIT.cannotCheck });
  }
  const lines = text.text.split("\n");
  lines.forEach((line, i) => {
    const m = line.match(/^\s*(\\)(\S*)/);
    if (m) hits.push({ p, line: i + 1, cmd: `\\${m[2]}` });
  });
}

const summary = [
  "## Migration meta-command check",
  "",
  `- ${files.length} .sql migrations scanned`,
  `- ${hits.length} psql meta-command line(s)`,
  ...(hits.length
    ? ["", ...hits.map((h) => `- \`${h.p}\`:${h.line} \`${h.cmd}\``)]
    : []),
  "",
  hits.length ? "**FAILED**" : "**OK**",
  "",
].join("\n") + "\n";

if (!hits.length) {
  console.log(`OK: no psql meta-command in ${files.length} migrations`);
  finish({ name: "migration-meta-commands", code: EXIT.clean, summary });
}

console.error(`FAIL: ${hits.length} psql meta-command line(s) in ${DIR}.`);
console.error(
  "A backslash line is a psql client command, not SQL. psql -f runs it;",
);
console.error(
  "`supabase db reset` fails on it with SQLSTATE 42601 and the build stops there.",
);
for (const h of hits) {
  console.error(`  ${h.p}:${h.line}  ${h.cmd}`);
  console.error(
    `::error title=psql meta-command in a migration::${h.p}:${h.line} starts with ${h.cmd}. supabase db reset fails on it with SQLSTATE 42601.`,
  );
}
console.error("\nRemove the line. The runner already passes ON_ERROR_STOP=1.");
finish({ name: "migration-meta-commands", code: EXIT.violation, summary });
