/**
 * Sentry error tracking — client only, opt-in through VITE_SENTRY_DSN.
 *
 * WHAT THIS SENDS
 *   - The exception: type, message (scrubbed, see below) and stack frames.
 *   - The page path without query string, the environment name and the build SHA.
 *
 * WHAT IT NEVER SENDS
 *   - No user identity, no cookies, no request/response headers or bodies,
 *     no URL query params, no DB query data, no queue payloads, no local
 *     variable values, no source context lines, no GraphQL/AI/MCP payloads.
 *     All of those are switched off explicitly in `dataCollection` — the SDK
 *     defaults collect several of them, so they are not left to the default.
 *   - `beforeSend` / `beforeBreadcrumb` then rebuild the event from an
 *     allowlist, so a field the SDK adds later is dropped rather than sent.
 *   - Error messages and breadcrumb text are additionally scrubbed of emails,
 *     long digit runs, UUIDs and card-like numbers, because application error
 *     text can carry customer names, amounts or invoice numbers.
 *   - Session Replay and tracing stay off (tracesSampleRate: 0, no replay
 *     integration is imported).
 *
 * OPERATIONAL NOTES
 *   - `VITE_SENTRY_DSN` is inlined at BUILD time. Setting it is a build-time
 *     switch, not a runtime kill switch: changing it requires a rebuild.
 *   - A DSN present in the build enables the SDK in EVERY environment that
 *     build serves, including preview deployments. Use a separate DSN (or
 *     none) for previews if their errors must not reach the production project.
 *   - Errors thrown before `initSentry()` runs (before hydration) are not seen
 *     by Sentry; the existing runtimeTelemetry handlers still record those.
 *   - Failing to load or initialise the SDK is swallowed and never breaks boot.
 */

const DSN =
  typeof import.meta.env.VITE_SENTRY_DSN === "string"
    ? import.meta.env.VITE_SENTRY_DSN.trim()
    : "";

let started = false;

/** True when a DSN is configured at build time. */
export function isSentryEnabled(): boolean {
  return DSN.length > 0;
}

const EMAIL_RE = /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g;
const UUID_RE =
  /\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b/gi;
const CARD_RE = /\b(?:\d[ -]?){13,19}\b/g;
const LONG_NUM_RE = /\b\d{5,}\b/g;

/** Strip values that commonly identify a customer, an amount or a document. */
function scrubText(input: string): string {
  return input
    .replace(EMAIL_RE, "[email]")
    .replace(UUID_RE, "[uuid]")
    .replace(CARD_RE, "[number]")
    .replace(LONG_NUM_RE, "[number]");
}

/** Path only: query strings and fragments can carry ids and tokens. */
function scrubUrl(raw: unknown): string | undefined {
  if (typeof raw !== "string" || raw.length === 0) return undefined;
  try {
    const url = new URL(raw, window.location.origin);
    return url.origin + url.pathname;
  } catch {
    return undefined;
  }
}

/**
 * Rebuild `mechanism` from a fixed set of fields and constrained values.
 *
 * The SDK's mechanism object also carries `data` and free-form metadata, which
 * can hold anything the instrumenting code chose to attach. Only the three
 * enumerable-safe fields below survive, and `type` is matched against a known
 * set rather than passed through.
 */
const MECHANISM_TYPES = new Set([
  "generic",
  "auto.core",
  "auto.browser.global_handlers",
  "auto.browser.browserapierrors",
  "auto.function",
  "onerror",
  "onunhandledrejection",
  "instrument",
  "react.errorboundary",
]);

function scrubMechanism(mechanism: unknown): Loose | undefined {
  if (mechanism == null || typeof mechanism !== "object") return undefined;
  const raw = mechanism as Loose;
  const type =
    typeof raw.type === "string" && MECHANISM_TYPES.has(raw.type)
      ? raw.type
      : "generic";
  return {
    type,
    handled: typeof raw.handled === "boolean" ? raw.handled : undefined,
    synthetic: raw.synthetic === true ? true : undefined,
  };
}

type Loose = Record<string, any>;

function scrubEvent(event: Loose): Loose | null {
  const exception = event.exception?.values?.[0];
  if (!exception) return null; // errors only, nothing else is forwarded

  const frames = Array.isArray(exception.stacktrace?.frames)
    ? exception.stacktrace.frames.map((frame: Loose) => ({
        filename:
          typeof frame.filename === "string"
            ? (scrubUrl(frame.filename) ?? frame.filename.split("?")[0])
            : undefined,
        function:
          typeof frame.function === "string" ? frame.function : undefined,
        lineno: frame.lineno,
        colno: frame.colno,
        in_app: frame.in_app,
      }))
    : undefined;

  return {
    event_id: event.event_id,
    timestamp: event.timestamp,
    platform: event.platform,
    level: event.level,
    environment: event.environment,
    release: event.release,
    transaction: undefined,
    request: undefined,
    user: undefined,
    extra: undefined,
    contexts: undefined,
    tags: undefined,
    sdk: event.sdk,
    exception: {
      values: [
        {
          type: typeof exception.type === "string" ? exception.type : "Error",
          value:
            typeof exception.value === "string"
              ? scrubText(exception.value)
              : undefined,
          mechanism: scrubMechanism(exception.mechanism),
          stacktrace: frames ? { frames } : undefined,
        },
      ],
    },
    breadcrumbs: Array.isArray(event.breadcrumbs)
      ? event.breadcrumbs
          .filter(
            (b: Loose) =>
              b?.category === "navigation" || b?.category === "exception",
          )
          .map((b: Loose) => ({
            category: b.category,
            level: b.level,
            timestamp: b.timestamp,
            message:
              typeof b.message === "string" ? scrubText(b.message) : undefined,
          }))
      : undefined,
  };
}

function scrubBreadcrumb(crumb: Loose): Loose | null {
  if (crumb?.category !== "navigation" && crumb?.category !== "exception")
    return null;
  return {
    category: crumb.category,
    level: crumb.level,
    timestamp: crumb.timestamp,
    message:
      typeof crumb.message === "string" ? scrubText(crumb.message) : undefined,
  };
}

/** Initialise Sentry once, on the client, and only when a DSN exists. */
export function initSentry(): void {
  if (started || DSN.length === 0 || typeof window === "undefined") return;
  started = true;

  void import("@sentry/react")
    .then((Sentry) => {
      Sentry.init({
        dsn: DSN,
        environment: import.meta.env.MODE,
        release: import.meta.env.VITE_COMMIT_SHA || undefined,
        tracesSampleRate: 0,
        dataCollection: {
          userInfo: false,
          cookies: false,
          httpHeaders: false,
          httpBodies: [],
          urlQueryParams: false,
          databaseQueryData: false,
          queues: false,
          stackFrameVariables: false,
          frameContextLines: 0,
          graphQL: { document: false, variables: false },
          genAI: { inputs: false, outputs: false },
          mcp: { inputs: false, outputs: false },
        },
        beforeSend: (event) => scrubEvent(event as unknown as Loose) as any,
        beforeBreadcrumb: (crumb) =>
          scrubBreadcrumb(crumb as unknown as Loose) as any,
      });
    })
    .catch((err) => {
      // eslint-disable-next-line no-console
      console.warn("[sentry] init failed", err);
    });
}
