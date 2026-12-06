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
import { loadEnv, type Plugin } from "vite";

// Build stamp computed once per build (EnvironmentBadge / AboutSystemCard / update detection).
const BUILD_TIME = new Date().toISOString();
const BUILD_ID = `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 6)}`;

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
            JSON.stringify({ buildId: BUILD_ID, buildTime: BUILD_TIME }, null, 2),
          );
        }
      } catch {
        /* non-fatal */
      }
    },
  };
}

/**
 * Fails a production build when VITE_SUPABASE_PROJECT_ID is missing, empty, not a 20-letter ref, or different from the current project. The MCP plugin writes this value
 * into supabase/functions/mcp/index.ts (OAuth issuer) and the app head, so a silent "project-ref-unset" would ship.
 */
const EXPECTED_PROJECT_REF = "duturldzxmligtqhnzwx";

function requireProjectRefPlugin(): Plugin {
  return {
    name: "require-supabase-project-ref",
    apply: "build",
    config(_c, { mode }) {
      const v = (
        process.env.VITE_SUPABASE_PROJECT_ID ??
        loadEnv(mode, process.cwd(), "VITE_").VITE_SUPABASE_PROJECT_ID ??
        ""
      ).trim();
      if (!v) {
        throw new Error(
          "Build stopped: VITE_SUPABASE_PROJECT_ID is missing or empty. Set it to the Supabase project ref (duturldzxmligtqhnzwx) in the build environment.",
        );
      }
      if (!/^[a-z]{20}$/.test(v)) {
        throw new Error(
          "Build stopped: VITE_SUPABASE_PROJECT_ID is not a Supabase project ref (20 lowercase letters).",
        );
      }
      if (v !== EXPECTED_PROJECT_REF) {
        throw new Error(
          `Build stopped: VITE_SUPABASE_PROJECT_ID does not match the current project ${EXPECTED_PROJECT_REF}. The old project is not allowed.`,
        );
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
    },
    plugins: [requireProjectRefPlugin(), prodKnowledgeStubPlugin(), versionJsonPlugin(), mcpPlugin()],
  },
});
