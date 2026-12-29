/**
 * Repository Base Contract
 * ------------------------------------------------------------
 * كل ما يخص الوصول لقاعدة البيانات يجب أن يمرّ عبر طبقة الـ
 * repositories. هذا الملف يوفّر:
 *
 *  - أنواع موحّدة للترقيم/الفرز/الفلترة (RepoListParams/RepoListResult).
 *  - BaseRepository<T, F, S> كعقد مرجعي للـ CRUD.
 *  - mapRepoError: تحويل أخطاء Postgres إلى رسائل عربية موحّدة.
 *  - buildRange: مساعد لتحويل (page,pageSize) إلى range(from,to).
 *
 * ملاحظات:
 *  - tenant_id يُحقن تلقائياً عبر RLS؛ الـ repos لا تتعامل معه يدوياً
 *    إلا في RPCs خاصة (انظر useTenant.ts و SECURITY DEFINER).
 *  - الـ Zod parsing مسؤولية كل repo (مثال: customerRepository).
 */

import type { PostgrestError } from "@supabase/supabase-js";

// ============================================
// Common types
// ============================================

export interface RepoSort<K extends string = string> {
  key: K;
  direction: "asc" | "desc" | null;
}

export interface RepoPagination {
  page: number;
  pageSize: number;
}

export interface RepoListParams<F = unknown, K extends string = string> {
  filters?: F;
  sort?: RepoSort<K>;
  pagination?: RepoPagination;
}

export interface RepoListResult<T> {
  data: T[];
  count: number;
}

export interface BaseRepository<T, F = unknown, S extends string = string> {
  findAll(params: RepoListParams<F, S>): Promise<RepoListResult<T>>;
  findById(id: string): Promise<T | null>;
  create(payload: Partial<T>): Promise<T>;
  update(id: string, payload: Partial<T>): Promise<void>;
  delete(id: string): Promise<void>;
}

// ============================================
// Helpers
// ============================================

export function buildRange(pagination?: RepoPagination): { from: number; to: number } | null {
  if (!pagination) return null;
  const from = Math.max(0, (pagination.page - 1) * pagination.pageSize);
  const to = from + pagination.pageSize - 1;
  return { from, to };
}

const ARABIC_ERRORS: Record<string, string> = {
  PGRST116: "السجل غير موجود.",
  "23505": "السجل موجود مسبقاً (تكرار).",
  "23503": "لا يمكن إتمام العملية: يوجد سجلات مرتبطة.",
  "23514": "البيانات لا تطابق قواعد التحقق.",
  "42501": "غير مصرّح بهذه العملية.",
  "P0001": "العملية مرفوضة من قبل قواعد العمل.",
};

/**
 * Isolated logger for the repository layer. In development it surfaces
 * a clean, namespaced `[repo]` console.error so engineers see the raw
 * Postgres payload (code/hint/details) while debugging. In production it
 * forwards the structured payload to `logErrorSafely` so the original
 * stack/details are captured for telemetry **without** ever leaking
 * into the Arabic toast shown to end-users.
 */
function repoLogger(rawError: unknown, friendlyMessage: string, fallback: string): void {
  const pg = rawError as Partial<PostgrestError> & { message?: string; code?: string; hint?: string; details?: string };
  const payload = {
    code: pg?.code,
    hint: pg?.hint,
    details: pg?.details,
    message: pg?.message,
    fallback,
    friendly: friendlyMessage,
  };
  try {
    if (import.meta.env?.DEV) {
      // eslint-disable-next-line no-console
      console.error("[repo]", payload, rawError);
      return;
    }
    // Production: route through the safe error sink (no PII / no stack to user).
    void import("@/lib/errorHandler").then(({ logErrorSafely }) => {
      try { logErrorSafely("[repo]", rawError); } catch { /* never throw from logger */ }
    }).catch(() => { /* swallow */ });
  } catch { /* never throw from logger */ }
}

