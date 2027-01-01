#!/usr/bin/env node
// The read contract and the exit codes every gate in scripts/db shares.
//
// The table, the six known break points it replaces, and what each code does NOT
// mean are in docs/governance/GATE_CONTRACT.md. One rule, three codes:
//
//   0  clean        - the check ran to a verdict and found nothing.
//   1  violation    - the check ran to a verdict and found something wrong.
//   2  cannot check - the check did not run to a verdict: an input was missing or
//                     unreadable, git could not answer, or the record could not be
//                     written. 2 is a failure, and it is NOT a violation report.
//
// Before this file, "cannot read the input" and "cannot write the summary" fell
// through to Node's default: an uncaught exception, which exits 1 - the code that
// means "a violation was found". A broken file read then reads as a finding, and a
// finding reads as a reason to go look at the migrations. Measured 2026-12-31 on
// 259cbd82: five of the five gates exited 1 for an unreadable input and for an
// unwritable summary.
import {
  readFileSync,
  readdirSync,
  appendFileSync,
  statSync,
} from "node:fs";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { join } from "node:path";

export const EXIT = { clean: 0, violation: 1, cannotCheck: 2 };
export const MEANING = {
  0: "clean",
  1: "violation",
  2: "cannot check",
};

// Every read in these gates goes through here, so no read can throw: a read that
// throws is an exit code decided by the runtime, not by the contract.
export function readText(path) {
  try {
    return { ok: true, text: readFileSync(path, "utf8") };
  } catch (e) {
    return { ok: false, error: `${path}: ${e.message}` };
  }
}

export function listDir(path) {
  try {
    return { ok: true, entries: readdirSync(path, { withFileTypes: true }) };
  } catch (e) {
    return { ok: false, error: `${path}: ${e.message}` };
  }
}

// The inventory every gate reads, in one place, so no gate can report a sound
// inventory it did not have. The type readdir reports is a hint, not evidence: on
// a filesystem that answers DT_UNKNOWN every entry looks like "not a file", and a
// .sql skipped that way is a migration the gate did not count. Measured
// 2027-01-01: check-migration-versions reported "0 .sql files" and exited 0 on
// such an entry list, i.e. clean without opening a file. Ask the inode instead,
// and treat an entry that cannot be stat'ed as evidence this run could not read:
// an incomplete inventory is "cannot check", never a clean one.
export function classifySqlEntries(dir) {
  const listing = listDir(dir);
  if (!listing.ok)
    return {
      files: [],
      others: [],
      dirs: [],
      cannotCheck: [
        `cannot read ${dir}: ${listing.error}. A gate that checked nothing is not a gate.`,
      ],
    };
  const files = [];
  const others = [];
  const dirs = [];
  const cannotCheck = [];
  for (const entry of listing.entries) {
    const path = join(dir, entry.name);
    let stat;
    try {
      stat = statSync(path);
    } catch (e) {
      cannotCheck.push(
        `${path}: listed in ${dir} but cannot be stat'ed (${e.message}). It is neither counted nor cleared.`,
      );
      continue;
    }
    if (stat.isDirectory()) dirs.push(entry.name);
    else if (stat.isFile() && entry.name.endsWith(".sql")) files.push(entry.name);
    else others.push(entry.name);
  }
  return {
    files: files.sort(),
    others: others.sort(),
    dirs: dirs.sort(),
    cannotCheck,
  };
}

// Same normalisation the baselines use: a checkout that rewrites CRLF must not
// read as an edit. A real content change still changes the hash.
export function sha256Text(text) {
  return createHash("sha256")
    .update(String(text).replace(/\r\n/g, "\n"), "utf8")
    .digest("hex");
}

export function sha256File(path) {
  const r = readText(path);
  if (!r.ok) return { ok: false, error: r.error };
  return { ok: true, sha: sha256Text(r.text) };
}

// git, as data. Never throws; a non-zero status is a value, because "not an
// ancestor" (status 1) is an answer and "git is missing" (error) is not.
export function git(args, { input, cwd } = {}) {
  const r = spawnSync("git", args, {
    cwd,
    input,
    maxBuffer: 512 * 1024 * 1024,
  });
  const stderr = r.stderr ? r.stderr.toString("utf8").trim() : "";
  if (r.error)
    return {
      ok: false,
      error: `cannot run git ${args.join(" ")}: ${r.error.message}`,
    };
  if (r.status !== 0)
    return {
      ok: false,
      status: r.status,
      stderr,
      error: `git ${args.join(" ")} exited ${r.status}${stderr ? `: ${stderr}` : ""}`,
    };
  return { ok: true, stdout: r.stdout, text: r.stdout.toString("utf8") };
}

