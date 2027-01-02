import { corsHeaders } from "../_shared/cors.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { denialClient, type DenialContext } from "../_shared/denialHook.ts";
import {
  checkIdempotency,
  getCorrelationId,
  getIdempotencyKey,
} from "../_shared/idempotency.ts";

// H05 / 4.30: رؤوس CORS من وحدة مشتركة بأصل واحد مسموح

interface ApproveInvoiceRequest {
  invoice_id: string;
  action: "approve" | "reject" | "submit";
  rejection_reason?: string;
}

Deno.serve(async (req) => {
  // Handle CORS preflight
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  const correlationId = getCorrelationId(req);
  // filled in once the token is verified; the wrapper reads it at refusal time
  const denialContext: DenialContext = { correlationId };
  const idempotencyKey = getIdempotencyKey(req);
  const respHeaders = {
    ...corsHeaders,
    "Content-Type": "application/json",
    "x-correlation-id": correlationId,
  };

  try {
    // Get authorization header
    const authHeader = req.headers.get("Authorization");
    if (!authHeader?.startsWith("Bearer ")) {
      return new Response(
        JSON.stringify({
          success: false,
          error: "Unauthorized",
          code: "UNAUTHORIZED",
        }),
        { status: 401, headers: respHeaders },
      );
    }

    // Create Supabase client
    const supabase = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_ANON_KEY")!,
      { global: { headers: { Authorization: authHeader } } },
    );

    // Create admin client for rate limit check
    const supabaseAdmin = denialClient(
      createClient,
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
      { context: () => denialContext },
    );

    // Verify user
    const token = authHeader.replace("Bearer ", "");
    const { data: claimsData, error: claimsError } =
      await supabase.auth.getClaims(token);
    if (claimsError || !claimsData?.claims) {
      return new Response(
        JSON.stringify({
          success: false,
          error: "Invalid token",
          code: "INVALID_TOKEN",
        }),
        { status: 401, headers: respHeaders },
      );
    }

    const userId = claimsData.claims.sub as string;

    // Rate Limit Check
    console.log("[approve-invoice] Checking rate limit...");
    const { data: rateLimitAllowed } = await supabaseAdmin.rpc(
      "check_rate_limit",
      {
        _user_id: userId,
        _endpoint: "approve-invoice",
      },
    );

    if (rateLimitAllowed === false) {
      console.log("[approve-invoice] Rate limit exceeded for user:", userId);
      return new Response(
        JSON.stringify({
          success: false,
          error: "تم تجاوز حد الطلبات المسموح، حاول لاحقاً",
          code: "RATE_LIMITED",
        }),
        { status: 429, headers: respHeaders },
      );
    }

    // Parse request body
    let body: ApproveInvoiceRequest;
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
    const { invoice_id, action, rejection_reason } = body;

    console.log(
      `[approve-invoice] User ${userId} attempting ${action} on invoice ${invoice_id}`,
    );

    if (!invoice_id || !action) {
      return new Response(
        JSON.stringify({
          success: false,
          error: "Missing required fields",
          code: "MISSING_DATA",
        }),
        { status: 400, headers: respHeaders },
      );
    }

    // Validate action
    if (!["approve", "reject", "submit"].includes(action)) {
      return new Response(
        JSON.stringify({
          success: false,
          error: "Invalid action",
          code: "INVALID_ACTION",
        }),
        { status: 400, headers: respHeaders },
      );
    }

    // Rejection requires reason
    if (action === "reject" && !rejection_reason) {
      return new Response(
        JSON.stringify({
          success: false,
          error: "يجب إدخال سبب الرفض",
          code: "MISSING_REASON",
        }),
        { status: 400, headers: respHeaders },
      );
    }

    // Fetch invoice
    const { data: invoice, error: invoiceError } = await supabase
      .from("invoices")
      .select("*, customers(name)")
      .eq("id", invoice_id)
      .single();

    if (invoiceError || !invoice) {
      console.error("[approve-invoice] Invoice not found:", invoiceError);
      return new Response(
        JSON.stringify({
          success: false,
          error: "الفاتورة غير موجودة",
          code: "INVOICE_NOT_FOUND",
        }),
        { status: 404, headers: respHeaders },
      );
    }

    // Idempotency guard — prevent double approval/submit on retry
    if (idempotencyKey) {
      const { data: tenantRow } = await supabaseAdmin
        .from("user_tenants")
        .select("tenant_id")
        .eq("user_id", userId)
        .limit(1)
        .maybeSingle();
      const tenantId = (tenantRow as { tenant_id?: string } | null)?.tenant_id;
      if (tenantId) {
        const guard = await checkIdempotency(supabaseAdmin, {
          tenantId,
          userId,
          operation: `approve-invoice:${action}`,
          key: idempotencyKey,
        });
        if (guard.duplicate) {
          return new Response(
            JSON.stringify({
              success: false,
              error: "Duplicate request (idempotency replay)",
              code: "IDEMPOTENT_REPLAY",
            }),
            { status: 409, headers: respHeaders },
          );
        }
      }
    }

    // Check permissions based on action
    if (action === "submit") {
      // Anyone with edit permission can submit for approval
      const { data: canEdit } = await supabase.rpc("check_section_permission", {
        _user_id: userId,
        _section: "invoices",
        _action: "edit",
      });

      if (!canEdit) {
        const { data: isAdmin } = await supabase.rpc("has_role", {
          _user_id: userId,
          _role: "admin",
        });
        if (!isAdmin) {
          return new Response(
            JSON.stringify({
              success: false,
              error: "ليس لديك صلاحية لتقديم الفاتورة للموافقة",
              code: "NO_PERMISSION",
            }),
            { status: 403, headers: respHeaders },
          );
        }
      }

      // Validate current status
      if (invoice.approval_status !== "draft") {
        return new Response(
          JSON.stringify({
            success: false,
            error: "يمكن تقديم المسودات فقط للموافقة",
            code: "INVALID_STATUS",
          }),
          { status: 400, headers: respHeaders },
        );
      }

      // Submit for approval
      const { error: updateError } = await supabase
        .from("invoices")
        .update({
          approval_status: "pending",
          submitted_at: new Date().toISOString(),
        })
        .eq("id", invoice_id);

      if (updateError) {
        console.error("[approve-invoice] Update error:", updateError);
        throw updateError;
      }

      console.log(
        `[approve-invoice] Invoice ${invoice_id} submitted for approval`,
      );

      return new Response(
        JSON.stringify({
          success: true,
          message: "تم تقديم الفاتورة للموافقة",
          new_status: "pending",
        }),
        { status: 200, headers: respHeaders },
      );
    }

    // السلطة على الاعتماد بقت في القاعدة وحدها: approve_invoice_posted بتفحص
    // check_permission_item('invoices.approve'). الـedge مبقالوش أي فحص دور —
    // بيبعت النداء ويفسّر الأكواد بس. مسار الاعتماد بلا فحص دور هنا — السلطة في القاعدة.
    // مسار الرفض ليه فحصه لوحده تحت (مؤقت).

    // Validate current status
    if (invoice.approval_status !== "pending") {
      return new Response(
        JSON.stringify({
          success: false,
          error: "يمكن الموافقة/الرفض على الفواتير المعلقة فقط",
          code: "INVALID_STATUS",
        }),
        { status: 400, headers: respHeaders },
      );
    }

    if (action === "approve") {
      // اعتماد + ترحيل القيد في معاملة واحدة جوه القاعدة.
      // approve_invoice_posted بترفض أي حالة غير pending، وبتعمل القيد بنفس معاملة الاعتماد،
      // وأي فشل في الترحيل بيرجّع الاعتماد كله لورا (الفاتورة تفضل pending وبلا قيد).
      const { data: journalId, error: approveError } = await supabase.rpc(
        "approve_invoice_posted",
        {
          _invoice_id: invoice_id,
        },
      );

      if (approveError) {
        const code =
          (approveError.message || "").split(":")[0].trim() ||
          "APPROVAL_FAILED";
        const status =
          code === "PERMISSION_DENIED" || code === "SERVICE_ROLE_ONLY"
            ? 403
            : code === "INVOICE_NOT_FOUND" || code === "NOT_FOUND"
              ? 404
              : code === "ALREADY_APPROVED"
                ? 409
                : 400;
        console.error("[approve-invoice] Approval failed:", approveError);
        return new Response(
          JSON.stringify({ success: false, error: approveError.message, code }),
          { status, headers: respHeaders },
        );
      }

      console.log(
        `[approve-invoice] Invoice ${invoice_id} approved with journal ${journalId}`,
      );
      console.log(
        `[approve-invoice] Invoice ${invoice_id} approved by ${userId}`,
      );

      return new Response(
        JSON.stringify({
          success: true,
          message: "تم اعتماد الفاتورة بنجاح",
          new_status: "approved",
        }),
        { status: 200, headers: respHeaders },
      );
    }

    if (action === "reject") {
      // مسار الرفض لسه في الـedge ومفيش له سلطة في القاعدة — الفحص هنا مؤقت لحد ما الرفض ياخد صلاحية في القاعدة.
      const { data: isAdmin } = await supabase.rpc("has_role", {
        _user_id: userId,
        _role: "admin",
      });
      const { data: isAccountant } = await supabase.rpc("has_role", {
        _user_id: userId,
        _role: "accountant",
      });

      if (!isAdmin && !isAccountant) {
        return new Response(
          JSON.stringify({
            success: false,
            error: "ليس لديك صلاحية للموافقة على الفواتير",
            code: "NO_PERMISSION",
          }),
          { status: 403, headers: respHeaders },
        );
      }

      // Reject the invoice
      const { error: updateError } = await supabase
        .from("invoices")
        .update({
          approval_status: "rejected",
          rejection_reason: rejection_reason,
          approved_at: null,
          approved_by: null,
        })
        .eq("id", invoice_id);

      if (updateError) {
        console.error("[approve-invoice] Rejection error:", updateError);
        throw updateError;
      }

      console.log(
        `[approve-invoice] Invoice ${invoice_id} rejected by ${userId}: ${rejection_reason}`,
      );

      return new Response(
        JSON.stringify({
          success: true,
          message: "تم رفض الفاتورة",
          new_status: "rejected",
        }),
        { status: 200, headers: respHeaders },
      );
    }

    return new Response(
      JSON.stringify({
        success: false,
        error: "Invalid action",
        code: "INVALID_ACTION",
      }),
      { status: 400, headers: respHeaders },
    );
  } catch (error) {
    console.error("[approve-invoice] Error:", error);
    return new Response(
      JSON.stringify({
        success: false,
        error: error instanceof Error ? error.message : "Internal server error",
        code: "INTERNAL_ERROR",
      }),
      { status: 500, headers: respHeaders },
    );
  }
});
