/**
 * Pre-build environment validator.
 *
 * Prints the values of every variable required for a healthy build and
 * exits with a non-zero status (blocking `vite build`) if any required
 * value is missing or fails its format check.
 *
 * Wired into the `prebuild` hook via scripts/generate-sitemap.ts so it
 * runs automatically before every `vite build` and `vite dev`.
 *
 * Coverage note: no CI workflow executes this check. `.github/workflows/ci.yml`
 * runs typecheck, lint and unit tests only (it never builds), and the only
 * workflow that builds (`.github/workflows/ux3a-wave1-gate.yml`) sets
 * SKIP_ENV_CHECK=1, which stops scripts/generate-sitemap.ts before this script
 * runs. The path that actually executes it is a Vercel build via `prebuild`,
 * so a failure here is a deploy blocker. CI does type-check this file and run
 * the scripts/lib unit tests (tsconfig.scripts.json, vitest.config.ts).
 *
 * Override with --warn to print problems without failing
 * (useful for local debugging).
 */

import { readFileSync, existsSync } from "node:fs";
import { resolve } from "node:path";
import { checkMcpManifest } from "./lib/mcp-manifest.ts";

type Severity = "required" | "optional";

interface EnvCheck {
  name: string;
  severity: Severity;
  /** Optional regex the value must match. */
  pattern?: RegExp;
  /** What this var is used for, shown on failure. */
  description: string;
  /** Mask the printed value (e.g. for API keys). */
  secret?: boolean;
}

const CHECKS: EnvCheck[] = [
  {
    name: "VITE_SUPABASE_URL",
    severity: "required",
    pattern: /^https:\/\/[a-z0-9-]+\.supabase\.co\/?$/i,
    description:
      "Lovable Cloud REST endpoint (used by the Supabase client + og-image URL builder).",
  },
  {
    name: "VITE_SUPABASE_PUBLISHABLE_KEY",
    severity: "required",
    pattern: /^eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/,
    description: "Public anon JWT for the Supabase client.",
    secret: true,
  },
  {
    name: "VITE_SUPABASE_PROJECT_ID",
    severity: "required",
    pattern: /^[a-z0-9]{16,}$/i,
    description:
      "Lovable Cloud project ref (used to construct edge-function URLs).",
  },
  {
    name: "VITE_OG_IMAGE_VERSION",
    severity: "optional",
    pattern: /^[A-Za-z0-9._-]{1,16}$/,
    description:
      "Cache-busting version appended to /public/og-*.jpg URLs. Defaults to '2' when unset.",
  },
];

function loadDotEnv(): Record<string, string> {
  const path = resolve(process.cwd(), ".env");
  if (!existsSync(path)) return {};
  const out: Record<string, string> = {};
  for (const raw of readFileSync(path, "utf8").split("\n")) {
    const line = raw.trim();
    if (!line || line.startsWith("#")) continue;
    const eq = line.indexOf("=");
    if (eq < 0) continue;
    const key = line.slice(0, eq).trim();
    let val = line.slice(eq + 1).trim();
    if (
      (val.startsWith('"') && val.endsWith('"')) ||
      (val.startsWith("'") && val.endsWith("'"))
    ) {
      val = val.slice(1, -1);
    }
    out[key] = val;
  }
  return out;
}

function mask(value: string): string {
  if (value.length <= 8) return "•".repeat(value.length);
  return `${value.slice(0, 4)}…${value.slice(-4)} (${value.length} chars)`;
}

const warnOnly = process.argv.includes("--warn");
const dotenv = loadDotEnv();
const errors: string[] = [];

console.log("\n🔍 Environment check (prebuild)\n");

