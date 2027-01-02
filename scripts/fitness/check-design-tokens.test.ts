import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";

/**
 * `check-design-tokens.mjs` has twice counted something other than what it says
 * it counts: the baseline's `_note` as a file, and a `#101` in a comment as a
 * colour. Its own fixtures live in `--self-test` so the counter and the cases
 * that pin it stay in one file; this runs them in the suite, so a change that
 * breaks them fails CI instead of failing a stranger's pull request later.
 */
const script = fileURLToPath(new URL("./check-design-tokens.mjs", import.meta.url));

describe("check-design-tokens self-test", () => {
  it("ignores comments and still counts real colours and sizes", () => {
    const result = spawnSync(process.execPath, [script, "--self-test"], {
      encoding: "utf8",
    });
    expect(result.stderr).toBe("");
    expect(result.status).toBe(0);
  });
});
