import { describe, expect, it } from "vitest";
import {
  changedLimits,
  clearedLimits,
  fullLimits,
  parseLimitInput,
  resolveLimit,
  stateOfOverride,
  type LimitKey,
  type LimitState,
} from "../limitInput";

/**
 * The acceptance matrix: nine inputs the partner named, against the three states a ceiling can be
 * in. "inherit" and "block" never look at the text, so a failed parse cannot become a null payload.
 */
const INPUTS = ["", "0", "-5", "12.5", "abc", "1e9", "0x10", "Infinity", "50000"] as const;

/** what each input means when the row is a custom ceiling */
const EXPECTED: Record<string, number | "error"> = {
  "": "error",
  "0": 0,
  "-5": "error",
  "12.5": 12.5,
  abc: "error",
  "1e9": "error",
  "0x10": "error",
  Infinity: "error",
  "50000": 50000,
};

const STATES: LimitState[] = ["inherit", "block", "limit"];

describe("resolveLimit: nine inputs against three states", () => {
  for (const state of STATES) {
    for (const input of INPUTS) {
      it(`${state} + "${input}"`, () => {
        const got = resolveLimit(state, input, "money");
        if (state === "inherit") {
          expect(got).toEqual({ ok: true, value: null });
          return;
        }
        if (state === "block") {
          expect(got).toEqual({ ok: true, value: 0 });
          return;
        }
        const want = EXPECTED[input];
        if (want === "error") {
          expect(got.ok).toBe(false);
          if (!got.ok) expect(got.error.length).toBeGreaterThan(0);
        } else {
          expect(got).toEqual({ ok: true, value: want });
        }
      });
    }
  }
});

describe("parseLimitInput: the grammar", () => {
  it("accepts Latin digits, grouping and two decimals", () => {
    expect(parseLimitInput("50000")).toEqual({ ok: true, value: 50000 });
    expect(parseLimitInput("50,000")).toEqual({ ok: true, value: 50000 });
    expect(parseLimitInput("1,234.5")).toEqual({ ok: true, value: 1234.5 });
    expect(parseLimitInput("12.50")).toEqual({ ok: true, value: 12.5 });
    expect(parseLimitInput("12,5")).toEqual({ ok: true, value: 12.5 });
  });

  it("accepts Arabic-Indic digits and the Arabic decimal separator", () => {
    expect(parseLimitInput("١٢٣٤")).toEqual({ ok: true, value: 1234 });
    expect(parseLimitInput("١٢٫٥")).toEqual({ ok: true, value: 12.5 });
    expect(parseLimitInput("٥٠٬٠٠٠")).toEqual({ ok: true, value: 50000 });
  });

  it("refuses a third decimal, two dots, and a malformed grouping", () => {
    expect(parseLimitInput("1.234").ok).toBe(false);
    expect(parseLimitInput("1.2.3").ok).toBe(false);
    expect(parseLimitInput("12,34,567").ok).toBe(false);
    expect(parseLimitInput("1,50,000").ok).toBe(false);
  });

  it("refuses a sign, letters, hex, exponents and Infinity instead of coercing them", () => {
    for (const bad of ["-5", "-0.5", "abc", "1e9", "0x10", "Infinity", "NaN", "١٢٣abc"]) {
      expect(parseLimitInput(bad).ok, bad).toBe(false);
    }
  });
});

describe("resolveLimit: the percentage kind", () => {
  it("refuses above 100 and accepts 100", () => {
    expect(resolveLimit("limit", "150", "percent").ok).toBe(false);
    expect(resolveLimit("limit", "100", "percent")).toEqual({ ok: true, value: 100 });
    expect(resolveLimit("limit", "100.01", "percent").ok).toBe(false);
  });

  it("has no upper bound for money", () => {
    expect(resolveLimit("limit", "1000000000", "money")).toEqual({
      ok: true,
      value: 1000000000,
    });
  });
});

describe("stateOfOverride: the three states the database reads", () => {
  it("maps null, 0 and a number", () => {
    expect(stateOfOverride(null)).toBe("inherit");
    expect(stateOfOverride(0)).toBe("block");
    expect(stateOfOverride(50000)).toBe("limit");
  });
});

const row = (invoice: number | null, credit: number | null, discount: number | null) =>
  ({ invoice, credit, discount }) as Record<LimitKey, number | null>;

describe("changedLimits: only what the user touched", () => {
  it("sends nothing when nothing changed", () => {
    expect(changedLimits(row(null, 0, 10), row(null, 0, 10))).toEqual({});
  });

  it("sends only the changed key, so an untouched ceiling cannot be cleared by a save", () => {
    expect(changedLimits(row(500, 0, 10), row(null, 0, 10))).toEqual({ invoice: 500 });
    expect(changedLimits(row(500, 0, 10), row(500, 0, 10))).toEqual({});
  });

  it("carries an explicit state: null for inherit, 0 for block, the number for a limit", () => {
    expect(changedLimits(row(null, 0, 25), row(500, 100, 10))).toEqual({
      invoice: null,
      credit: 0,
      discount: 25,
    });
  });
});

describe("clearedLimits: what needs a confirmation", () => {
  it("lists only a ceiling that existed and is being removed", () => {
    expect(clearedLimits(row(null, 0, 10), row(500, 0, 10))).toEqual(["invoice"]);
    expect(clearedLimits(row(null, null, 10), row(500, 100, 10))).toEqual([
      "invoice",
      "credit",
    ]);
  });

  it("does not ask when the ceiling was already inherited, or when a value is only changed", () => {
    expect(clearedLimits(row(null, null, null), row(null, null, null))).toEqual([]);
    expect(clearedLimits(row(600, null, null), row(500, null, null))).toEqual([]);
    expect(clearedLimits(row(0, null, null), row(500, null, null))).toEqual([]);
  });
});

describe("fullLimits: the payload is the whole state, never a diff", () => {
  it("carries all three keys even when only one moved", () => {
    const payload = fullLimits(row(500, null, null));
    expect(Object.keys(payload).sort()).toEqual(["credit", "discount", "invoice"]);
    expect(payload).toEqual({ invoice: 500, credit: null, discount: null });
  });

  it("spells the state out: inherit is an explicit null, block is 0, a limit is the number", () => {
    expect(fullLimits(row(null, 0, 25))).toEqual({
      invoice: null,
      credit: 0,
      discount: 25,
    });
  });

  it("sends the untouched ceilings too, so no save depends on a missing key meaning anything", () => {
    const saved = row(7000, 3000, 5);
    const next = row(500, 3000, 5);
    // what changed is one key...
    expect(changedLimits(next, saved)).toEqual({ invoice: 500 });
    // ...what is sent is all three, with the two the user did not touch stated as they are
    expect(fullLimits(next)).toEqual({ invoice: 500, credit: 3000, discount: 5 });
  });
});
