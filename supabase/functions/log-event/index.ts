import { corsHeaders } from "../_shared/cors.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.0";

// H05 / 4.30: رؤوس CORS من وحدة مشتركة بأصل واحد مسموح

interface LogPayload {
  level: "debug" | "info" | "warn" | "error";
  message: string;
  endpoint?: string;
  duration_ms?: number;
  metadata?: Record<string, unknown>;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), {
      status: 405,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }

  try {
    const supabase = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    );

    // Required auth — no anonymous writes
    const authHeader = req.headers.get("Authorization");
    if (!authHeader?.startsWith("Bearer ")) {
      return new Response(JSON.stringify({ error: "Unauthorized" }), {
        status: 401,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }
    const token = authHeader.replace("Bearer ", "");
    const { data: userData, error: authError } =
      await supabase.auth.getUser(token);
    if (authError || !userData?.user) {
      return new Response(JSON.stringify({ error: "Unauthorized" }), {
        status: 401,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }
    const userId = userData.user.id;

    // Rate limit: telemetry is high-volume by design, so the ceiling is generous but bounded.
    // Without it an authenticated caller can inflate slow_queries_log without limit.
    // 1s ceiling: this runs before the body is read, so a slow check would stall every call.
    const { data: rateLimitAllowed, error: rateLimitError } = await supabase
      .rpc("check_rate_limit", { _user_id: userId, _endpoint: "log-event" })
      .abortSignal(AbortSignal.timeout(1000));
    // Fail closed: a guard that falls through on error is worse than no guard.
    if (rateLimitError) {
      console.error("[log-event] check_rate_limit failed:", rateLimitError.message);
      return new Response(
        JSON.stringify({
          success: false,
          error: "Rate limit check failed",
          code: "RATE_LIMIT_UNAVAILABLE",
        }),
        { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }
    if (rateLimitAllowed === false) {
      return new Response(
        JSON.stringify({
          success: false,
          error: "Rate limit exceeded",
          code: "RATE_LIMITED",
        }),
        { status: 429, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    let body: LogPayload;
    try {
      body = await req.json();
    } catch {
      return new Response(
        JSON.stringify({
          success: false,
          error: "Invalid JSON body",
          code: "INVALID_JSON",
        }),
        { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    if (!body.level || !body.message) {
      return new Response(
        JSON.stringify({ error: "level and message are required" }),
        {
          status: 400,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    // Input limits to prevent log flooding
    if (typeof body.message !== "string" || body.message.length > 500) {
      return new Response(
        JSON.stringify({ error: "message must be a string ≤ 500 chars" }),
        {
          status: 400,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }
    if (body.metadata && JSON.stringify(body.metadata).length > 2048) {
      return new Response(
        JSON.stringify({ error: "metadata must be ≤ 2 KB" }),
        {
          status: 400,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    let tenantId: string | null = null;
    const { data: ut } = await supabase
      .from("user_tenants")
      .select("tenant_id")
      .eq("user_id", userId)
      .eq("is_default", true)
      .maybeSingle();
    tenantId = ut?.tenant_id ?? null;

    // Persist slow queries to dedicated table
    if (body.endpoint && body.duration_ms && body.duration_ms >= 500) {
      await supabase.from("slow_queries_log").insert({
        tenant_id: tenantId,
        user_id: userId,
        endpoint: body.endpoint,
        query_name: body.metadata?.query_name as string | undefined,
        duration_ms: body.duration_ms,
        metadata: body.metadata || {},
      });
    }

    // Always echo back for stdout capture (cloud log retention)
    const ip =
      req.headers.get("x-forwarded-for")?.split(",")[0]?.trim() || "unknown";
    const redactPII = (v: unknown): unknown => {
      if (typeof v === "string") {
        return v
          .replace(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g, "[email]")
          .replace(/\+?\d[\d\s-]{7,}\d/g, "[phone]");
      }
      if (Array.isArray(v)) return v.map(redactPII);
      if (v && typeof v === "object") {
        return Object.fromEntries(
          Object.entries(v as Record<string, unknown>).map(([k, x]) => [
            k,
            redactPII(x),
          ]),
        );
      }
      return v;
    };
    console.log(
      JSON.stringify({
        ...(redactPII(body) as Record<string, unknown>),
        user_id: userId,
        tenant_id: tenantId,
        ip,
        timestamp: new Date().toISOString(),
      }),
    );

    return new Response(JSON.stringify({ success: true }), {
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  } catch (error) {
    console.error("[log-event] Error:", error);
    return new Response(
      JSON.stringify({ success: false, error: "Internal error" }),
      {
        status: 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      },
    );
  }
});
