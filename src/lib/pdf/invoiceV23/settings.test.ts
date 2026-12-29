import { describe, expect, it } from "vitest";
import { resolveSettings, resolveUnit } from "./settings";
import { toInvoiceV23Data } from "./model";

describe("invoice v23 defaults", () => {
  it("uses قطعة for products without units", () => {
    expect(resolveUnit(null)).toBe("قطعة");
    expect(resolveUnit(" ")).toBe("قطعة");
    expect(resolveUnit(" كرتونة ")).toBe("كرتونة");
  });
  it("uses red #dc2626 and exactly six approved columns without stored settings", () => {
    const s = resolveSettings(null);
    expect(s.primaryColor).toBe("#dc2626");
    expect(s.columns.map((c) => c.id)).toEqual([
      "index",
      "item",
      "unit",
      "quantity",
      "price",
      "total",
    ]);
  });
  it("rejects unsafe stored colors", () => {
    expect(
      resolveSettings({ primary_color: "</style><script>" }).primaryColor,
    ).toBe("#dc2626");
    expect(resolveSettings({ primary_color: "#abcdef" }).primaryColor).toBe(
      "#abcdef",
    );
  });
  it("keeps the tax row switch on by default; the document decides the rest", () => {
    expect(resolveSettings(null).sections.taxRow).toBe(true);
    expect(resolveSettings({ primary_color: "#dc2626" }).sections.taxRow).toBe(
      true,
    );
  });

  it("carries the stored tax and its snapshot rate into the print document", () => {
    const d = toInvoiceV23Data(
      {
        invoice_number: "QA-2",
        created_at: "2026-12-29",
        subtotal: 1000,
        tax_amount: 140,
        tax_rate: 14,
        total_amount: 1140,
        paid_amount: 0,
      },
      [],
      null,
    );
    expect(d.tax).toBe(140);
    expect(d.taxRate).toBe(14);
    expect(d.total).toBe(1140);
  });

  it("displays stored totals and two-decimal remaining without changing tax calculations", () => {
    const d = toInvoiceV23Data(
      {
        invoice_number: "QA",
        created_at: "2026-11-29",
        subtotal: 100,
        total_amount: 114,
        paid_amount: 10,
      },
      [],
      null,
    );
    expect(d.total).toBe(114);
    expect(d.remaining).toBe(104);
  });
});
