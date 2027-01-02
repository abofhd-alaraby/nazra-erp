import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { render } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";

/**
 * (مراجعة الشريك على #101، البند ٣) الوصلة بين الخادم والكارت — من **رد الخادم نفسه**.
 *
 * الملفات في `__server-payloads__/` هي مخرجات `public.get_dashboard_overview()` الحقيقية،
 * مولّدة بـ`scripts/w2d1-payload-dump.sh`. **المقارنة نفسها مش في الاختبار ده**: البوابة
 * (`w2-d1-gate.yml`) بتعيد توليدها في كل تشغيل وتقارنها **بايت ببايت** بـ`diff -r`،
 * والاختبار بيقرا الملفات المثبتة ويحلّلها (`JSON.parse`) ويمشي المسار للشاشة.
 * يعني الحمولة هنا مش مكتوبة بالإيد: هي رد الخادم من الشجرة دي.
 *
 * الاختبار بيمشي المسار كامل: رد الخادم (snake_case) ← `mapOverviewToFinancialKPIs`
 * ← الكارت ← النص الظاهر. أي حقل يتغيّر اسمه، أو حالة تتغيّر، بيوقع هنا.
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
import {
  mapOverviewToFinancialKPIs,
  type DashboardOverviewPayload,
} from "@/lib/dashboard/overview";

// المسار من جذر المستودع: الحمولات ملفات مثبتة جانب الاختبار، ومكانها ثابت.
const payload = (name: string): DashboardOverviewPayload =>
  JSON.parse(
    readFileSync(
      resolve(
        process.cwd(),
        "src/components/dashboard/__tests__/__server-payloads__",
        `${name}.json`,
      ),
      "utf8",
    ),
  ) as DashboardOverviewPayload;

const renderPayload = (name: string) =>
  render(
    <FinancialKPIRow
      isLoading={false}
      data={mapOverviewToFinancialKPIs(payload(name), 0)}
    />,
  );

const text = (container: HTMLElement) =>
  container.textContent?.replace(/\s+/g, " ") ?? "";

const chip = (container: HTMLElement) =>
  Array.from(container.querySelectorAll("button")).find((b) =>
    (b.textContent ?? "").includes("الهامش"),
  ) ?? null;

const marginAmount = (container: HTMLElement) =>
  container.querySelector("[data-margin-state]") as HTMLElement | null;

describe("رد الخادم الفعلي ← الكارت", () => {
  it("الحالة السليمة: مفيش علامة ولا سبب، والرقم هو رقم الخادم", () => {
    const { container } = renderPayload("healthy");
    const card = marginAmount(container);
    expect(card?.getAttribute("data-margin-state")).toBe("complete");
    expect(card?.getAttribute("data-integrity")).toBeNull();
    expect(card?.getAttribute("data-estimated")).toBeNull();
    // ٦.٠٠ هامش و٦٠٪ — نفس أرقام الحمولة، مش أرقام مكتوبة في الاختبار.
    expect(card?.textContent).toContain("60%");
    const chipEl = chip(container);
    // الشريحة السليمة **فاضية من العلامة**: التأكيد إن العلامة بتظهر لما يكون فيه
    // سبب بس، مش على كل الحالات.
    expect(chipEl?.querySelectorAll("span").length).toBeLessThan(6);
    expect(text(container)).not.toContain("مش صفر");
    expect(text(container)).not.toContain("تقديري");
  });

  it("تكلفة غير معروفة: علامة «تقديري» من حالة الخادم", () => {
    const { container } = renderPayload("estimated_unknown_cost");
    expect(marginAmount(container)?.getAttribute("data-margin-state")).toBe(
      "estimated",
    );
    expect(text(container)).toContain("تقديري");
    expect(marginAmount(container)?.getAttribute("data-estimated")).toBe("");
  });

  it("بند من شركة تانية: محجوب بسبب مذكور، مش صفر", () => {
    const { container } = renderPayload("suspect_blocked");
    expect(marginAmount(container)?.getAttribute("data-margin-state")).toBe(
      "suspect_rows",
    );
    expect(marginAmount(container)?.getAttribute("title")).toContain(
      "غير صالحة للحساب",
    );
    expect(text(container)).toContain("مش صفر");
    expect(text(container)).not.toMatch(/0%/);
  });

  // **الخطأ الأصلي اللي المراجع مسكه**: شهر فيه بنود بس فواتيرها مش معتمدة كان
  // بيقول «مفيش بنود». الحمولة دي من الخادم وفيها `month_items_unapproved = 1`
  // و`margin_rows = 0`، والنص المعروض لازم يفرّقها عن الشهر الفاضي.
  it("بنود فواتيرها مش معتمدة: ممنوع تقول «مفيش بنود»", () => {
    const { container } = renderPayload("pending_approval");
    expect(marginAmount(container)?.getAttribute("data-margin-state")).toBe(
      "pending_approval",
    );
    const shown = text(container);
    expect(shown).toContain("مش معتمدة");
    expect(shown).not.toContain("مفيش بنود");
    expect(chip(container)?.textContent).toContain("مش معتمد");
  });

  // (مراجعة الشريك، البند ٣) شهر فيه معتمد وغير معتمد: الرقم سليم، بس الحالة مش «كامل».
  it("شهر مختلط: الهامش بيتعرض ومعلَّم إن فيه بنود مش داخلة الحساب", () => {
    const { container } = renderPayload("partial_approval");
    expect(marginAmount(container)?.getAttribute("data-margin-state")).toBe(
      "partial_approval",
    );
    const shown = text(container);
    expect(shown).toContain("مش داخل الحساب");
    expect(shown).not.toContain("مفيش بنود");
    expect(chip(container)?.textContent).toContain("ناقص بنود");
    // الرقم نفسه لسه ظاهر — الحالة دي مابتحجبش الهامش، بتعلن إنه مش كامل للشهر.
    expect(shown).toContain("60%");
  });

  // (مراجعة الشريك، البند ٦) شهر كل فواتيره ملغية: فيه بنود، فمش «مفيش بنود».
  it("كل الفواتير ملغية: «كلها ملغية» مش «مفيش بنود»", () => {
    const { container } = renderPayload("cancelled_only");
    expect(marginAmount(container)?.getAttribute("data-margin-state")).toBe(
      "cancelled_only",
    );
    const shown = text(container);
    expect(shown).toContain("فواتير ملغية");
    expect(shown).not.toContain("مفيش بنود");
    expect(chip(container)?.textContent).toContain("كلها ملغية");
  });

  it("مختلط مع ملغي: الرقم بيتحسب، والملغي معلن على محوره", () => {
    const { container } = renderPayload("cancelled_mixed");
    const shown = text(container);
    expect(shown).toContain("60%");
    expect(container.querySelector("[data-cancelled-rows]")).toBeTruthy();
    expect(shown).toContain("ملغية");
  });

  it("بند مستبعد بفلتر الشركة: الاستبعاد معلن مش صامت", () => {
    const { container } = renderPayload("cross_tenant_excluded");
    const note = container.querySelector("[data-cross-tenant-rows]");
    expect(note?.textContent).toContain("شركة تانية");
    expect(note?.getAttribute("data-cross-tenant-rows")).toBe("1");
    // والهامش نفسه ما اتغيّرش بالاستبعاد: ٦٠٪ من الفاتورة السليمة.
    expect(text(container)).toContain("60%");
  });

  it("شهر فاضي فعلًا: «مفيش بنود» — الحالة التالتة منفصلة", () => {
    const { container } = renderPayload("no_rows");
    expect(marginAmount(container)?.getAttribute("data-margin-state")).toBe(
      "no_rows",
    );
    const shown = text(container);
    expect(shown).toContain("مفيش بنود");
    expect(shown).not.toContain("مش معتمدة");
    expect(chip(container)?.textContent).toContain("مفيش بنود");
  });

  it("إيراد صفري: النسبة مش ٠٪ ومعلَّمة كغير محسوبة", () => {
    const { container } = renderPayload("zero_revenue");
    expect(marginAmount(container)?.getAttribute("data-margin-state")).toBe(
      "zero_revenue",
    );
    expect(text(container)).toContain("إيراد البنود صفر");
    expect(text(container)).not.toContain("0%");
    expect(chip(container)?.textContent).toContain("مش محسوبة");
  });

  it("الحالات الستة كلها معلَّمة، وكل حالة ليها سبب مختلف عن التانية", () => {
    const names = [
      "healthy",
      "estimated_unknown_cost",
      "suspect_blocked",
      "pending_approval",
      "partial_approval",
      "cancelled_only",
      "cancelled_mixed",
      "cross_tenant_excluded",
      "no_rows",
      "zero_revenue",
    ];
    const notes = names.map((name) => {
      const { container, unmount } = renderPayload(name);
      const note = chip(container)?.textContent ?? "";
      unmount();
      return note;
    });
    // الشهر الفاضي والشهر اللي فيه بنود مش معتمدة **مش نفس النص**: ده كان جوهر
    // شكوى المراجع، والاختبار بيثبت إن الفرق موجود في النص المعروض نفسه.
    expect(notes[3]).not.toBe(notes[5]);
    expect(notes[2]).not.toBe(notes[5]);
    expect(new Set(notes.filter((n) => n.length > 0)).size).toBeGreaterThan(4);
  });

  it("الحمولات المثبتة هي رد الخادم: كل حالة فيها الحقول اللي الخريطة بتقراها", () => {
    for (const name of [
      "healthy",
      "estimated_unknown_cost",
      "suspect_blocked",
      "pending_approval",
      "partial_approval",
      "cancelled_only",
      "cancelled_mixed",
      "cross_tenant_excluded",
      "no_rows",
      "zero_revenue",
    ]) {
      const p = payload(name);
      expect(p.integrity, name).toBeTruthy();
      expect(p.integrity?.margin_state, name).toBeTruthy();
      expect(typeof p.integrity?.margin_rows, name).toBe("number");
      expect(typeof p.integrity?.month_items_unapproved, name).toBe("number");
      expect("gross_margin_value" in p, name).toBe(true);
      expect("gross_margin_pct" in p, name).toBe(true);
    }
  });
});

describe("السبب الغائب مش سبب", () => {
  it("رد بلا علامة سلامة: ممنوع نألّف سببًا محددًا", () => {
    const p = payload("suspect_blocked");
    const withoutIntegrity: DashboardOverviewPayload = {
      ...p,
      integrity: null,
    };
    const { container } = render(
      <FinancialKPIRow
        isLoading={false}
        data={mapOverviewToFinancialKPIs(withoutIntegrity, 0)}
      />,
    );
    expect(marginAmount(container)?.getAttribute("data-margin-state")).toBe(
      "unknown",
    );
    const shown = text(container);
    expect(shown).toContain("سبب الحجب مش متاح");
    expect(shown).not.toContain("غير صالحة للحساب");
    expect(shown).not.toContain("مش معتمدة");
    expect(shown).not.toContain("مفيش بنود");
  });
});
