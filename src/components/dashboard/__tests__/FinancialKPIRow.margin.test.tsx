import { render } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";

/**
 * (مراجعة 101، البندان ٢ و٩) الكارت بيقرر **لكل حقل**، مش للكارت كله.
 * الحالة اللي كانت بتضيع: الخادم بيحجب النسبة بس (بسط ومقام من مجموعتين) وبيرجّع
 * قيمة الهامش سليمة — والكارت كان بيحوّلها لـ«غير متاح» ويقول إن الرقم ناقص.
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
  Array.from(container.querySelectorAll("p")).find(
    (p) => p.hasAttribute("data-integrity") || p.hasAttribute("data-estimated"),
  ) ?? null;

const cardText = (container: HTMLElement) =>
  container.textContent?.replace(/\s+/g, " ") ?? "";

describe("FinancialKPIRow — الهامش المحجوب جزئيًا", () => {
  it("النسبة والقيمة موجودين: الكارت بيعرض النسبة ومفيش علامة نقص", () => {
    const { container } = render(
      <FinancialKPIRow
        isLoading={false}
        data={{ ...base, grossMarginValue: 250, grossMarginPct: 25 }}
      />,
    );
    expect(cardText(container)).toContain("25%");
    expect(cardText(container)).not.toContain("غير متاح");
    expect(
      marginCard(container)?.getAttribute("data-estimated") ?? null,
    ).toBeNull();
  });

  it("النسبة بس محجوبة: القيمة السليمة بتظهر، والنص بيقول إن الناقص هو النسبة", () => {
    const { container } = render(
      <FinancialKPIRow
        isLoading={false}
        data={{
          ...base,
          grossMarginValue: 250,
          grossMarginPct: null,
          integrity: {
            code: "DASHBOARD_DATA_INCOMPLETE",
            partial_fields: ["gross_margin_pct"],
            basis_rows: 1,
          },
        }}
      />,
    );
    const text = cardText(container);
    // القيمة (٢٥٠) ظاهرة كرقم الكارت نفسه، والناقص المعلن هو النسبة مش الرقم.
    expect(text).toContain("250");
    expect(text).toContain("النسبة غير متاحة");
    expect(text).not.toContain("بيانات ناقصة");
    expect(marginCard(container)?.textContent).toContain("250");
    expect(marginCard(container)?.getAttribute("data-integrity")).toBe(
      "DASHBOARD_DATA_INCOMPLETE",
    );
  });

  it("الاتنين محجوبين: «غير متاح» بالسبب، ومفيش صفر", () => {
    const { container } = render(
      <FinancialKPIRow
        isLoading={false}
        data={{
          ...base,
          grossMarginValue: null,
          grossMarginPct: null,
          integrity: {
            code: "DASHBOARD_DATA_INCOMPLETE",
            partial_fields: ["gross_margin_value", "gross_margin_pct"],
            suspect_rows: 1,
          },
        }}
      />,
    );
    const text = cardText(container);
    expect(text).toContain("غير متاح");
    expect(text).toContain("مش صفر");
    expect(text).not.toMatch(/0%/);
  });

  it("تكلفة غير معروفة: القيمة بتظهر متعلَّمة كتقديرية", () => {
    const { container } = render(
      <FinancialKPIRow
        isLoading={false}
        data={{
          ...base,
          grossMarginValue: 250,
          grossMarginPct: 25,
          integrity: {
            code: null,
            estimated_fields: ["gross_margin_value"],
            unknown_cost_rows: 2,
          },
        }}
      />,
    );
    expect(cardText(container)).toContain("تقديري");
    expect(marginCard(container)?.getAttribute("data-estimated")).toBe("");
  });
});

describe("FinancialKPIRow — الموبايل والأساس", () => {
  // (مراجعة ١٠١، البند ٢) العلامة بقت بتسمّي **الحالة** («محجوب») بدل «ناقص» العام اللي
  // كان بيغطي تلات أسباب مختلفة بنفس الكلمة.
  it("الشريحة المحمولة بتحمل علامة «محجوب» والسبب في title", () => {
    const { container } = render(
      <FinancialKPIRow
        isLoading={false}
        data={{
          ...base,
          grossMarginValue: null,
          grossMarginPct: null,
          integrity: {
            code: "DASHBOARD_DATA_INCOMPLETE",
            partial_fields: ["gross_margin_value", "gross_margin_pct"],
            suspect_rows: 1,
          },
        }}
      />,
    );
    const chip = Array.from(container.querySelectorAll("button")).find((b) =>
      (b.textContent ?? "").includes("الهامش"),
    );
    expect(chip?.textContent).toContain("محجوب");
    expect(chip?.textContent).not.toContain("مفيش بنود");
    expect(chip?.getAttribute("title")).toBeTruthy();
    expect(chip?.getAttribute("aria-label")).toContain("محجوب");
  });

  it("الشريحة المحمولة بتحمل علامة «تقديري» لما التكلفة مجهولة", () => {
    const { container } = render(
      <FinancialKPIRow
        isLoading={false}
        data={{
          ...base,
          grossMarginValue: 250,
          grossMarginPct: 25,
          integrity: { code: null, estimated_fields: ["gross_margin_value"] },
        }}
      />,
    );
    const chip = Array.from(container.querySelectorAll("button")).find((b) =>
      (b.textContent ?? "").includes("الهامش"),
    );
    expect(chip?.textContent).toContain("تقديري");
  });

  it("أساس النسبة مكتوب، وعدد الفواتير المختلفة بيتقال", () => {
    const { container } = render(
      <FinancialKPIRow
        isLoading={false}
        data={{
          ...base,
          grossMarginValue: 250,
          grossMarginPct: 25,
          integrity: {
            code: null,
            margin_basis: "line_items",
            basis_rows: 3,
          },
        }}
      />,
    );
    const note = container.querySelector("[data-margin-basis]");
    expect(note?.textContent).toContain("إيراد البنود");
    expect(note?.textContent).toContain("3");
  });

  it("شهر بلا بنود: السبب بيقول مفيش بنود مش «بنود شركة تانية»", () => {
    const { container } = render(
      <FinancialKPIRow
        isLoading={false}
        data={{
          ...base,
          grossMarginValue: null,
          grossMarginPct: null,
          integrity: {
            code: null,
            margin_rows: 0,
            partial_fields: ["gross_margin_value", "gross_margin_pct"],
          },
        }}
      />,
    );
    const card = marginCard(container);
    expect(card?.getAttribute("title")).toContain("مفيش بنود");
  });
});

describe("FinancialKPIRow — السبب ظاهر على الموبايل كنص", () => {
  const chipFor = (container: HTMLElement) =>
    Array.from(container.querySelectorAll("button")).find((b) =>
      (b.textContent ?? "").includes("الهامش"),
    );

  it("بنود مش من شركتنا: السبب نفسه نص ظاهر في الشريحة، مش سمة", () => {
    const { container } = render(
      <FinancialKPIRow
        isLoading={false}
        data={{
          ...base,
          grossMarginValue: null,
          grossMarginPct: null,
          integrity: {
            code: "DASHBOARD_DATA_INCOMPLETE",
            partial_fields: ["gross_margin_value", "gross_margin_pct"],
            suspect_rows: 1,
          },
        }}
      />,
    );
    expect(chipFor(container)?.textContent).toContain("بنود غير صالحة للحساب");
  });

  it("النسبة المحجوبة: الشريحة بتقول إن الرقم هو الهامش", () => {
    const { container } = render(
      <FinancialKPIRow
        isLoading={false}
        data={{
          ...base,
          grossMarginValue: 250,
          grossMarginPct: null,
          integrity: {
            code: "DASHBOARD_DATA_INCOMPLETE",
            partial_fields: ["gross_margin_pct"],
          },
        }}
      />,
    );
    expect(chipFor(container)?.textContent).toContain("النسبة غير متاحة");
  });

  it("شهر بلا بنود: الشريحة بتقول مفيش بنود ومش صفر", () => {
    const { container } = render(
      <FinancialKPIRow
        isLoading={false}
        data={{
          ...base,
          grossMarginValue: null,
          grossMarginPct: null,
          integrity: {
            code: null,
            margin_rows: 0,
            partial_fields: ["gross_margin_value", "gross_margin_pct"],
          },
        }}
      />,
    );
    expect(chipFor(container)?.textContent).toContain("مفيش بنود الشهر");
  });
});

describe("FinancialKPIRow — بنود موجودة بس غير صالحة للحساب", () => {
  const invalid = {
    ...base,
    grossMarginValue: null,
    grossMarginPct: null,
    integrity: {
      code: "DASHBOARD_DATA_INCOMPLETE",
      margin_rows: 2,
      suspect_rows: 1,
      partial_fields: ["gross_margin_value", "gross_margin_pct"],
    },
  };

  it("الشريحة بتقول «غير صالحة للحساب» والعدد، مش «مفيش بنود»", () => {
    const { container } = render(
      <FinancialKPIRow isLoading={false} data={invalid} />,
    );
    const chip = Array.from(container.querySelectorAll("button")).find((b) =>
      (b.textContent ?? "").includes("الهامش"),
    );
    expect(chip?.textContent).toContain("بنود غير صالحة للحساب");
    expect(chip?.textContent).toContain("1");
    expect(chip?.textContent).not.toContain("مفيش بنود");
  });

  it("الكارت بيفرّق بين الحالتين في السبب", () => {
    const { container } = render(
      <FinancialKPIRow isLoading={false} data={invalid} />,
    );
    const card = marginCard(container);
    expect(card?.getAttribute("title")).toContain("غير صالحة للحساب");
    expect(card?.getAttribute("title")).not.toContain("مفيش بنود");
  });

  it("صفر بنود فعلًا لسه بيقول «مفيش بنود»", () => {
    const { container } = render(
      <FinancialKPIRow
        isLoading={false}
        data={{
          ...base,
          grossMarginValue: null,
          grossMarginPct: null,
          integrity: {
            code: null,
            margin_rows: 0,
            suspect_rows: 0,
            partial_fields: ["gross_margin_value", "gross_margin_pct"],
          },
        }}
      />,
    );
    const card = marginCard(container);
    expect(card?.getAttribute("title")).toContain("مفيش بنود");
  });
});
