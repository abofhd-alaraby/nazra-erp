/**
 * سطر الضريبة في الفاتورة المطبوعة.
 *
 * البيانات كانت متقاسة في settings.test.ts، لكن اللي بيترسم في HTML ماكانش
 * متغطي: التستات كانت بتقول «المفتاح مفتوح» وماتقولش «السطر ظهر». الملف ده
 * بيقفل الفجوة دي على نفس الدالة اللي بتطبع فعلًا.
 */
import { describe, expect, it } from "vitest";
import { toInvoiceV23Data } from "./model";
import { resolveSettings } from "./settings";
import { renderInvoiceV23Html } from "./renderHtml";

function render(taxAmount: number, taxRate: number, switchOn = true): string {
  const data = toInvoiceV23Data(
    {
      invoice_number: "INV-2026-00001",
      created_at: "2026-12-29",
      subtotal: 1000,
      discount_amount: 0,
      tax_amount: taxAmount,
      tax_rate: taxRate,
      total_amount: 1000 + taxAmount,
      paid_amount: 0,
    },
    [],
    null,
  );
  const settings = resolveSettings({ primary_color: "#dc2626" });
  settings.sections.taxRow = switchOn;
  return renderInvoiceV23Html(data, settings, [[]]);
}

describe("printed invoice · tax row", () => {
  it("prints the rate and the amount when the invoice carries tax", () => {
    const html = render(140, 14);
    expect(html).toContain("الضريبة 14%");
    expect(html).toContain("140.00");
  });

  it("places the row between the discount and the invoice total", () => {
    const html = render(140, 14);
    const discount = html.indexOf("الخصم");
    const tax = html.indexOf("الضريبة");
    const total = html.indexOf("إجمالي الفاتورة");
    expect(discount).toBeGreaterThan(-1);
    expect(tax).toBeGreaterThan(discount);
    expect(total).toBeGreaterThan(tax);
  });

  it("prints no tax row when the invoice has no tax", () => {
    expect(render(0, 0)).not.toContain("الضريبة");
  });

  it("prints no tax row when the switch is off, even with tax", () => {
    expect(render(140, 14, false)).not.toContain("الضريبة");
  });

  it("never prints a zero tax row", () => {
    expect(render(0, 14)).not.toContain("الضريبة");
  });
});
