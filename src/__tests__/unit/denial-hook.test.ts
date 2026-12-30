import { describe, expect, it, vi } from "vitest";
import {
  REPORT_TIMEOUT_MS,
  makeDenialReporter,
  withDenialReporting,
} from "@/integrations/supabase/denial-hook";

type FetchLike = (input: string, init?: RequestInit) => Promise<Response>;

const refusal = () =>
  new Response(
    JSON.stringify({ code: "42501", message: "permission denied" }),
    {
      status: 403,
      headers: {
        "content-type": "application/json",
        "x-correlation-id": "corr-123",
      },
    },
  );

describe("denial reporting wrapper", () => {
  it("reports a refusal once, with the operation and the platform correlation id", async () => {
    const report = vi.fn().mockResolvedValue("id");
    const wrapped = withDenialReporting(
      report,
      (async () => refusal()) as unknown as typeof fetch,
      () => "page-1",
    ) as unknown as FetchLike;

    const res = await wrapped("https://x.supabase.co/rest/v1/invoices", {
      method: "POST",
    });

    expect(res.status).toBe(403);
    expect(await res.json()).toEqual({
      code: "42501",
      message: "permission denied",
    });
    await Promise.resolve();
    expect(report).toHaveBeenCalledTimes(1);
    expect(report.mock.calls[0][0]).toMatchObject({
      sqlstate: "42501",
      table: "invoices",
      operation: "insert",
      correlationId: "corr-123",
    });
  });

  it("returns the caller the same response when the report itself fails", async () => {
    const report = vi.fn().mockRejectedValue(new Error("report failed"));
    const wrapped = withDenialReporting(report, (async () =>
      refusal()) as unknown as typeof fetch) as unknown as FetchLike;

    const res = await wrapped("https://x.supabase.co/rest/v1/invoices", {
      method: "POST",
    });

    expect(res.status).toBe(403);
    expect(await res.json()).toEqual({
      code: "42501",
      message: "permission denied",
    });
  });

  it("never makes the caller wait for the report", async () => {
    const report = vi.fn(() => new Promise(() => undefined));
    const wrapped = withDenialReporting(report, (async () =>
      refusal()) as unknown as typeof fetch) as unknown as FetchLike;

    const started = Date.now();
    const res = await wrapped("https://x.supabase.co/rest/v1/invoices", {
      method: "POST",
    });

    expect(res.status).toBe(403);
    expect(Date.now() - started).toBeLessThan(REPORT_TIMEOUT_MS);
  });

  it("never reports the reporting call itself", async () => {
    const report = vi.fn().mockResolvedValue("id");
    const wrapped = withDenialReporting(
      report,
      (async () =>
        new Response("{}", { status: 403 })) as unknown as typeof fetch,
    ) as unknown as FetchLike;

    await wrapped("https://x.supabase.co/rest/v1/rpc/nz_app_record_denial", {
      method: "POST",
    });

    expect(report).not.toHaveBeenCalled();
  });

  it("leaves successful calls alone", async () => {
    const report = vi.fn();
    const wrapped = withDenialReporting(
      report,
      (async () =>
        new Response("{}", { status: 200 })) as unknown as typeof fetch,
    ) as unknown as FetchLike;

    const res = await wrapped("https://x.supabase.co/rest/v1/invoices", {
      method: "POST",
    });

    expect(res.status).toBe(200);
    expect(report).not.toHaveBeenCalled();
  });

  it("sends the correlation id it was given to the database hook", async () => {
    const rpc = vi.fn().mockResolvedValue("id");

    await makeDenialReporter(rpc)({
      sqlstate: "42501",
      message: "m",
      table: "invoices",
      operation: "insert",
      correlationId: "corr-9",
    });

    expect(rpc).toHaveBeenCalledWith(
      "nz_app_record_denial",
      expect.objectContaining({
        p_correlation_id: "corr-9",
        p_sqlstate: "42501",
      }),
    );
  });
});
