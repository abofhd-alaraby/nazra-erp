import { render } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";

/**
 * (مراجعة الشريك على #101) الكارت بيقرا **حالة الهامش من الخادم** ومابيستنتجهاش.
 * الحالات المغطّاة هنا هي نفس الحالات اللي `get_dashboard_overview` بيبعتها،
 * وكل واحدة ليها علامة وسبب ظاهر مختلف — والسبب الغائب/غير المعروف بيطلع
 * «سبب غير متاح» مش سبب مُختلق.
 */
vi.mock("@/hooks/useSectionAccess", () => ({
  useSectionAccess: () => ({ can: () => true, isAdmin: true }),
}));
vi.mock("@/lib/router-compat", () => ({ useNavigate: () => () => {} }));
vi.mock("@/lib/prefetch", () => ({ prefetchByPath: () => {} }));
vi.mock("@/components/reports/BasisNote", () => ({
  BasisNote: () => <span data-testid="basis-note" />,
}));

import { FinancialKPIRow } from "../FinancialKPIRow";

const base = {
  todayRevenue: 0,
  mtdRevenue: 1000,
  outstandingAR: 0,
  overdueAR: 0,
  cashBalance: 0,
  pendingApprovals: 0,
  dsoDays: null,
  moneyRestricted: false,
};

const marginCard = (container: HTMLElement) =>
  (container.querySelector("[data-margin-state]") as HTMLElement | null) ??
  null;

const chip = (container: HTMLElement) =>
  Array.from(container.querySelectorAll("button")).find((b) =>
    (b.textContent ?? "").includes("الهامش"),
  ) ?? null;

const text = (container: HTMLElement) =>
  container.textContent?.replace(/\s+/g, " ") ?? "";

const renderWith = (data: Parameters<typeof FinancialKPIRow>[0]["data"]) =>
  render(<FinancialKPIRow isLoading={false} data={data} />);

describe("الحالة بتتقرا من الخادم", () => {
  it("complete: مفيش علامة ولا سبب", () => {
    const { container } = renderWith({
      ...base,
      grossMarginValue: 250,
      grossMarginPct: 25,
      integrity: { code: null, margin_state: "complete", margin_rows: 3 },
    });
    expect(marginCard(container)?.getAttribute("data-margin-state")).toBe(
      "complete",
    );
    expect(text(container)).not.toContain("تقديري");
    expect(text(container)).not.toContain("مش صفر");
    expect(chip(container)?.textContent).not.toContain("محجوب");
  });

  it("estimated: علامة تقديري وسبب ظاهر كنص", () => {
    const { container } = renderWith({
      ...base,
      grossMarginValue: 250,
      grossMarginPct: 25,
      integrity: {
        code: null,
        margin_state: "estimated",
        estimated_fields: ["gross_margin_value"],
        unknown_cost_rows: 2,
      },
    });
    expect(text(container)).toContain("تقديري");
    expect(marginCard(container)?.getAttribute("data-estimated")).toBe("");
  });

  it("suspect_rows: محجوب بسبب مذكور، مش صفر", () => {
    const { container } = renderWith({
      ...base,
      grossMarginValue: null,
      grossMarginPct: null,
      integrity: {
        code: "DASHBOARD_DATA_INCOMPLETE",
        margin_state: "suspect_rows",
        suspect_rows: 1,
        margin_rows: 2,
        partial_fields: ["gross_margin_value", "gross_margin_pct"],
      },
    });
    expect(chip(container)?.textContent).toContain("محجوب");
    expect(text(container)).toContain("غير صالحة للحساب");
    expect(text(container)).toContain("مش صفر");
    expect(text(container)).not.toMatch(/0%/);
  });

  // (البند ٣) الشهر المختلط: الهامش سليم لكن فيه بنود مش معتمدة — ممنوع يقول «كامل».
  it("partial_approval: الرقم بيتعرض، والحالة مش «كامل»", () => {
    const { container } = renderWith({
      ...base,
      grossMarginValue: 60,
      grossMarginPct: 60,
      integrity: {
        code: "DASHBOARD_MARGIN_PARTIAL_APPROVAL",
        margin_state: "partial_approval",
        margin_rows: 1,
        month_items_unapproved: 2,
      },
    });
    expect(marginCard(container)?.getAttribute("data-margin-state")).toBe(
      "partial_approval",
    );
    expect(chip(container)?.textContent).toContain("ناقص بنود");
    expect(text(container)).toContain("مش داخل الحساب");
    expect(text(container)).toContain("2");
  });

  it("pending_approval: مش «مفيش بنود»", () => {
    const { container } = renderWith({
      ...base,
      grossMarginValue: null,
      grossMarginPct: null,
      integrity: {
        code: "DASHBOARD_MARGIN_PENDING_APPROVAL",
        margin_state: "pending_approval",
        margin_rows: 0,
        month_items_unapproved: 1,
        partial_fields: ["gross_margin_value", "gross_margin_pct"],
      },
    });
    expect(chip(container)?.textContent).toContain("مش معتمد");
    expect(text(container)).toContain("مش معتمدة");
    expect(text(container)).not.toContain("مفيش بنود");
  });

  it("no_rows: «مفيش بنود» بس لما مفيش بنود فعلًا", () => {
    const { container } = renderWith({
      ...base,
      grossMarginValue: null,
      grossMarginPct: null,
      integrity: {
        code: "DASHBOARD_MARGIN_NO_ROWS",
        margin_state: "no_rows",
        margin_rows: 0,
        month_items_unapproved: 0,
        partial_fields: ["gross_margin_value", "gross_margin_pct"],
      },
    });
    expect(text(container)).toContain("مفيش بنود");
    expect(text(container)).not.toContain("مش معتمدة");
  });

  it("zero_revenue: النسبة مش ٠٪", () => {
    const { container } = renderWith({
      ...base,
      grossMarginValue: 0,
      grossMarginPct: null,
      integrity: {
        code: "DASHBOARD_MARGIN_ZERO_REVENUE",
        margin_state: "zero_revenue",
        margin_rows: 1,
        partial_fields: ["gross_margin_pct"],
      },
    });
    expect(text(container)).toContain("إيراد بنود الشهر صفر");
    expect(text(container)).not.toContain("0%");
  });
});

