/**
 * restoreLimits — سقوف الاسترجاع كدوال نقية.
 *
 * مش جوّه `index.ts` عشان تتختبر بلا شبكة وبلا قاعدة: اختبارات الدوال التانية
 * (`index_test.ts`) بتضرب دالة منشورة بـ`fetch`، وسقف 50000 صف بالطريقة دي
 * معناه استرجاع حقيقي. هنا نفس المنطق اللي الدالة بتنفّذه، متختبر بـvitest في
 * `src/__tests__/security/restore-limits.test.ts`.
 *
 * الأرقام مقيسة على البيانات الفعلية (٣٠ ديسمبر ٢٠٢٦): أكبر نسخة 0.76 MB من
 * JSON و1,528 صف، وأكبر جدول 228 صف (invoices). السقوف بتدي ~10× مساحة،
 * وبتمنع إن الطلب الكبير ياخد الـworker في OOM (ذاكرة الـworker 256MB،
 * يعني انهيار مش رفض).
 */

/** 8 MB للطلب الواحد. مش ممكن يترفع من العميل — التقسيم هو الحل. */
export const MAX_BODY_BYTES = 8 * 1024 * 1024;
/** سقف الصفوف الإجمالي في الطلب الواحد. */
export const MAX_TOTAL_ROWS = 50_000;
/** سقف أمان لكل جدول لما المستدعي ما يبعتش `row_limits`. */
export const DEFAULT_TABLE_ROW_LIMIT = 20_000;

export const BODY_TOO_LARGE_HELP =
  "السقف 8 ميجابايت للطلب الواحد ومش ممكن يترفع من العميل. " +
  "قسّم الاسترجاع على أكتر من طلب: مجموعة جداول في كل طلب " +
  "(مثلًا customers + products في طلب، والفواتير في طلب تاني)، " +
  "واستخدم row_limits لتحديد عدد الصفوف لكل جدول.";

export const ROW_LIMIT_HELP =
  "السقف 50000 صف إجمالي في الطلب الواحد. قسّم الاستعادة على أكتر من طلب، " +
  "أو حدّد row_limits لكل جدول عشان كل طلب يبقى أصغر.";

export type BodyReadResult =
  | { ok: true; value: unknown }
  | { ok: false; reason: "too_large"; observed: number | null }
  | { ok: false; reason: "bad_json" };

/**
 * يقرا الجسم بعدّاد بايتات ويرفض عند السقف قبل ما يفكّ JSON.
 * `Content-Length` لو موجود بيوقف الطلب من غير ما يتقرا بايت واحد، ولو مش
 * موجود (chunked) العدّاد هو اللي بيوقف. السقف مش بيتخطى في الحالتين.
 */
export async function readJsonCapped(req: Request): Promise<BodyReadResult> {
  const declared = req.headers.get("content-length");
  if (declared !== null) {
    const n = Number(declared);
    if (Number.isFinite(n) && n > MAX_BODY_BYTES) {
      return { ok: false, reason: "too_large", observed: n };
    }
  }
  if (!req.body) {
    return { ok: false, reason: "bad_json" };
  }
  const reader = req.body.getReader();
  let received = 0;
  const chunks: Uint8Array[] = [];
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    received += value.byteLength;
    if (received > MAX_BODY_BYTES) {
      try {
        await reader.cancel();
      } catch {
        // الإلغاء مش مضمون بعد تجاوز السقف؛ الرفض أهم من الإلغاء
      }
      return { ok: false, reason: "too_large", observed: received };
    }
    chunks.push(value);
  }
  let text: string;
  try {
    const merged = new Uint8Array(received);
    let offset = 0;
    for (const c of chunks) {
      merged.set(c, offset);
      offset += c.byteLength;
    }
    text = new TextDecoder().decode(merged);
  } catch {
    return { ok: false, reason: "bad_json" };
  }
  try {
    return { ok: true, value: JSON.parse(text) };
  } catch {
    return { ok: false, reason: "bad_json" };
  }
}

/** مجموع صفوف الجداول المطلوبة في الطلب — قبل أي كتابة وقبل أي شغل على الصفوف. */
export function countRequestedRows(data: unknown, tables: string[]): number {
  if (!data || typeof data !== "object") return 0;
  const source = data as Record<string, unknown>;
  let total = 0;
  for (const table of tables) {
    const rows = source[table];
    if (Array.isArray(rows)) total += rows.length;
  }
  return total;
}

export interface RowCapResult<T> {
  rows: T[];
  truncated: number;
  /** True لما القطع يحصل بالسقف الافتراضي، مش بقيمة المستدعي. */
  truncatedByDefault: boolean;
}

/**
 * الافتراضي بيحكم لما مفيش قيمة صريحة. القيمة الصريحة بتتحترم حتى لو أعلى من
 * الافتراضي: الافتراضي سقف أمان مش سقف نهائي.
 */
export function applyRowCaps<T>(allRows: T[], explicitCap?: number): RowCapResult<T> {
  const hasExplicitCap =
    typeof explicitCap === "number" &&
    Number.isInteger(explicitCap) &&
    explicitCap >= 0;
  const cap = hasExplicitCap ? (explicitCap as number) : DEFAULT_TABLE_ROW_LIMIT;
  const isCapped = cap < allRows.length;
  const rows = isCapped ? allRows.slice(0, cap) : allRows;
  return {
    rows,
    truncated: isCapped ? allRows.length - rows.length : 0,
    truncatedByDefault: isCapped && !hasExplicitCap,
  };
}