for (const check of CHECKS) {
  const value = (process.env[check.name] ?? dotenv[check.name] ?? "").trim();
  const display = value ? (check.secret ? mask(value) : value) : "(empty)";
  const tagColor = check.severity === "required" ? "\x1b[31m" : "\x1b[33m";
  const reset = "\x1b[0m";
  const ok = "\x1b[32m✓\x1b[0m";
  const bad = `${tagColor}✗${reset}`;

  if (!value) {
    if (check.severity === "required") {
      errors.push(`${check.name} is empty — ${check.description}`);
      console.log(`  ${bad} ${check.name.padEnd(32)} ${display}`);
    } else {
      console.log(
        `  ${ok} ${check.name.padEnd(32)} (using default) — ${check.description}`,
      );
    }
    continue;
  }

  if (check.pattern && !check.pattern.test(value)) {
    const msg = `${check.name} has invalid format (expected ${check.pattern}). Current: ${display}`;
    if (check.severity === "required") errors.push(msg);
    console.log(`  ${bad} ${check.name.padEnd(32)} ${display}`);
    continue;
  }

  console.log(`  ${ok} ${check.name.padEnd(32)} ${display}`);
}

// MCP manifest ↔ environment consistency (docs/mcp/STATUS.md).
// The manifest issuer is generated from VITE_SUPABASE_PROJECT_ID, so the two must
// agree or MCP clients are pointed at another project. Missing inputs skip the
// check: CI and fresh checkouts carry no project ref and no manifest.
const MCP_MANIFEST_PATH = resolve(process.cwd(), ".lovable/mcp/manifest.json");
const mcpResult = checkMcpManifest({
  projectId: (
    process.env["VITE_SUPABASE_PROJECT_ID"] ??
    dotenv["VITE_SUPABASE_PROJECT_ID"] ??
    ""
  ).trim(),
  manifestText: existsSync(MCP_MANIFEST_PATH)
    ? readFileSync(MCP_MANIFEST_PATH, "utf8")
    : null,
});

switch (mcpResult.status) {
  case "ok":
    // Scope of this pass: it compares the values this script saw at prebuild time.
    // It says nothing about the deploy environment, and nothing about the issuer
    // baked into a generated bundle or the deployed MCP function, which are built
    // elsewhere from whatever values that build had.
    console.log(
      `  \x1b[32m✓\x1b[0m ${"mcp manifest issuer".padEnd(32)} matches VITE_SUPABASE_PROJECT_ID (this build shell only)`,
    );
    break;
  case "skipped":
    // Say why instead of passing silently: a skip is not a pass, and the reader
    // needs to know which input was missing before trusting the summary line.
    console.log(
      `  \x1b[2m·\x1b[0m ${"mcp manifest issuer".padEnd(32)} skipped — ` +
        (mcpResult.reason === "no-project-id"
          ? "VITE_SUPABASE_PROJECT_ID is not set"
          : ".lovable/mcp/manifest.json not found"),
    );
    break;
  case "invalid":
    // Deliberate: a corrupt manifest always fails the build, strict or not — it
    // is a broken repository state, not a policy toggle.
    errors.push(mcpResult.detail);
    console.log(
      `  \x1b[31m✗\x1b[0m ${"mcp manifest issuer".padEnd(32)} unreadable manifest`,
    );
    break;
  case "mismatch":
    // Warning by default: the manifest stays pinned to the old project until its
    // MCP-wave ADR is approved (docs/mcp/STATUS.md). STRICT_ENV_CHECK=1 turns this
    // into a build failure once the manifest is updated.
    if (process.env["STRICT_ENV_CHECK"] === "1") {
      errors.push(mcpResult.detail);
      console.log(
        `  \x1b[31m✗\x1b[0m ${"mcp manifest issuer".padEnd(32)} mismatch`,
      );
    } else {
      console.log(
        `  \x1b[33m!\x1b[0m ${"mcp manifest issuer".padEnd(32)} mismatch (warning only)`,
      );
      console.log(`    ${mcpResult.detail}`);
      console.log(
        "    الـmanifest محتاج تحديث — البند متسجل. Set STRICT_ENV_CHECK=1 to fail the build once the ADR lands.",
      );
    }
    break;
}

console.log("");

if (errors.length === 0) {
  console.log("✅ All environment variables look good.\n");
  process.exit(0);
}

console.error("❌ Environment validation failed:\n");
for (const err of errors) console.error(`   • ${err}`);
console.error(
  "\n   Fix these before deploying. .env is auto-managed by Lovable Cloud — " +
    "if values are missing, reconnect Cloud or add them in Project Settings.\n",
);

if (warnOnly) {
  console.warn("⚠️  --warn flag set: continuing despite errors.\n");
  process.exit(0);
}

process.exit(1);
