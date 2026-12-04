// Shared idempotency helper for Edge Functions.
// Usage: const guard = await checkIdempotency(supabaseAdmin, { tenantId, userId, operation, key });
//        if (guard.duplicate) return existingResponse(...);
//        ... do work ...
//        await markIdempotencyComplete(supabaseAdmin, guard.id, responseHash);

import type { SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2";

export interface IdempotencyArgs {
  tenantId: string;
  userId: string;
  operation: string;
  key: string;
}

export interface IdempotencyResult {
  duplicate: boolean;
  id?: string;
  /** true when the guard itself could not run (store error): callers must answer 503, never continue unguarded. */
  unavailable?: boolean;
}

/**
 * Atomically reserve an idempotency key. Returns { duplicate: true } if the
 * (tenant, operation, key) tuple was already used (replay attempt).
 */
export async function checkIdempotency(
  admin: SupabaseClient,
  { tenantId, userId, operation, key }: IdempotencyArgs,
): Promise<IdempotencyResult> {
  if (!key) return { duplicate: false };

  const { data, error } = await admin
    .from("operation_idempotency")
    .insert({
      tenant_id: tenantId,
      user_id: userId,
      operation,
      idempotency_key: key,
    })
    .select("id")
    .single();

  if (error) {
    // 23505 = unique_violation → replay
    if ((error as { code?: string }).code === "23505") {
      return { duplicate: true };
    }
    // Fail closed: if the guard cannot record the key, the request must not run unguarded.
    console.error("[idempotency] insert error", (error as { message?: string }).message);
    return { duplicate: false, unavailable: true };
  }

  return { duplicate: false, id: data?.id };
}

/**
 * Mark an idempotency record as complete with the response data.
 */
export async function markIdempotencyComplete(
  admin: SupabaseClient,
  id: string,
  response: any,
): Promise<void> {
  await admin
    .from("operation_idempotency")
    .update({
      status: "completed",
      response,
      completed_at: new Date().toISOString(),
    })
    .eq("id", id);
}

/**
 * Extract idempotency key from request headers (Idempotency-Key, case-insensitive).
 */
export function getIdempotencyKey(req: Request): string {
  return (
    req.headers.get("Idempotency-Key") ||
    req.headers.get("idempotency-key") ||
    ""
  );
}

/**
 * Extract correlation id (x-correlation-id) or generate one.
 */
export function getCorrelationId(req: Request): string {
  return (
    req.headers.get("x-correlation-id") ||
    req.headers.get("X-Correlation-Id") ||
    crypto.randomUUID()
  );
}

// ---- Release on failure -------------------------------------------------------------------------------
// The key is recorded before the work runs. If the request then fails (any status >= 400, or a thrown error), the key is
// deleted so the client's retry with the same key is not refused as a replay of work that never happened.
// Successful requests keep the key (a real replay is still refused). A 5xx AFTER a committed side effect also releases the key:
// those paths must be protected by their own database-level uniqueness (process-payment: payments.payment_number).
const pendingKeys = new WeakMap<Request, { admin: SupabaseClient; id: string }>();

export function rememberIdempotency(req: Request, admin: SupabaseClient, id: string | undefined): void {
  if (id) pendingKeys.set(req, { admin, id });
}

async function releaseIdempotency(req: Request): Promise<void> {
  const held = pendingKeys.get(req);
  if (!held) return;
  pendingKeys.delete(req);
  const { error } = await held.admin.from("operation_idempotency").delete().eq("id", held.id);
  if (error) console.error("[idempotency] release failed", error.message);
}

export function withIdempotencyRelease(handler: (req: Request) => Promise<Response>): (req: Request) => Promise<Response> {
  return async (req: Request) => {
    let res: Response;
    try {
      res = await handler(req);
    } catch (e) {
      await releaseIdempotency(req);
      throw e;
    }
    if (res.status >= 400) await releaseIdempotency(req);
    return res;
  };
}

export function idempotencyUnavailableResponse(headers: Record<string, string>): Response {
  return new Response(
    JSON.stringify({ success: false, error: "Idempotency store unavailable", code: "IDEMPOTENCY_UNAVAILABLE" }),
    { status: 503, headers: { ...headers, "Retry-After": "30" } },
  );
}
