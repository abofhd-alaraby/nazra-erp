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
}

/** Thrown when the key store itself fails: the request must not run unguarded. */
export class IdempotencyStoreError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "IdempotencyStoreError";
  }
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
    throw new IdempotencyStoreError((error as { message?: string }).message ?? "idempotency store error");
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
    .eq("id", id)
    .then((r: { error?: { message?: string } | null }) => {
      if (r?.error) console.error("[idempotency] complete failed", r.error.message);
    });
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

// ---- Effect marker ------------------------------------------------------------------------------------------
// The key is recorded before the work runs. The handler calls keepIdempotency(req) at its point of no return
// (the first confirmed write). The wrapper then decides:
//  - 4xx: the key is always released (nothing was done, a corrected retry with the same key works).
//  - 5xx or a thrown error WITHOUT the marker: released (no effect happened).
//  - 5xx or a thrown error WITH the marker: the key stays, so a retry cannot repeat an effect that may have happened.
//  - 2xx: marked completed (needs the FIX-094 columns; before that migration the update only logs an error).
const pendingKeys = new WeakMap<Request, { admin: SupabaseClient; id: string }>();
const keptKeys = new WeakSet<Request>();

export function rememberIdempotency(req: Request, admin: SupabaseClient, id: string | undefined): void {
  if (id) pendingKeys.set(req, { admin, id });
}

/** Call at the first confirmed write: from here a failure keeps the key. */
export function keepIdempotency(req: Request): void {
  keptKeys.add(req);
}

/**
 * Call when the guarded write failed with a definite Postgres error code (a 5-character SQLSTATE): the statement was rolled back and nothing was written,
 * so the key may be released. Do NOT call it for a throw, a timeout or an error without a code: those are ambiguous and the key stays.
 */
export function releaseIdempotency(req: Request): void {
  keptKeys.delete(req);
}

export function withIdempotencyRelease(
  handler: (req: Request) => Promise<Response>,
  headers: Record<string, string>,
): (req: Request) => Promise<Response> {
  const finish = async (req: Request, status: number) => {
    const held = pendingKeys.get(req);
    pendingKeys.delete(req);
    if (!held) return;
    const kept = keptKeys.has(req);
    if (status < 400) {
      await markIdempotencyComplete(held.admin, held.id, { status });
    } else if (status < 500 || !kept) {
      const { error } = await held.admin.from("operation_idempotency").delete().eq("id", held.id);
      if (error) console.error("[idempotency] release failed", error.message);
    }
  };
  return async (req: Request) => {
    let res: Response;
    try {
      res = await handler(req);
    } catch (e) {
      await finish(req, 500);
      if (e instanceof IdempotencyStoreError) {
        return idempotencyUnavailableResponse({ ...headers, "Content-Type": "application/json" });
      }
      throw e;
    }
    await finish(req, res.status);
    return res;
  };
}

export function idempotencyUnavailableResponse(headers: Record<string, string>): Response {
  return new Response(
    JSON.stringify({ success: false, error: "Idempotency store unavailable", code: "IDEMPOTENCY_UNAVAILABLE" }),
    { status: 503, headers: { ...headers, "Retry-After": "30" } },
  );
}
