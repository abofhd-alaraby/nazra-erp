import { describe, expect, it } from "vitest";
import { paginateRows, FIRST_BUDGET, CONT_BUDGET, LAYOUT } from "./paginate";

describe("measured A4 invoice pagination", () => {
  for (const count of [1, 12, 25, 60]) {
    it(`keeps all ${count} rows in order with room for the last-page block`, () => {
      const heights = Array.from({ length: count }, () => 34.5);
      const pages = paginateRows(heights);
      expect(pages.flat()).toEqual(heights.map((_, n) => n));
      pages.forEach((page, n) => {
        const used = page.reduce((a, i) => a + (heights[i] ?? 0), 0);
        expect(
          used + (n === pages.length - 1 ? LAYOUT.lastPageReserve : 0),
        ).toBeLessThanOrEqual(n === 0 ? FIRST_BUDGET : CONT_BUDGET);
      });
      expect(pages.length).toBe(
        count === 1 || count === 12 ? 1 : count === 25 ? 2 : 3,
      );
    });
  }
  it("creates a final totals page rather than clipping a full page", () => {
    expect(
      paginateRows([40, 40], { first: 80, cont: 100, reserve: 30 }),
    ).toEqual([[0, 1], []]);
  });
  it("uses actual multiline row height", () => {
    expect(
      paginateRows([20, 70, 20], { first: 100, cont: 100, reserve: 30 }),
    ).toEqual([[0, 1], [2]]);
  });
  it("rejects a row larger than an A4 page instead of dropping content", () => {
    expect(() => paginateRows([1200])).toThrow("exceeds");
  });
});
