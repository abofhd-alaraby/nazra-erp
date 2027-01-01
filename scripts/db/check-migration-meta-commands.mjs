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
// What this gate does NOT prove: that a file without a backslash line is valid
// SQL, that the rest of self-check passes, or that the bytes it read here are the
// bytes the runner applied. It reads the working tree and looks for one pattern.
//
// usage:
//   node scripts/db/check-migration-meta-commands.mjs
//   node scripts/db/check-migration-meta-commands.mjs --selftest
//
// exit: 0 clean · 1 a meta-command was found · 2 cannot check
// (docs/governance/GATE_CONTRACT.md)
import { EXIT, listDir, readText, finish } from "./gate-contract.mjs";
import { spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { tmpdir } from "node:os";
import { join } from "node:path";

const GATE = "migration-meta-commands";
const DIR = process.env.MIGRATIONS_DIR ?? "supabase/migrations";
const argv = process.argv.slice(2);

// Violations and "could not check" are separate. A file this gate could not read
// is not a file it cleared, and it is not a reason to throw away a hit found in
// the file next to it: a proven violation exits 1 whatever else went wrong.
function scan(dir) {
  const hits = [];
  const cannot = [];
  const listing = listDir(dir);
  if (!listing.ok) {
    cannot.push(
      `cannot read ${dir}: ${listing.error}. A gate that checked nothing is not a gate.`,
    );
    return { hits, cannot, scanned: 0 };
  }
  const files = listing.entries
    .filter((d) => d.isFile() && d.name.endsWith(".sql"))
    .map((d) => d.name)
    .sort();
  if (!files.length) {
    cannot.push(`no .sql files in ${dir} — a gate that checked nothing is not a gate`);
    return { hits, cannot, scanned: 0 };
  }
  for (const f of files) {
    const p = join(dir, f);
    const text = readText(p);
    if (!text.ok) {
      cannot.push(
        `cannot read ${p}: ${text.error}. A file this gate cannot read is not a file it cleared.`,
      );
      continue;
    }
    text.text.split("\n").forEach((line, i) => {
      const m = line.match(/^\s*(\\)(\S*)/);
      if (m) hits.push({ p, line: i + 1, cmd: `\\${m[2]}` });
    });
  }
  return { hits, cannot, scanned: files.length };
}

function selftest() {
  const root = mkdtempSync(join(tmpdir(), "metacmd-"));
  const script = fileURLToPath(import.meta.url);
  const cases = [];
  const add = (name, want, wantOut, mutate) =>
    cases.push({ name, want, wantOut, mutate });

  add("a clean migrations directory passes", 0, "OK: no psql meta-command", () => {});
  add("a backslash line is rejected", 1, "starts with \\set", (d) => {
    writeFileSync(join(d, "20260102000000_b.sql"), "\\set ON_ERROR_STOP on\nselect 1;\n");
  });
  add("an unreadable migration cannot be checked", 2, "cannot read", (d) => {
    const p = join(d, "20260103000000_c.sql");
    writeFileSync(p, "select 1;\n");
    spawnSync("chmod", ["000", p], { encoding: "utf8" });
  });
  add("a missing directory cannot be checked", 2, "cannot read", () => {});
  add(
    "a hit is not hidden by an unreadable file next to it (1, not 2)",
    1,
    "starts with \\set",
    (d) => {
      writeFileSync(join(d, "20260102000000_b.sql"), "\\set ON_ERROR_STOP on\n");
      const p = join(d, "20260103000000_c.sql");
      writeFileSync(p, "select 1;\n");
      spawnSync("chmod", ["000", p], { encoding: "utf8" });
    },
  );

  let failed = 0;
  for (const [i, c] of cases.entries()) {
    const dir = mkdtempSync(join(root, "m-"));
    mkdirSync(join(dir, "migrations"), { recursive: true });
    writeFileSync(join(dir, "migrations", "20260101000000_a.sql"), "select 1;\n");
    const target = c.name.includes("missing directory") ? join(dir, "nope") : join(dir, "migrations");
    if (c.mutate) c.mutate(target);
    const r = spawnSync(process.execPath, [script], {
      cwd: dir,
      encoding: "utf8",
      env: {
        ...process.env,
        MIGRATIONS_DIR: target,
        GITHUB_STEP_SUMMARY: "",
      },
    });
    const out = `${r.stdout ?? ""}\n${r.stderr ?? ""}`;
    const ok = r.status === c.want && out.includes(c.wantOut);
    if (!ok) failed += 1;
    console.log(
      `CASE ${i + 1}  ${c.name} — expected exit ${c.want}, got ${r.status}`,
    );
    console.log(`  expected in the output: ${JSON.stringify(c.wantOut)}`);
    for (const line of out.trimEnd().split("\n")) console.log(`    ${line}`);
    console.log(`  ${ok ? "PASS" : "FAIL"}`);
    rmSync(dir, { recursive: true, force: true });
  }
  console.log(
    failed
      ? `SELFTEST FAILED: ${failed}/${cases.length}`
      : `SELFTEST OK: ${cases.length}/${cases.length} (exit code and expected message, every case)`,
  );
  rmSync(root, { recursive: true, force: true });
  process.exit(failed ? EXIT.violation : EXIT.clean);
}

if (argv.includes("--selftest")) selftest();

const { hits, cannot, scanned } = scan(DIR);
const code = hits.length
  ? EXIT.violation
  : cannot.length
    ? EXIT.cannotCheck
    : EXIT.clean;

const summary = [
  "## Migration meta-command check",
  "",
  `- ${scanned} .sql migrations scanned`,
  `- ${hits.length} psql meta-command line(s)`,
  ...(hits.length
    ? ["", ...hits.map((h) => `- \`${h.p}\`:${h.line} \`${h.cmd}\``)]
    : []),
  ...(cannot.length
    ? ["", "### Could not be checked", ...cannot.map((m) => `- ${m}`)]
    : []),
  "",
  code === EXIT.clean ? "**OK**" : code === EXIT.violation ? "**FAILED**" : "**CANNOT CHECK**",
  "",
].join("\n") + "\n";

if (hits.length) {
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
}
if (cannot.length) {
  console.error(
    `\nNOTE: ${cannot.length} check(s) could not run${code === EXIT.violation ? " (this is not why the run failed; the hits above are)" : ""}:`,
  );
  for (const m of cannot) console.error(`  ${m}`);
}
if (code === EXIT.clean)
  console.log(`OK: no psql meta-command in ${scanned} migrations`);

finish({ name: GATE, code, summary });
