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
};

/** Refusal classes worth recording: permission denied, check violation, raise. */
const REFUSAL_CODES = new Set(['42501', '23514', 'P0001']);

/** The reporting call itself must never be reported, or a failure loops. */
const REPORT_PATH = '/rpc/nz_app_record_denial';

function tableFromUrl(url: string): string | null {
  const m = /\/rest\/v1\/([A-Za-z0-9_]+)/.exec(url);
  return m ? m[1] : null;
}

function operationFromMethod(method?: string): string {
  switch ((method ?? 'GET').toUpperCase()) {
    case 'PATCH': return 'update';
    case 'DELETE': return 'delete';
    case 'POST': return 'insert';
    default: return 'read';
  }
}

export function withDenialReporting(
  report: (r: Refusal) => Promise<unknown>,
  baseFetch: typeof fetch = fetch,
): typeof fetch {
  return async (input, init) => {
    const response = await baseFetch(input, init);
    if (response.ok) return response;

    const url = typeof input === 'string' ? input : (input as Request).url;
    if (url.includes(REPORT_PATH)) return response;

    let body: { code?: string; message?: string } | null = null;
    try {
      body = await response.clone().json();
    } catch {
      body = null;
    }

    const sqlstate = String(body?.code ?? response.status);
    if (!REFUSAL_CODES.has(sqlstate)) return response;

    // fire and forget: a reporting failure must never change what the caller sees
    void report({
      sqlstate,
      message: (body?.message ?? response.statusText ?? 'refused').slice(0, 500),
      table: tableFromUrl(url),
      operation: operationFromMethod(init?.method),
    }).catch(() => undefined);

    return response;
  };
}

/**
 * The reporter: one call to the database hook, in its own request, after the
 * refusal has already happened. Safe to call repeatedly; the hook is append-only.
 */
export function makeDenialReporter(rpc: (fn: string, args: Record<string, unknown>) => Promise<unknown>) {
  return async (r: Refusal) => {
    await rpc('nz_app_record_denial', {
      p_sqlstate: r.sqlstate,
      p_table: r.table ?? null,
      p_operation: r.operation ?? null,
      p_message: r.message,
      p_actor: null,
    });
  };
}

/**
 * Deno-side factory: builds the service-role client with the reporting fetch
 * already wired, so every refused write from an edge function is recorded too.
 */
export function denialClient(
  createClient: (url: string, key: string, options?: Record<string, unknown>) => any,
  url: string,
  key: string,
  options: Record<string, unknown> = {},
) {
  let client: any;
  const report = makeDenialReporter((fn, args) => client.rpc(fn, args));
  const baseFetch = (options.fetch as typeof fetch) ?? fetch;
  client = createClient(url, key, {
    ...options,
    global: {
      ...((options.global as Record<string, unknown>) ?? {}),
      fetch: withDenialReporting(report, baseFetch),
    },
  });
  return client;
}
