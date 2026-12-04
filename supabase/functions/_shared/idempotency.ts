// Shared idempotency helper for Edge Functions.
// Usage: const guard = await checkIdempotency(supabaseAdmin, { tenantId, userId, operation, key });
//        if (guard.duplicate) return existingResponse(...);
//        ... do work ...
//        await markIdempotencyComplete(supabaseAdmin, guard.id, { status: 200 });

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
 * Mark an idempotency record as complete. Writes only response_hash (the one completion column that exists, type text):
 * a lowercase hex sha256 of the HTTP status code as a string (64 characters, fixed length).
 * LIMIT: response_hash is a completion marker that distinguishes the outcome by status code only. It is not a payload check.
 * Detecting the same key reused with a different payload needs a request hash, a separate and larger change.
 * It returns true only when exactly one row was updated. On failure it logs a line starting with the fixed prefix
 * "[idempotency] ALERT completion_failed" (grep it to build an alert) and returns false. It never throws, on purpose:
 * a completion failure must not turn a successful 2xx into an error (the money already moved, and an error invites the retry
 * that this guard exists to prevent). Do not "fix" this by throwing.
 */
export async function markIdempotencyComplete(
  admin: SupabaseClient,
  id: string,
  completion: { status: number },
): Promise<boolean> {
  const bytes = new TextEncoder().encode(String(completion.status));
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  const responseHash = Array.from(new Uint8Array(digest)).map((b) => b.toString(16).padStart(2, "0")).join("");
  const { data, error } = await admin
    .from("operation_idempotency")
    .update({ response_hash: responseHash })
    .eq("id", id)
    .select("id");
  if (error) {
    console.error("[idempotency] ALERT completion_failed", error.message);
    return false;
  }
  if (!data || data.length !== 1) {
    console.error("[idempotency] ALERT completion_failed rows_touched=", data?.length ?? 0, "id=", id);
    return false;
  }
  return true;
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
//  - 2xx: marked completed (writes response_hash, which exists; a failed or zero-row update logs an ALERT line).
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
 * SQLSTATEs where a failed statement is guaranteed to have been rolled back, so the idempotency key may be released:
 * classes 22 (data exception), 23 (integrity constraint violation), 42 (syntax error / access rule violation), 53 (insufficient resources),
 * plus 40001 (serialization_failure), 40P01 (deadlock_detected), 57014 (query_canceled). 23505 is decided by constraint name, see below.
 * Everything else keeps the key: 08xxx (connection exception, e.g. 08006 at commit), 57P01/57P02/57P03, 58xxx (system error) and XX (internal error)
 * leave the commit state unknown, so a retry must replay against the recorded key instead of risking a duplicate effect.
 */
export function isRollbackSafeSqlState(code: string, errorText = ""): boolean {
  // Order matters: 23505 (unique_violation) is inside class 23, so it is decided FIRST, by the constraint name in the error text.
  //  - the idempotency table's own index (operation_idempotency_unique): the key row exists (a running or finished operation): the key stays.
  //  - another, known constraint (duplicate invoice number, payment number, journal reference): the statement was rolled back,
  //    nothing happened: the key is released and the real error goes back to the user.
  //  - unknown (no name, truncated or missing text): the key stays. Keeping costs a stuck key; releasing could remove a live guard.
  if (code === "23505") {
    const name = uniqueConstraintName(errorText);
    return name !== null && name !== "operation_idempotency_unique";
  }
  return /^(22|23|42|53)/.test(code) || code === "40001" || code === "40P01" || code === "57014";
}

/** PostgREST gives no constraint field: read the whole quoted name from `unique constraint "<name>"`. Returns null when it is not there. */
function uniqueConstraintName(text: string): string | null {
  const m = /unique constraint "([A-Za-z0-9_]+)"/.exec(text);
  return m ? m[1] : null;
}

/** Same decision from a Postgrest error object: reads code, message and details. Anything without a string code is ambiguous (false). */
export function isRollbackSafeError(err: unknown): boolean {
  const e = err as { code?: unknown; message?: unknown; details?: unknown } | null;
  if (!e || typeof e.code !== "string") return false;
  return isRollbackSafeSqlState(e.code, String(e.message ?? "") + " " + String(e.details ?? ""));
}

/**
 * Call when the guarded write failed with a rollback-safe SQLSTATE (see isRollbackSafeSqlState): the statement was rolled back and nothing
 * was written, so the key may be released. Do NOT call it for a throw, a timeout, an error without a code or any other SQLSTATE: those are
 * ambiguous and the key stays.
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
      // The false result is ignored on purpose: the function already logged "ALERT completion_failed" and the 2xx response must stay as it is.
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
