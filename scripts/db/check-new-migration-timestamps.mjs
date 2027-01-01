#!/usr/bin/env node
// Fail only for newly added migration/rollback SQL files whose 14-digit prefix
// is not a real YYYYMMDDHHMMSS timestamp. Files already present at the base
// commit are grandfathered by exact path, so their historical names remain
// immutable and cannot block unrelated changes.
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { basename } from "node:path";

const ROOT = process.cwd();
const SQL_DIRS = ["supabase/migrations", "supabase/rollbacks"];
const PREFIX = /^(\d{14})_/;
const SHA = /^[0-9a-f]{40}$/i;

function git(args, { encoding = "utf8", input } = {}) {
  return execFileSync("git", args, {
    cwd: ROOT,
    encoding,
    input,
    stdio: ["pipe", "pipe", "pipe"],
    maxBuffer: 16 * 1024 * 1024,
  });
}

function emptyTree() {
  return git(["hash-object", "-t", "tree", "--stdin"], { input: "" }).trim();
}

function readEvent() {
  const eventPath = process.env.GITHUB_EVENT_PATH;
  if (!eventPath) throw new Error("GITHUB_EVENT_PATH is missing for this CI event");
  return JSON.parse(readFileSync(eventPath, "utf8"));
}

function mergeBase(left, right = "HEAD") {
  return git(["merge-base", left, right]).trim();
}

function resolveBase() {
  const override = process.env.MIGRATION_TIMESTAMP_BASE;
  if (override) {
    if (!SHA.test(override)) throw new Error("MIGRATION_TIMESTAMP_BASE must be a full commit SHA");
    return override;
  }

  const eventName = process.env.GITHUB_EVENT_NAME;
  if (eventName === "push") {
    const before = readEvent().before;
    if (typeof before !== "string" || !SHA.test(before)) {
      throw new Error("push event has no valid previous commit SHA");
    }
    return /^0{40}$/.test(before) ? emptyTree() : before;
  }

  if (eventName === "pull_request") {
    const base = readEvent().pull_request?.base?.sha;
    if (typeof base !== "string" || !SHA.test(base)) {
      throw new Error("pull_request event has no valid base commit SHA");
    }
    return mergeBase(base);
  }

  if (eventName) {
    throw new Error(`unsupported event ${JSON.stringify(eventName)}`);
  }

  // Local run on a main snapshot checks the latest main commit. A local feature
  // branch checks only paths added since its merge base with origin/main.
  const branch = git(["branch", "--show-current"]).trim();
  if (branch === "main") {
    try {
      return git(["rev-parse", "HEAD^1"]).trim();
    } catch {
      return emptyTree();
    }
  }
  try {
    return mergeBase("origin/main");
  } catch {
    throw new Error("cannot find a base; fetch origin/main or set MIGRATION_TIMESTAMP_BASE");
  }
}

function trackedSqlPaths(revision) {
  const bytes = git(
    ["ls-tree", "-r", "--name-only", "-z", revision, "--", ...SQL_DIRS],
    { encoding: "buffer" },
  );
  return bytes
    .toString("utf8")
    .split("\0")
    .filter((path) => path.endsWith(".sql"))
    .sort();
}

function validTimestamp(prefix) {
  if (!/^\d{14}$/.test(prefix)) return false;
  const year = Number(prefix.slice(0, 4));
  const month = Number(prefix.slice(4, 6));
  const day = Number(prefix.slice(6, 8));
  const hour = Number(prefix.slice(8, 10));
  const minute = Number(prefix.slice(10, 12));
  const second = Number(prefix.slice(12, 14));
  if (
    year < 1 ||
    month < 1 || month > 12 ||
    day < 1 || day > 31 ||
    hour > 23 || minute > 59 || second > 59
  ) return false;

  const date = new Date(Date.UTC(year, month - 1, day, hour, minute, second));
  return (
    date.getUTCFullYear() === year &&
    date.getUTCMonth() === month - 1 &&
    date.getUTCDate() === day &&
    date.getUTCHours() === hour &&
    date.getUTCMinutes() === minute &&
    date.getUTCSeconds() === second
  );
}

try {
  const base = resolveBase();
  const baseSql = trackedSqlPaths(base);
  const headSql = trackedSqlPaths("HEAD");
  const baseSet = new Set(baseSql);
  const legacyInvalid = baseSql.filter((path) => {
    const match = basename(path).match(PREFIX);
    return !match || !validTimestamp(match[1]);
  });
  const added = headSql.filter((path) => !baseSet.has(path));
  const invalid = added.filter((path) => {
    const match = basename(path).match(PREFIX);
    return !match || !validTimestamp(match[1]);
  });

  console.log(`Migration timestamp guard: base ${base}; ${legacyInvalid.length} pre-existing invalid SQL path(s) grandfathered`);
  console.log(`New migration/rollback SQL paths checked: ${added.length}`);
  if (invalid.length) {
    console.error(`FAIL: ${invalid.length} newly added SQL path(s) lack a real YYYYMMDDHHMMSS prefix:`);
    for (const path of invalid) console.error(`  ${JSON.stringify(path)}`);
    process.exitCode = 1;
  } else {
    console.log("OK: every newly added migration/rollback SQL file has a real YYYYMMDDHHMMSS prefix");
  }
} catch (error) {
  console.error(`FAIL: migration timestamp check could not resolve its base or tree (${error.message})`);
  process.exitCode = 1;
}
