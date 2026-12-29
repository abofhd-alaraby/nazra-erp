import { describe, expect, it } from "vitest";

import { checkMcpManifest, expectedMcpIssuer } from "./mcp-manifest";

const PROJECT_ID = "duturldzxmligtqhnzwx";
const OTHER_ID = "npwofemokwddtutugmas";

function manifest(issuer: string): string {
  return JSON.stringify({ version: 1, auth: { type: "oauth", issuer } });
}

describe("checkMcpManifest", () => {
  it("passes when the manifest issuer matches the project ref", () => {
    const result = checkMcpManifest({
      projectId: PROJECT_ID,
      manifestText: manifest(expectedMcpIssuer(PROJECT_ID)),
    });
    expect(result.status).toBe("ok");
  });

  it("reports a mismatch with both issuers", () => {
    const result = checkMcpManifest({
      projectId: PROJECT_ID,
      manifestText: manifest(expectedMcpIssuer(OTHER_ID)),
    });
    expect(result.status).toBe("mismatch");
    if (result.status !== "mismatch") return;
    expect(result.actualIssuer).toBe(expectedMcpIssuer(OTHER_ID));
    expect(result.expectedIssuer).toBe(expectedMcpIssuer(PROJECT_ID));
    expect(result.detail).toContain(expectedMcpIssuer(OTHER_ID));
    expect(result.detail).toContain(expectedMcpIssuer(PROJECT_ID));
  });

  it("treats a missing issuer as a mismatch, not a pass", () => {
    const result = checkMcpManifest({
      projectId: PROJECT_ID,
      manifestText: "{}",
    });
    expect(result.status).toBe("mismatch");
  });

  it("reports invalid JSON as invalid", () => {
    const result = checkMcpManifest({
      projectId: PROJECT_ID,
      manifestText: "{ not json",
    });
    expect(result.status).toBe("invalid");
    if (result.status !== "invalid") return;
    expect(result.detail).toContain("not readable JSON");
  });

  it("skips when the project ref is empty", () => {
    expect(
      checkMcpManifest({ projectId: "   ", manifestText: manifest("x") })
        .status,
    ).toBe("skipped");
  });

  it("skips when the manifest is absent", () => {
    const result = checkMcpManifest({
      projectId: PROJECT_ID,
      manifestText: null,
    });
    expect(result.status).toBe("skipped");
    if (result.status !== "skipped") return;
    expect(result.reason).toBe("no-manifest");
  });
});
