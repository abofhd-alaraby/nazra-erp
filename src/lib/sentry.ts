/**
 * Sentry error tracking — client only, opt-in through VITE_SENTRY_DSN.
 *
 * Hard rules (same spirit as src/lib/runtimeTelemetry.ts):
 *   - When VITE_SENTRY_DSN is missing or blank, the SDK is never imported and
 *     never initialised, so the app behaves exactly as it did before.
 *   - Error tracking only: no tracing, no session replay, no PII.
 *   - Never throw from here; an instrumentation failure must not break boot.
 */

const DSN =
  typeof import.meta.env.VITE_SENTRY_DSN === "string" ? import.meta.env.VITE_SENTRY_DSN.trim() : "";

let started = false;

/** True when a DSN is configured at build time. */
export function isSentryEnabled(): boolean {
  return DSN.length > 0;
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
        sendDefaultPii: false,
        tracesSampleRate: 0,
      });
    })
    .catch((err) => {
      // eslint-disable-next-line no-console
      console.warn("[sentry] init failed", err);
    });
}
