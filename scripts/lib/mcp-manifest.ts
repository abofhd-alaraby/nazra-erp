/**
 * MCP manifest ↔ environment consistency (docs/mcp/STATUS.md).
 *
 * `.lovable/mcp/manifest.json` carries the OAuth issuer the MCP server publishes.
 * The issuer is generated from `VITE_SUPABASE_PROJECT_ID` (`src/lib/mcp/index.ts`),
 * so a stale manifest points MCP clients at another project and every token is
 * rejected. Kept as a pure function so the behaviour is testable without running
 * the build.
 */

export type McpManifestResult =
  | { status: "ok"; expectedIssuer: string }
  | { status: "skipped"; reason: "no-project-id" | "no-manifest" }
  | { status: "invalid"; detail: string }
  | {
      status: "mismatch";
      expectedIssuer: string;
      actualIssuer: string;
      detail: string;
    };

export function expectedMcpIssuer(projectId: string): string {
  return `https://${projectId.trim()}.supabase.co/auth/v1`;
}

export function checkMcpManifest(input: {
  projectId: string;
  manifestText: string | null;
}): McpManifestResult {
  const projectId = input.projectId.trim();
  if (!projectId) return { status: "skipped", reason: "no-project-id" };
  if (input.manifestText === null)
    return { status: "skipped", reason: "no-manifest" };

  const expectedIssuer = expectedMcpIssuer(projectId);

  let actualIssuer: string;
  try {
    const parsed = JSON.parse(input.manifestText) as {
      auth?: { issuer?: unknown };
    };
    actualIssuer =
      typeof parsed.auth?.issuer === "string" ? parsed.auth.issuer.trim() : "";
  } catch (err) {
    return {
      status: "invalid",
      detail: `.lovable/mcp/manifest.json is not readable JSON: ${(err as Error).message}`,
    };
  }

  if (actualIssuer === expectedIssuer) return { status: "ok", expectedIssuer };

  return {
    status: "mismatch",
    expectedIssuer,
    actualIssuer,
    detail: `.lovable/mcp/manifest.json auth.issuer is "${actualIssuer || "(empty)"}" but VITE_SUPABASE_PROJECT_ID implies "${expectedIssuer}"`,
  };
}
