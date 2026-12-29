/**
 * H05 / 4.30 — أصل واحد مسموح، بدل `*`.
 *
 * كل دالة كانت بترجّع `Access-Control-Allow-Origin: '*'`. ده بيسمح لأي صفحة
 * على الإنترنت إنها تنادي الدالة بجلسة المستخدم. القيمة بتيجي من متغيّر بيئة
 * وقت النشر (`APP_ALLOWED_ORIGIN`)، والافتراضي هو نطاق الإنتاج.
 *
 * أصل واحد ثابت، مش انعكاس لـ`Origin` الطلب: أبسط، ومايسمحش لأصل تاني حتى لو
 * الطلب جه منه.
 */
export const ALLOWED_ORIGIN: string =
  (Deno.env.get("APP_ALLOWED_ORIGIN") ?? "https://nazra-erp.vercel.app").trim();

export const corsHeaders: Record<string, string> = {
  "Access-Control-Allow-Origin": ALLOWED_ORIGIN,
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, idempotency-key, x-correlation-id, x-supabase-client-platform, x-supabase-client-platform-version, x-supabase-client-runtime, x-supabase-client-runtime-version",
  "Access-Control-Allow-Methods": "POST, GET, OPTIONS",
  // Allowing the header on the request is not the same as letting the page read it on
  // the response: without this line the id is sent and the browser hides it.
  "Access-Control-Expose-Headers": "x-correlation-id",
  "Vary": "Origin",
};
