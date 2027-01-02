// @lovable.dev/vite-tanstack-config already includes the following — do NOT add them manually
// or the app will break with duplicate plugins:
//   - TanStack devtools (dev-only, first), tanstackStart, viteReact, tailwindcss, tsConfigPaths,
//     nitro (build-only using cloudflare as a default target), VITE_* env injection, @ path alias,
//     React/TanStack dedupe, error logger plugins, and sandbox detection (port/host/strictPort).
// You can pass additional config via defineConfig({ vite: { ... }, etc... }) if needed.
import { defineConfig } from "@lovable.dev/vite-tanstack-config";
import { mcpPlugin } from "@lovable.dev/mcp-js/stacks/supabase/vite";
import path from "node:path";
import fs from "node:fs";
import type { Plugin } from "vite";

// Build stamp computed once per build (EnvironmentBadge / AboutSystemCard / update detection).
const BUILD_TIME = new Date().toISOString();
const BUILD_ID = `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 6)}`;
// The commit this bundle was built from. Vercel exports VERCEL_GIT_COMMIT_SHA for every build;
// VITE_COMMIT_SHA wins when set explicitly. "unknown" outside a git-backed build.
const COMMIT_SHA =
  (
    process.env.VITE_COMMIT_SHA ||
    process.env.VERCEL_GIT_COMMIT_SHA ||
    process.env.CF_PAGES_COMMIT_SHA ||
    "unknown"
  )
    .trim()
    .slice(0, 40) || "unknown";

/** Emits /version.json with the same buildId/buildTime inlined into the bundle. */
function versionJsonPlugin(): Plugin {
  return {
    name: "lvbl-version-json",
    configResolved() {
      try {
        const publicDir = path.resolve(process.cwd(), "public");
        if (fs.existsSync(publicDir)) {
          fs.writeFileSync(
            path.join(publicDir, "version.json"),
            JSON.stringify(
              {
                buildId: BUILD_ID,
                buildTime: BUILD_TIME,
                commitSha: COMMIT_SHA,
              },
              null,
              2,
            ),
          );
        }
      } catch {
        /* non-fatal */
      }
    },
  };
}

/**
 * Production build only: swap the doc-glob module for an empty stub so internal
 * docs (docs/**, scripts/audits/output/**, e2e/**, tests) never become public assets.
 */
function prodKnowledgeStubPlugin(): Plugin {
  return {
    name: "prod-knowledge-stub",
    apply: "build",
    enforce: "pre",
    load(id) {
      if (id.replace(/\\/g, "/").endsWith("/src/lib/knowledge/sources.ts")) {
        return fs.readFileSync(
          path.resolve(process.cwd(), "src/lib/knowledge/sources.prod.ts"),
          "utf-8",
        );
      }
      return null;
    },
  };
}

export default defineConfig({
  tanstackStart: {
    // Redirect TanStack Start's bundled server entry to src/server.ts (our SSR error wrapper).
    // nitro/vite builds from this
    server: { entry: "server" },
  },
  vite: {
    define: {
      __BUILD_TIME__: JSON.stringify(BUILD_TIME),
      __BUILD_ID__: JSON.stringify(BUILD_ID),
      __COMMIT_SHA__: JSON.stringify(COMMIT_SHA),
    },
    plugins: [prodKnowledgeStubPlugin(), versionJsonPlugin(), mcpPlugin()],
    // mcpPlugin() regenerates supabase/functions/mcp/index.ts on every build and
    // takes the OAuth issuer host from VITE_SUPABASE_PROJECT_ID; without it the
    // plugin falls back to the neutral project_id in supabase/config.toml
    // (nazra-local) and bakes a ref no project answers to. Build with the
    // production ref set — `npm run postbuild` (scripts/check-mcp-generated.mjs)
    // fails the build if a placeholder slips through. See docs/mcp/STATUS.md.
  },
});
