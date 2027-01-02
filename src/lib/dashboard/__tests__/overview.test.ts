import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, expect, it } from "vitest";
import {
  DASHBOARD_ERROR_MESSAGES,
  describeDashboardError,
  describeRepairFailure,
  describeTenantRepair,
  describeTenantRepairError,
  mapOverviewToFinancialKPIs,
} from "../overview";

/**
 * (مراجعة الشريك على #101، البندان ٤ و٧) الحساب الموقوف ومسار إصلاح العضوية:
 * الاتنين كانوا بيرجّعوا للمستخدم نصًا تقنيًا أو رسالة بتطلب منه حاجة التطبيق
 * نفسه يقدر يعملها. الاختبار بيقيس التحويل نفسه.
 */
describe("أخطاء اللوحة بتوصل بمعناها", () => {
  it("ACCOUNT_INACTIVE ⇒ تفسير عربي مفهوم، والرسالة الخام بتتحفظ في cause", () => {
    const raw = {
      message: "ACCOUNT_INACTIVE",
      details: "الحساب موقوف",
      code: "42501",
    };
    const err = describeDashboardError(raw);
    expect(err.message).toBe(DASHBOARD_ERROR_MESSAGES.inactive);
    expect(err.message).not.toContain("ACCOUNT_INACTIVE");
    expect((err.cause as { code?: string }).code).toBe("42501");
  });

  it("رسالة فيها ACCOUNT_INACTIVE جوّه نص أطول بتتحوّل كمان", () => {
    expect(
      describeDashboardError({ message: "error: ACCOUNT_INACTIVE raised" })
        .message,
    ).toBe(DASHBOARD_ERROR_MESSAGES.inactive);
  });

  it("خطأ مش معروف بيوصل بنصه بدل ما يتخبى", () => {
    expect(describeDashboardError({ message: "network down" }).message).toBe(
      "network down",
    );
  });
});

describe("فشل نداء الإصلاح مش «مفيش شركة»", () => {
  // (مراجعة الشريك، البند ٣) فشل الدالة نفسها ليه مسارين مختلفين.
  it("الدالة مش موجودة (ترتيب طرح) ⇒ رسالة «مفيش شركة»", () => {
    const err = describeRepairFailure({
      code: "PGRST202",
      message: "Could not find the function public.ensure_default_tenant",
    });
    expect(err.message).toBe(DASHBOARD_ERROR_MESSAGES.noTenant);
  });

  it("فشل شبكة/صلاحية ⇒ رسالة عطل، مش «مفيش شركة»", () => {
    const err = describeRepairFailure({ message: "Failed to fetch" });
    expect(err.message).toBe(DASHBOARD_ERROR_MESSAGES.repairUnavailable);
    expect(err.message).not.toBe(DASHBOARD_ERROR_MESSAGES.noTenant);
  });
});