/**
 * يحوّل خطأ Supabase/Postgres إلى Error برسالة عربية موحّدة،
 * مع الحفاظ على الأصل في `.cause` لأغراض التتبع.
 * يُسجّل التفاصيل الأصلية عبر `repoLogger` المعزول قبل التغليف،
 * لإبقاء الـ stack بعيداً عن واجهة المستخدم.
 */
/**
 * Messages for the codes an Edge Function answers with. These never arrive as a Postgres
 * code: the response body carries them, and the transport error only says "non-2xx".
 * Without this map a refusal the user can act on reaches the screen as a generic error -
 * and a generic error invites a manual retry of the exact request we refused.
 */
export const FUNCTION_ERROR_MESSAGES: Record<string, string> = {
  RATE_LIMITED: "تم تجاوز حد الطلبات المسموح، حاول لاحقاً.",
  RATE_LIMIT_UNAVAILABLE: "تعذر التحقق من حد الطلبات الآن، ولم يُنفَّذ الطلب. حاول لاحقاً أو أبلغ المسؤول.",
  PERMISSION_CHECK_UNAVAILABLE: "تعذر التحقق من الصلاحيات الآن، ولم يُنفَّذ الطلب. حاول لاحقاً أو أبلغ المسؤول.",
  TENANT_CHECK_UNAVAILABLE: "تعذر التحقق من نطاق الشركة الآن، ولم يُنفَّذ الطلب.",
  AMBIGUOUS_TENANT: "حسابك مرتبط بأكثر من شركة ولم يُحدَّد النطاق. اختر شركة ثم أعد المحاولة.",
  NO_TENANT: "حسابك غير مرتبط بشركة.",
  NO_PERMISSION: "ليس لديك صلاحية للقيام بهذا الإجراء.",
  ACCOUNT_INACTIVE: "حسابك موقوف. راجع مدير النظام لإعادة التفعيل.",
};

/**
 * Like mapRepoError, for `supabase.functions.invoke` failures: reads the code out of the
 * response body and returns the message that belongs to it.
 */
export async function mapFunctionError(err: unknown, fallback = "تعذّر إتمام العملية."): Promise<Error> {
  const context = (err as { context?: unknown } | null)?.context;
  if (context instanceof Response) {
    let body: unknown;
    try { body = await context.clone().json(); } catch { body = undefined; }
    const code = typeof body === "object" && body !== null && "code" in body
      ? (body as { code?: unknown }).code : undefined;
    if (typeof code === "string" && FUNCTION_ERROR_MESSAGES[code]) {
      const message = FUNCTION_ERROR_MESSAGES[code];
      repoLogger(err, message, fallback);
      const wrapped = new Error(message);
      (wrapped as Error & { cause?: unknown }).cause = err;
      (wrapped as Error & { code?: string }).code = code;
      return wrapped;
    }
  }
  return mapRepoError(err, fallback);
}

export function mapRepoError(err: unknown, fallback = "تعذّر إتمام العملية."): Error {
  if (!err) return new Error(fallback);
  const pgErr = err as Partial<PostgrestError> & { message?: string; code?: string };
  const arabic = pgErr.code ? ARABIC_ERRORS[pgErr.code] : undefined;
  const message = arabic ?? pgErr.message ?? fallback;
  repoLogger(err, message, fallback);
  const wrapped = new Error(message);
  (wrapped as Error & { cause?: unknown }).cause = err;
  return wrapped;
}

/**
 * Wrapper موحّد لاستدعاءات Supabase التي تُرجع { data, error }.
 * يرمي Error عربياً عند الفشل ويعيد data عند النجاح.
 */
export async function unwrap<T>(
  promise: PromiseLike<{ data: T | null; error: PostgrestError | null }>,
  fallback?: string,
): Promise<T> {
  const { data, error } = await promise;
  if (error) throw mapRepoError(error, fallback);
  return data as T;
}
