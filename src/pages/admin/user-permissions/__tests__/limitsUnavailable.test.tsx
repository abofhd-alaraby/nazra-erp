import { render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
vi.mock("@/integrations/supabase/client", () => ({
  supabase: { from: () => ({}), rpc: async () => ({ data: null, error: null }) },
}));

import PermissionsV21View from "../PermissionsV21View";
import { limitsFeatureMissing } from "../useUserLimits";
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

describe("the ceilings panel when the migration is not applied", () => {
  it("reads the missing function as 'not enabled', not as a load failure", () => {
    expect(
      limitsFeatureMissing({
        code: "PGRST202",
        message:
          "Could not find the function public.get_user_limits(_user_id) in the schema cache",
      }),
    ).toBe(true);
    expect(
      limitsFeatureMissing({ code: "42883", message: "function does not exist" }),
    ).toBe(true);
    expect(
      limitsFeatureMissing({ code: "42501", message: "permission denied" }),
    ).toBe(false);
    expect(limitsFeatureMissing(null)).toBe(false);
  });

  it("says the feature is off, and does not claim the permissions screen failed", () => {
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
        limits={null}
        limitsStatus="unavailable"
        limitsSaving={false}
        limitsError={null}
        onSaveLimits={() => {}}
        initialSelected="limits"
      />,
    );

    const text = screen.getByTestId("permissions-v21").textContent ?? "";
    expect(text).toContain("مش متفعّلة");
    expect(text).toContain("ميجريشن السقوف محتاج يتطبّق الأول");
    expect(text).not.toContain("تعذّر تحميل سقوف المستخدم");
  });
});
