import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import PermissionsV21View from "../PermissionsV21View";
import { LIVE_CATALOG_43 } from "@/lib/permissions/__tests__/catalogLive43";
import { ACTIONS, SECTIONS } from "@/lib/permissions/sections";
import type { V21Raw } from "../useV21Draft";

// jsdom has no ResizeObserver; the screen watches its two horizontal strips with one.
class ResizeObserverStub {
  observe() {}
  unobserve() {}
  disconnect() {}
}
(globalThis as unknown as { ResizeObserver: unknown }).ResizeObserver =
  ResizeObserverStub;

/**
 * The screen is rendered against the measured 43-row catalog and five granted invoice rows, so every
 * "X من Y" on the page is checked against the same numbers the user would see. Invoices is the section
 * with 14 catalog rows: 4 actions + 14 = 18 rows, five of them granted.
 */
const granted = new Set([
  "invoices.view",
  "invoices.create",
  "invoices.print",
  "invoices.export",
  "invoices.apply_discount",
]);

const raw: V21Raw = {
  catalog: LIVE_CATALOG_43,
  sectionRows: SECTIONS.flatMap((s) =>
    ACTIONS.map((a) => ({
      section: s.key,
      action: a,
      role: granted.has(`${s.key}.${a}`),
      override: null,
    })),
  ),
  itemRows: LIVE_CATALOG_43.map((c) => ({
    key: c.key,
    role: granted.has(c.key),
    override: null,
  })),
};

function renderScreen() {
  return render(
    <PermissionsV21View
      status="ready"
      userName="مستخدم تجريبي"
      roleName="محاسب"
      isSystemRole={false}
      isAdminUser={false}
      templates={[]}
      raw={raw}
      unknown={false}
      saving={false}
      onSavePermissions={() => {}}
      onSaveApprovals={() => {}}
      onLoadTemplate={async () => null}
    />,
  );
}

describe("every counter on the screen agrees", () => {
  it("invoices reads 5 من 18 in the card header, the filter, the row under the table and the sidebar", () => {
    const { container } = renderScreen();
    const card = screen.getByTestId("permissions-v21");
    const text = card.textContent ?? "";

    // the card header: granted rows of the same 18
    expect(text.match(/5 من 18 صلاحية/g) ?? []).toHaveLength(1);
    // the row under the table: rows shown of the same 18
    expect(text.match(/18 من 18 صلاحية/g) ?? []).toHaveLength(1);
    // the "all" filter segment
    expect(text).toContain("الكل 18");
    // the sidebar row of invoices
    const sectionCounts = Array.from(container.querySelectorAll(".cc")).map(
      (el) => el.textContent?.replace(/\s+/g, " ").trim(),
    );
    expect(sectionCounts).toContain("5 من 18");
    // and no counter anywhere still says 17
    expect(text).not.toContain("من 17");
  });

  it("the group row and the user card add up the same pairs", () => {
    const { container } = renderScreen();
    const text = screen.getByTestId("permissions-v21").textContent ?? "";
    // sales group: customers 6 + quotations 10 + sales_orders 9 + invoices 18 + payments 5 = 48
    const groupCounts = Array.from(container.querySelectorAll(".gct")).map(
      (el) => el.textContent?.replace(/\s+/g, " ").trim(),
    );
    expect(groupCounts).toContain("5 من 48");
    // user card: 4 × 18 sections + 43 catalog rows = 115
    expect(text).toContain("من 115 صلاحية");
  });
});
