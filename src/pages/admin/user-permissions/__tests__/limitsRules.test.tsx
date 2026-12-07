import { render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";

vi.mock("@/integrations/supabase/client", () => ({
  supabase: { from: () => ({}), rpc: async () => ({ data: null, error: null }) },
}));

import PermissionsV21View from "../PermissionsV21View";
import type { LimitsView } from "../LimitsPanel";
import { LIVE_CATALOG_43 } from "@/lib/permissions/__tests__/catalogLive43";
import { ACTIONS, SECTIONS } from "@/lib/permissions/sections";
import type { V21Raw } from "../useV21Draft";

class ResizeObserverStub {
  observe() {}
  unobserve() {}
  disconnect() {}
}
(globalThis as unknown as { ResizeObserver: unknown }).ResizeObserver =
  ResizeObserverStub;

const raw: V21Raw = {
  catalog: LIVE_CATALOG_43,
  sectionRows: SECTIONS.flatMap((s) =>
    ACTIONS.map((a) => ({ section: s.key, action: a, role: false, override: null })),
  ),
  itemRows: LIVE_CATALOG_43.map((c) => ({
    key: c.key,
    role: false,
    override: null,
  })),
};

const limits = (over: Partial<LimitsView> = {}): LimitsView => ({
  invoice: { override: 50000, role: 100000 },
  credit: { override: null, role: 200000 },
  discount: { override: 10, role: 15 },
  suspended: false,
  supportsSuspend: true,
  ...over,
});

const renderPanel = (limitsView: LimitsView) =>
  render(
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
      limits={limitsView}
      limitsStatus="ready"
      limitsSaving={false}
      limitsError={null}
      onSaveLimits={() => {}}
      initialSelected="limits"
    />,
  );

describe("the stop switch against an older get_user_limits", () => {
  it("is not offered when the deployed function cannot store it", () => {
    renderPanel(limits({ supportsSuspend: false }));

    expect(screen.queryByRole("switch", { name: "إيقاف المستخدم" })).toBeNull();
    const text = screen.getByTestId("permissions-v21").textContent ?? "";
    expect(text).toContain("الإيقاف لسه مش متفعّل");
    expect(text).toContain("ميجريشن السقوف يتطبّق الأول");
    // the tag describes the control, not the user: "not available now", never "not enabled",
    // which reads as a state of the user rather than of the switch
    expect(text).toContain("مش متاح دلوقتي");
  });

  it("is offered, and reads as a real switch, when the function supports it", () => {
    renderPanel(limits());

    expect(screen.getByRole("switch", { name: "إيقاف المستخدم" })).toBeTruthy();
  });
});

describe("a ceiling typed above the role's", () => {
  it("says what will actually be enforced", () => {
    renderPanel(
      limits({ invoice: { override: 150000, role: 100000 } }),
    );

    const text = screen.getByTestId("permissions-v21").textContent ?? "";
    expect(text).toContain("الفعلي: 100,000.00 ج.م");
    expect(text).toContain("الأعلى من سقف الدور مش بيتنفّذ");
  });

  it("says nothing when the ceiling is below the role's", () => {
    renderPanel(limits({ invoice: { override: 50000, role: 100000 } }));

    const text = screen.getByTestId("permissions-v21").textContent ?? "";
    expect(text).not.toContain("الأعلى من سقف الدور مش بيتنفّذ");
  });
});