describe("السبب الغائب أو غير المعروف مش سبب", () => {
  it("integrity موجودة بلا margin_state: «سبب غير متاح» مش «صفوف مشتبهة»", () => {
    const { container } = renderWith({
      ...base,
      grossMarginValue: null,
      grossMarginPct: null,
      integrity: {
        code: "DASHBOARD_DATA_INCOMPLETE",
        suspect_rows: 0,
        partial_fields: ["gross_margin_value", "gross_margin_pct"],
      },
    });
    expect(marginCard(container)?.getAttribute("data-margin-state")).toBe(
      "unknown",
    );
    expect(text(container)).toContain("سبب الحجب مش متاح");
    expect(text(container)).not.toContain("غير صالحة للحساب");
    expect(text(container)).not.toContain("مش معتمدة");
  });

  it("حالة من الخادم مش معروفة للعرض: «سبب غير متاح» مش استنتاج", () => {
    const { container } = renderWith({
      ...base,
      grossMarginValue: null,
      grossMarginPct: null,
      integrity: {
        code: "DASHBOARD_SOMETHING_NEW",
        margin_state: "future_state_v2",
        suspect_rows: 1,
        partial_fields: ["gross_margin_value", "gross_margin_pct"],
      },
    });
    expect(marginCard(container)?.getAttribute("data-margin-state")).toBe(
      "unknown",
    );
    expect(text(container)).toContain("سبب الحجب مش متاح");
    // العداد بيقول صف مشتبه، وبرضه ممنوع يخترع السبب من العداد.
    expect(text(container)).not.toContain("غير صالحة للحساب");
  });

  it("integrity غايبة خالص: نفس الشيء", () => {
    const { container } = renderWith({
      ...base,
      grossMarginValue: null,
      grossMarginPct: null,
      integrity: null,
    });
    expect(marginCard(container)?.getAttribute("data-margin-state")).toBe(
      "unknown",
    );
    expect(text(container)).toContain("سبب الحجب مش متاح");
  });

  it("integrity غايبة والرقم سليم: مفيش سبب يتقال", () => {
    const { container } = renderWith({
      ...base,
      grossMarginValue: 250,
      grossMarginPct: 25,
      integrity: null,
    });
    expect(marginCard(container)?.getAttribute("data-margin-state")).toBe(
      "complete",
    );
    expect(text(container)).not.toContain("سبب الحجب مش متاح");
  });
});

describe("«كامل» مع نسبة محجوبة لازم يبقى معاه سببه", () => {
  it("حالة complete والنسبة null: السبب بيظهر مع الرقم", () => {
    const { container } = renderWith({
      ...base,
      grossMarginValue: 250,
      grossMarginPct: null,
      integrity: {
        code: null,
        margin_state: "complete",
        partial_fields: ["gross_margin_pct"],
      },
    });
    expect(marginCard(container)?.getAttribute("data-margin-state")).toBe(
      "pct_withheld",
    );
    expect(text(container)).toContain("250");
    expect(text(container)).toContain("النسبة غير متاحة");
  });
});

describe("الشريحة على الموبايل", () => {
  it("السبب نص ظاهر في الشريحة، والشريحة ليها حد أقصى للعرض", () => {
    const { container } = renderWith({
      ...base,
      grossMarginValue: null,
      grossMarginPct: null,
      integrity: {
        code: "DASHBOARD_DATA_INCOMPLETE",
        margin_state: "suspect_rows",
        suspect_rows: 1,
        margin_rows: 2,
        partial_fields: ["gross_margin_value", "gross_margin_pct"],
      },
    });
    const chipEl = chip(container);
    // السبب الكامل ظاهر كنص (مش في title بس) — الموبايل ماعندهوش hover.
    expect(chipEl?.textContent).toContain("الهامش محجوب");
    expect(chipEl?.className).toContain("max-w-");
    const noteSpan = Array.from(chipEl?.querySelectorAll("span") ?? []).find(
      (s) => (s.textContent ?? "").includes("الهامش محجوب"),
    );
    expect(noteSpan?.className).toContain("whitespace-normal");
    expect(noteSpan?.className).toContain("text-2xs");
  });

  it("الكارت على المكتب بيعرض السبب في سطر ظاهر مش في تلميح بس", () => {
    const { container } = renderWith({
      ...base,
      grossMarginValue: null,
      grossMarginPct: null,
      integrity: {
        code: "DASHBOARD_MARGIN_PENDING_APPROVAL",
        margin_state: "pending_approval",
        margin_rows: 0,
        month_items_unapproved: 1,
        partial_fields: ["gross_margin_value", "gross_margin_pct"],
      },
    });
    expect(text(container)).toContain("مش معتمدة");
    expect(marginCard(container)?.getAttribute("title")).toBeTruthy();
  });
});
