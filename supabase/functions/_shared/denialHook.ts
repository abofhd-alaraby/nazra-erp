/**
 * Denial reporting for the browser client.
 *
 * Every PostgREST call in this app goes through the fetch function passed to
 * createClient. Wrapping it once means every refused write — whichever screen
 * issued it — leaves a durable record in the database, even when the engine
 * refuses the statement before any trigger runs.
 *
 * Wiring (see README-hook.md): pass withDenialReporting(...) as global.fetch in
 * src/integrations/supabase/client.ts. Nothing else changes.
 */

export type Refusal = {
  sqlstate: string;
  message: string;
  table?: string | null;
  operation?: string | null;
  /** Ties the record to the operation that was refused, when the platform gives us one. */
  correlationId?: string | null;
  /** The caller the token was verified for. A record with no actor proves nothing. */
  actor?: string | null;
  /** The company the caller was working in, from the token. */
  tenantId?: string | null;
};

/** Who is writing, read from the verified token — never left for the database to guess. */
export type DenialContext = {
  correlationId?: string | null;
  actor?: string | null;
  tenantId?: string | null;
};

/** Refusal classes worth recording: permission denied, check violation, raise. */
const REFUSAL_CODES = new Set(["42501", "23514", "P0001"]);

/** The reporting call itself must never be reported, or a failure loops. */
const REPORT_PATH = "/rpc/nz_app_record_denial";

/** A report that has not answered in this long is abandoned: recording never stalls a request. */
export const REPORT_TIMEOUT_MS = 2000;

function withTimeout<T>(work: Promise<T>, ms: number): Promise<T> {
  return Promise.race([
    work,
    new Promise<T>((_resolve, reject) =>
      setTimeout(() => reject(new Error("DENIAL_REPORT_TIMEOUT")), ms),
    ),
  ]);
}

function tableFromUrl(url: string): string | null {
  const m = /\/rest\/v1\/([A-Za-z0-9_]+)/.exec(url);
  return m ? m[1] : null;
}

function operationFromMethod(method?: string): string {
  switch ((method ?? "GET").toUpperCase()) {
    case "PATCH":
      return "update";
    case "DELETE":
      return "delete";
    case "POST":
      return "insert";
    default:
      return "read";
  }
}

export function withDenialReporting(
  report: (r: Refusal) => Promise<unknown>,
  baseFetch: typeof fetch = fetch,
  context: () => DenialContext = () => ({}),
): typeof fetch {
  return async (input, init) => {
    const response = await baseFetch(input, init);
    if (response.ok) return response;

    const url = typeof input === "string" ? input : (input as Request).url;
    if (url.includes(REPORT_PATH)) return response;

    let body: { code?: string; message?: string } | null = null;
    try {
      body = await response.clone().json();
    } catch {
      body = null;
    }

    const sqlstate = String(body?.code ?? response.status);
    if (!REFUSAL_CODES.has(sqlstate)) return response;

    // Fire and forget, bounded, and never allowed to change what the caller sees.
    // The record this produces is UNCONFIRMED: nothing here proves it was stored.
    const who = context();
    const operationId =
      response.headers.get("x-correlation-id") ?? who.correlationId ?? null;
    void withTimeout(
      report({
        sqlstate,
        message: (body?.message ?? response.statusText ?? "refused").slice(
          0,
          500,
        ),
        table: tableFromUrl(url),
        operation: operationFromMethod(init?.method),
        correlationId: operationId ? operationId.slice(0, 128) : null,
        actor: who.actor ?? null,
        tenantId: who.tenantId ?? null,
      }),
      REPORT_TIMEOUT_MS,
    ).catch(() => undefined);

    return response;
  };
}

/**
 * The reporter: one call to the database hook, in its own request, after the
 * refusal has already happened. Safe to call repeatedly; the hook is append-only.
 */
export function makeDenialReporter(
  rpc: (fn: string, args: Record<string, unknown>) => Promise<unknown>,
) {
  return async (r: Refusal) => {
    await rpc("nz_app_record_denial", {
      p_sqlstate: r.sqlstate,
      p_table: r.table ?? null,
      p_operation: r.operation ?? null,
      p_message: r.message,
      p_actor: r.actor ?? null,
      p_correlation_id: r.correlationId ?? null,
      p_tenant_id: r.tenantId ?? null,
    });
  };
}

/**
 * Deno-side factory: builds the service-role client with the reporting fetch
 * already wired, so every refused write from an edge function is recorded too.
 */
export function denialClient(
  createClient: (
    url: string,
    key: string,
    options?: Record<string, unknown>,
  ) => any,
  url: string,
  key: string,
  options: Record<string, unknown> & { context?: () => DenialContext } = {},
) {
  const { context = () => ({}), ...clientOptions } = options;
  // The reporter needs the client and the client needs the reporter. A holder keeps
  // the one assignment and the one value: nothing is reassigned after it is set.
  const holder: { client?: any } = {};
  const report = makeDenialReporter((fn, args) => holder.client.rpc(fn, args));
  const baseFetch = (clientOptions.fetch as typeof fetch) ?? fetch;
  holder.client = createClient(url, key, {
    ...clientOptions,
    global: {
      ...((clientOptions.global as Record<string, unknown>) ?? {}),
      fetch: withDenialReporting(report, baseFetch, context),
    },
  });
  return holder.client;
}
