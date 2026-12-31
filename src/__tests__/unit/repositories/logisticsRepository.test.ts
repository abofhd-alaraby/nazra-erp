import { describe, it, expect, vi, beforeEach } from "vitest";

/**
 * خطأ المخزون لازم يوصل للمستخدم بأرقامه.
 *
 * الحارس `private.nz_stock_guard` بيرمي `STOCK_NEGATIVE` بالصنف والمطلوب
 * والمتاح (SQLSTATE NZ003)، ودوال الحركة بترمي `STOCK_NOT_AVAILABLE`
 * بـ SQLSTATE P0001. `mapRepoError` بيحوّل P0001 لرسالة عامة
 * («العملية مرفوضة من قبل قواعد العمل.») فالأرقام بتضيع، والفرق بين
 * «مفيش رصيد» و«الرصيد مش كافي» هو الفرق اللي المستخدم محتاجه عشان يقرر
 * يزوّد الكمية ولا يفتح مخزن تاني.
 */

const rpcMock = vi.fn();

vi.mock("@/integrations/supabase/client", () => ({
  supabase: {
    rpc: (...args: unknown[]) => rpcMock(...args),
    from: vi.fn(),
    auth: { getUser: vi.fn() },
  },
}));

const GENERIC_BUSINESS_RULE = "العملية مرفوضة من قبل قواعد العمل.";

async function postAndCatch(error: unknown): Promise<Error> {
  rpcMock.mockResolvedValueOnce({ data: null, error });
  const { deliveryNoteRepository } =
    await import("@/lib/repositories/logisticsRepository");
  try {
    await deliveryNoteRepository.post("dn-1");
  } catch (e) {
    return e as Error;
  }
  throw new Error("المتوقع throw، والدالة رجعت بنجاح");
}

describe("deliveryNoteRepository.post — أخطاء المخزون", () => {
  beforeEach(() => {
    rpcMock.mockReset();
  });

  it("بينادي post_delivery_note بالمعرّف الصح", async () => {
    rpcMock.mockResolvedValueOnce({ data: { success: true }, error: null });
    const { deliveryNoteRepository } =
      await import("@/lib/repositories/logisticsRepository");
    await deliveryNoteRepository.post("dn-1");
    expect(rpcMock).toHaveBeenCalledWith("post_delivery_note", {
      p_id: "dn-1",
    });
  });

  it("STOCK_NEGATIVE من الحارس (NZ003) بيوصل بأرقامه بدون البادئة", async () => {
    const err = await postAndCatch({
      code: "NZ003",
      message:
        "STOCK_NEGATIVE: الصنف «سلك نحاس» في مخزن «المخزن الرئيسي» — المطلوب صرف 60 والمتاح 41 والعجز 19",
    });

    expect(err.message).toBe(
      "الصنف «سلك نحاس» في مخزن «المخزن الرئيسي» — المطلوب صرف 60 والمتاح 41 والعجز 19",
    );
    expect(err.message).toContain("60");
    expect(err.message).toContain("41");
    expect(err.message).not.toContain("STOCK_");
    expect(err.message).not.toBe(GENERIC_BUSINESS_RULE);
  });

  it("STOCK_NOT_AVAILABLE بـ P0001 بيوصل بأرقامه — مش الرسالة العامة", async () => {
    const err = await postAndCatch({
      code: "P0001",
      message:
        "STOCK_NOT_AVAILABLE: الصنف «سلك نحاس» — المطلوب صرف 60 والمتاح 41",
    });

    expect(err.message).toBe("الصنف «سلك نحاس» — المطلوب صرف 60 والمتاح 41");
    expect(err.message).toContain("60");
    expect(err.message).toContain("41");
    expect(err.message).not.toBe(GENERIC_BUSINESS_RULE);
    expect(err.message).not.toContain("STOCK_");
  });

  it("P0001 مش مخزون بيفضل على الرسالة العامة — السلوك القديم ما اتغيّرش", async () => {
    const err = await postAndCatch({
      code: "P0001",
      message: "DOC-01: الإذن DN-001 اتخطى — حركة المخزون اتعملت قبل كده",
    });

    expect(err.message).toBe(GENERIC_BUSINESS_RULE);
  });

  it("سبب الخطأ الخام بيفضل مربوط بالخطأ اللي المستخدم شايفه", async () => {
    const original = {
      code: "P0001",
      message: "STOCK_NOT_AVAILABLE: الصنف «سلك» — المطلوب صرف 60 والمتاح 41",
    };
    const err = await postAndCatch(original);
    expect(err.message).toBe("الصنف «سلك» — المطلوب صرف 60 والمتاح 41");
    expect(err.cause).toBe(original);
  });

  it("خطأ المخزون بيمرّ على مصرف الأخطاء — مش بيعدّي صامت", async () => {
    // repoLogger بيسجّل عبر console.error في وضع التطوير، وده اللي vitest بيشغّله.
    const spy = vi.spyOn(console, "error").mockImplementation(() => {});
    const original = {
      code: "NZ003",
      message: "STOCK_NEGATIVE: الصنف «سلك» — المطلوب صرف 60 والمتاح 41",
    };
    const err = await postAndCatch(original);

    expect(err.message).toBe("الصنف «سلك» — المطلوب صرف 60 والمتاح 41");
    expect(spy).toHaveBeenCalled();
    const logged = spy.mock.calls.find((c) => c[0] === "[repo]");
    expect(logged, "repoLogger ما اتنداش لخطأ المخزون").toBeDefined();
    expect(logged?.[2]).toBe(original);
    spy.mockRestore();
  });
});