describe("مسار إصلاح العضوية الافتراضية", () => {
  it("repaired/ok ⇒ إعادة المحاولة", () => {
    expect(describeTenantRepair("repaired").retry).toBe(true);
    expect(describeTenantRepair("ok").retry).toBe(true);
  });

  it("no_membership ⇒ رسالة «مفيش شركة»، مش إعادة محاولة", () => {
    const out = describeTenantRepair("no_membership");
    expect(out.retry).toBe(false);
    expect(out.message).toBe(DASHBOARD_ERROR_MESSAGES.noTenant);
  });

  // (مراجعة الشريك، البند ٧) التعدد بيتوقف ويسأل، ومابيختارش شركة.
  it("ambiguous ⇒ رسالة التعدد، مش اختيار صامت", () => {
    const out = describeTenantRepair("ambiguous");
    expect(out.retry).toBe(false);
    expect(out.message).toBe(DASHBOARD_ERROR_MESSAGES.ambiguousTenants);
  });

  // (مراجعة الشريك) ملف ناقص مش «حساب موقوف».
  it("no_profile ⇒ رسالة الملف الناقص، مش رسالة الإيقاف", () => {
    const out = describeTenantRepair("no_profile");
    expect(out.retry).toBe(false);
    expect(out.message).toBe(DASHBOARD_ERROR_MESSAGES.noProfile);
    expect(out.message).not.toBe(DASHBOARD_ERROR_MESSAGES.inactive);
  });

  it("inactive ⇒ رسالة الحساب الموقوف", () => {
    expect(describeTenantRepair("inactive").message).toBe(
      DASHBOARD_ERROR_MESSAGES.inactive,
    );
  });

  // (مراجعة الشريك، البند ٣) تسمية الخادم: قيمة تفعيل غير مضبوطة ≠ إيقاف.
  it("inactive مع profile_active_null ⇒ «مش مفعّل» مش «موقوف»", () => {
    const out = describeTenantRepair("inactive", { profile_active_null: true });
    expect(out.message).toBe(DASHBOARD_ERROR_MESSAGES.inactiveUnset);
    expect(out.message).not.toBe(DASHBOARD_ERROR_MESSAGES.inactive);
  });

  // (البند ٥) التشخيص بلا كتابة بيرجّع would_repair، والعميل بيكمّل بالنداء العادي.
  it("would_repair ⇒ إعادة المحاولة", () => {
    expect(describeTenantRepair("would_repair").retry).toBe(true);
  });

  // (٢ يناير، البند «الحالة المجهولة من الخادم») الحالة المجهولة ما بتاخدش تشخيصًا
  // مخترعًا: الرسالة القديمة كانت بتقول «فيه عضوية بلا افتراضية» لأي حالة مش في
  // القايمة — يعني العميل بيدّعي سببًا الخادم ما قالهوش.
  it("حالة غايبة/غريبة ⇒ «مش معروفة» صريحة، مش تشخيص مخترع", () => {
    for (const status of [undefined, null, "", "future_status_v2"]) {
      const out = describeTenantRepair(status as string | null | undefined);
      expect(out.retry).toBe(false);
      expect(out.message).toBe(DASHBOARD_ERROR_MESSAGES.repairUnknown);
      expect(out.message).not.toBe(DASHBOARD_ERROR_MESSAGES.noTenant);
    }
  });

  // (٢ يناير) أرضية وقت التشغيل لما الحارس النصي يفوت (حالة تطلع من متغيّر أو
  // `format()` أو `||`): الرسالة «مش معروفة»، والحالة الخام محفوظة في `cause`.
  it("الحالة الخام بتتحفظ في cause مع «مش معروفة» — أرضية لما الحارس النصي يفوت", () => {
    const out = describeTenantRepairError("future_status_v2");
    expect(out.retry).toBe(false);
    expect(out.error?.message).toBe(DASHBOARD_ERROR_MESSAGES.repairUnknown);
    expect((out.error?.cause as { status?: string }).status).toBe(
      "future_status_v2",
    );
    const missing = describeTenantRepairError(undefined);
    expect(
      (missing.error?.cause as { status?: string | null }).status,
    ).toBeNull();
    // الحالة المعروفة ما بتتحوّلش لخطأ
    expect(describeTenantRepairError("ok").retry).toBe(true);
  });

  // الحارس: الحالات اللي بيعلنها الخادم في الترحيل لازم تكون كلها مترجَمة. حالة
  // جديدة تتضاف للخادم بتوقّع الاختبار ده لحد ما العميل يعالجها — بدل ما المستخدم
  // يقرا «مش معروفة» أو تشخيصًا غلط من غير ما حد ياخد باله.
  it("كل حالة بيعلنها الترحيل ليها ترجمة — مفيش حالة جديدة بتعدّي بصمت", () => {
    const sql = readFileSync(
      resolve(
        process.cwd(),
        "supabase/migrations/20270101090000_w2_d1_default_tenant_repair.sql",
      ),
      "utf8",
    );
    const fromJson = [...sql.matchAll(/'status',\s*'([a-z_]+)'/g)].map(
      (m) => m[1],
    );
    // آخر حالة بتتولد من CASE مش من حرف ثابت. (مراجعة ٢ يناير) القايمة البيضا
    // `'(repaired|ok)'` كانت بتخلي أي حالة جديدة تطلع من فرع `CASE` (زي
    // `then 'skipped'`) تفوت الاتنين: `'status',` متبوع بـ`case` مش بنص، والحالة
    // الجديدة مش في القايمة — فالمجموعة تفضل تساوي القايمة والاختبار يعدّي.
    // النمط بقى أي حرف صغير بعد then/else، فالحالة الجديدة بتفشل بصوت عالي.
    const fromCase = [...sql.matchAll(/(?:then|else)\s+'([a-z_]+)'/g)].map(
      (m) => m[1],
    );
    const server = [...new Set([...fromJson, ...fromCase])].sort();
    expect(server).toEqual([
      "ambiguous",
      "inactive",
      "no_membership",
      "no_profile",
      "ok",
      "repaired",
      "unauthenticated",
      "would_repair",
    ]);
    for (const status of server) {
      expect(describeTenantRepair(status).message).not.toBe(
        DASHBOARD_ERROR_MESSAGES.repairUnknown,
      );
    }
  });
});

describe("خريطة رد الخادم", () => {
  it("الهامش المحجوب بيفضل null لحد الكارت (مش صفر)", () => {
    const mapped = mapOverviewToFinancialKPIs(
      {
        gross_margin_value: null,
        gross_margin_pct: null,
        integrity: { margin_state: "suspect_rows", suspect_rows: 1 },
      },
      0,
    );
    expect(mapped.grossMarginValue).toBeNull();
    expect(mapped.grossMarginPct).toBeNull();
    expect(mapped.integrity?.margin_state).toBe("suspect_rows");
  });

  it("العدادات الفاضية بتتحوّل صفر، وحقل الهامش لأ", () => {
    const mapped = mapOverviewToFinancialKPIs({}, 0);
    expect(mapped.pendingApprovals).toBe(0);
    expect(mapped.grossMarginValue).toBeNull();
  });
});