export function gitRepo(cwd) {
  const top = git(["rev-parse", "--show-toplevel"], { cwd });
  if (!top.ok)
    return {
      ok: false,
      error: `${top.error}. The seal is checked against git objects, so this gate cannot run without a repository.`,
    };
  const shallow = git(["rev-parse", "--is-shallow-repository"], { cwd });
  if (!shallow.ok) return { ok: false, error: shallow.error };
  return {
    ok: true,
    root: top.text.trim(),
    shallow: shallow.text.trim() === "true",
  };
}

export function gitCommit(rev, cwd) {
  const r = git(["rev-parse", "--verify", "--quiet", `${rev}^{commit}`], {
    cwd,
  });
  if (!r.ok)
    return { ok: false, error: `${rev} is not a commit in this repository` };
  return { ok: true, sha: r.text.trim() };
}

export function gitTree(rev, cwd) {
  const r = git(["rev-parse", "--verify", "--quiet", `${rev}^{tree}`], {
    cwd,
  });
  if (!r.ok) return { ok: false, error: `${rev} has no tree in this repository` };
  return { ok: true, tree: r.text.trim() };
}

export function gitIsAncestor(ancestor, descendant, cwd) {
  const r = git(["merge-base", "--is-ancestor", ancestor, descendant], { cwd });
  if (r.ok) return { ok: true, ancestor: true };
  if (r.status === 1) return { ok: true, ancestor: false };
  return { ok: false, error: r.error };
}

// The sha256 of specific blobs at a commit, read from the object database. One
// `cat-file --batch` process for the whole list, because the alternative is one
// process per file on every run.
export function gitBlobSha256(commit, paths, cwd) {
  if (!paths.length) return { ok: true, entries: new Map() };
  const batch = git(["cat-file", "--batch"], {
    cwd,
    input: paths.map((p) => `${commit}:${p}`).join("\n") + "\n",
  });
  if (!batch.ok) return { ok: false, error: batch.error };
  const buf = batch.stdout;
  const entries = new Map();
  let at = 0;
  for (const p of paths) {
    const nl = buf.indexOf(0x0a, at);
    if (nl < 0) return { ok: false, error: `cat-file output ended before ${p}` };
    const header = buf.toString("utf8", at, nl);
    const m = header.match(/^([0-9a-f]+) (blob|tree|commit) (\d+)$/);
    if (!m || m[2] !== "blob")
      return {
        ok: false,
        error: `${commit}:${p} is not a blob in this repository (${header})`,
      };
    const start = nl + 1;
    const size = Number(m[3]);
    entries.set(p, sha256Text(buf.toString("utf8", start, start + size)));
    at = start + size + 1;
  }
  return { ok: true, entries };
}

// The sha256 of every .sql blob under `dir` at `commit`, read from the object
// database - not from the working tree.
export function gitTreeSqlHashes(commit, dir, cwd) {
  const ls = git(["ls-tree", "-r", "-z", "--name-only", commit, "--", dir], {
    cwd,
  });
  if (!ls.ok) return { ok: false, error: ls.error };
  const paths = ls.stdout
    .toString("utf8")
    .split("\0")
    .filter((p) => p && p.endsWith(".sql"));
  if (!paths.length)
    return {
      ok: false,
      error: `the tree of ${commit} has no .sql under ${dir}`,
    };
  const blobs = gitBlobSha256(commit, paths, cwd);
  if (!blobs.ok) return blobs;
  return { ok: true, entries: blobs.entries, paths };
}

export function writeStepSummary(text) {
  const path = process.env.GITHUB_STEP_SUMMARY;
  if (!path) return { ok: true, skipped: true };
  try {
    appendFileSync(path, text);
    return { ok: true };
  } catch (e) {
    return {
      ok: false,
      error: `cannot append to GITHUB_STEP_SUMMARY (${path}): ${e.message}`,
    };
  }
}

// ---- presentation: four lanes, never merged --------------------------------
//
// A gate can be saying four different things at once, and putting any two of them
// under one heading makes the log misleading:
//
//   NOTE                 a fact about this run that is not a finding (a migration
//                        removed by a later DROP, a sidecar file, an exception that
//                        is declared and pinned by sha256, a source field the record
//                        declares as not recorded).
//   CONFIRMED VIOLATION  the check ran to a verdict and found something wrong.
//   COULD NOT CHECK      an input that was supposed to be read was missing or
//                        unreadable: no verdict on it. **This is never a note.**
//                        A note is for something the record declares up front; an
//                        input that quietly did not get read is exit 2 in every gate.
//
// The fourth lane, EXPECTED TEST RESULT, belongs to the selftest report
// (selftestResult below), which is where it has a product: the case list and its
// outcome. A gate run has no expected results, so verdict() does not take them.
//
// Measured 2027-01-01 on the DB job page of run 53129409872: a green run carried 16
// error/warning annotations, every one of them a selftest case printing its
// expected failure. A reader has no way to tell those from a real finding, which
// is how a green page teaches people to ignore the annotations.
export const LANE = {
  note: "NOTE",
  expected: "EXPECTED TEST RESULT",
  violation: "CONFIRMED VIOLATION",
  cannotCheck: "COULD NOT CHECK",
};

// A selftest case produces failures on purpose. Anything printed while one is
// running is an expected result, and says so.
export function isSelftest() {
  return (
    process.env.GATE_SELFTEST === "1" ||
    process.argv.slice(2).includes("--selftest")
  );
}

// The child processes a selftest starts are the gate running normally; the parent
// marks them so their annotations are labelled as expected results too.
export const SELFTEST_ENV = { GATE_SELFTEST: "1" };

export function annotate(level, title, message) {
  // A selftest case fails on purpose. That is not a finding, so it does not become
  // an annotation on the run page at all: it stays in the log, under the case that
  // produced it, labelled as expected. Measured 2027-01-01: the green DB job of run
  // 53129409872 carried 16 error/warning annotations, every one of them an expected
  // case result. A page that shows expected results as problems is a page people
  // learn to ignore, and then a real one goes unread.
  if (isSelftest())
    return console.log(`expected (selftest): ${title} - ${message}`);
  return console.log(`::${level} title=${title}::${message}`);
}

// One exit for every gate: the code is computed from the lanes, so the code and
// the record cannot disagree, and a proven violation outranks anything that could
// not be checked.
export function verdict({
  name,
  title = name,
  facts = [],
  note = [],
  violation = [],
  cannotCheck = [],
}) {
  const code = violation.length
    ? EXIT.violation
    : cannotCheck.length
      ? EXIT.cannotCheck
      : EXIT.clean;
  for (const fact of facts) console.log(fact);
  const lanes = [
    [LANE.note, note],
    [LANE.violation, violation],
    [LANE.cannotCheck, cannotCheck],
  ];
  for (const [label, items] of lanes) {
    if (!items.length) continue;
    console.log(`\n${label} (${items.length}):`);
    for (const item of items)
      for (const line of String(item).split("\n"))
        // a workflow command has to start at column 0 to be read by the runner
        console.log(line.startsWith("::") ? line : `  ${line}`);
  }
  const summary =
    [
      `## ${title}`,
      "",
      ...facts.map((f) => `- ${f}`),
      ...lanes
        .filter(([, items]) => items.length)
        .flatMap(([label, items]) => [
          "",
          `### ${label} (${items.length})`,
          ...items.map((i) => `- ${String(i).split("\n")[0]}`),
        ]),
      "",
      code === EXIT.clean
        ? "**OK** (exit 0)"
        : code === EXIT.violation
          ? `**${LANE.violation}** (exit ${code})`
          : `**${LANE.cannotCheck}** (exit ${code})`,
      "",
    ].join("\n") + "\n";
  finish({ name, code, summary });
}

// Every selftest ends here, so the four counts read the same way in every gate and
// in the documents: independent cases first, then the steps of a generation cycle.
export function selftestResult({
  name,
  cases,
  steps = 0,
  scope = 0,
  failed = 0,
  failures = [],
}) {
  const total = cases + steps + scope;
  // A scope case tests whether the gate can look at its input at all (a missing
  // directory, an empty one). It is not a case about the rule, so it is counted
  // apart instead of padding the number that describes the rule.
  const label = [
    `${cases} cases`,
    ...(scope ? [`${scope} scope cases`] : []),
    ...(steps ? [`${steps} cycle steps`] : []),
  ].join(" + ");
  // The product of the expected lane: the count and the cases that failed, by name.
  console.log(`\n${LANE.expected} (${total}):`);
  console.log(`  ${total - failed}/${total} passed, ${failed} failed (${label})`);
  for (const f of failures) console.log(`  FAILED: ${f}`);
  console.log(
    `${failed ? "EXPECTED TEST RESULTS: FAILED" : "EXPECTED TEST RESULTS: passed"} — ${total - failed}/${total} (${label})`,
  );
  console.log(
    failed
      ? `SELFTEST FAILED: ${failed}/${total} (${label})`
      : `SELFTEST OK: ${total}/${total} (${label})`,
  );
  process.exit(failed ? EXIT.violation : EXIT.clean);
}

// One exit path for every gate, so the code and the record cannot disagree.
// A summary that cannot be written never turns a violation into "cannot check":
// a violation found is still a violation found. It does stop a clean run from
// reporting clean, because the run cannot show what it checked.
export function finish({ name, code, summary }) {
  let final = code;
  if (summary) {
    const w = writeStepSummary(summary);
    if (!w.ok) {
      console.error(`FAIL: ${w.error}`);
      console.error(
        "The verdict was reached but its record could not be written. A gate whose record is missing cannot report clean; this exits 2 (cannot check), not 0.",
      );
      if (final === EXIT.clean) final = EXIT.cannotCheck;
    }
  }
  console.log(`RESULT ${name}: ${MEANING[final]} (exit ${final})`);
  process.exit(final);
}
