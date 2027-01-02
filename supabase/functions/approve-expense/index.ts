import { corsHeaders } from "../_shared/cors.ts";
import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { denialClient, type DenialContext } from "../_shared/denialHook.ts";
import {
  checkIdempotency,
  getIdempotencyKey,
  getCorrelationId,
} from "../_shared/idempotency.ts";

// H05 / 4.30: رؤوس CORS من وحدة مشتركة بأصل واحد مسموح

interface ApprovalData {
  expense_id: string;
  action: "approve" | "reject";
  rejection_reason?: string;
}

interface ApprovalResult {
  success: boolean;
  message?: string;
  error?: string;
  code?: string;
  details?: Record<string, unknown>;
}

/**
 * The decision is made by public.decide_expense(), which raises '<CODE>: <message>'.
 * The code decides the HTTP answer; the message is kept for the operator.
 */
function decisionFailure(error: { code?: string; message?: string } | null) {
  const raw = (error?.message ?? "").trim();
  const head = (raw.split(":")[0] ?? "").trim().toUpperCase();
  const known: Record<string, { status: number; code: string; error: string }> =
    {
      NO_ACTOR: {
        status: 401,
        code: "UNAUTHORIZED",
        error: "الطلب بلا فاعل موثّق",
      },
      NOT_FOUND: {
        status: 404,
        code: "NOT_FOUND",
        error: "Expense not found",
      },
      PERMISSION_DENIED: {
        status: 403,
        code: "NO_PERMISSION",
        error: "Only admins and accountants can approve expenses",
      },
      SELF_DECISION: {
        status: 403,
        code: "SELF_APPROVAL",
        error:
          "مينفعش تقرر مصروف أنت اللي أنشأته — لا اعتماد ولا رفض من المُنشئ",
      },
      INVALID_STATUS: {
        status: 400,
        code: "INVALID_STATUS",
        error: raw || "Expense is not pending",
      },
      MISSING_REASON: {
        status: 400,
        code: "MISSING_REASON",
        error: "Rejection reason is required",
      },
      INVALID_ACTION: {
        status: 400,
        code: "INVALID_ACTION",
        error: "Unknown action",
      },
      AUDIT_WRITE_FAILED: {
        status: 500,
        code: "AUDIT_WRITE_FAILED",
        error:
          "القرار ما اتحفظش: سجل النشاط ما اتكتبش. مفيش تغيير على المصروف — أعد المحاولة.",
      },
      AUDIT_ACTOR_MISMATCH: {
        status: 500,
        code: "AUDIT_WRITE_FAILED",
        error:
          "القرار ما اتحفظش: سجل النشاط مش منسوب للفاعل. مفيش تغيير على المصروف — أعد المحاولة.",
      },
    };
  const hit = known[head];
  if (hit) return hit;
  return {
    status: 500,
    code: "DECISION_FAILED",
    error: raw || "فشل تنفيذ القرار",
  };
}

serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  console.log("[approve-expense] Request received");

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY");

    if (!supabaseUrl || !supabaseServiceKey) {
      return new Response(
        JSON.stringify({ success: false, error: "Server configuration error" }),
        {
          status: 500,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    const authHeader = req.headers.get("Authorization");
    if (!authHeader?.startsWith("Bearer ")) {
      return new Response(
        JSON.stringify({
          success: false,
          error: "Unauthorized",
          code: "UNAUTHORIZED",
        }),
        {
          status: 401,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    const supabaseAuth = createClient(supabaseUrl, supabaseAnonKey!, {
      global: { headers: { Authorization: authHeader } },
    });

    const token = authHeader.replace("Bearer ", "");
    const { data: claimsData, error: claimsError } =
      await supabaseAuth.auth.getClaims(token);

    if (claimsError || !claimsData?.claims) {
      return new Response(
        JSON.stringify({
          success: false,
          error: "Invalid token",
          code: "INVALID_TOKEN",
        }),
        {
          status: 401,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    const userId = claimsData.claims.sub;
    const correlationId = getCorrelationId(req);
    const denialContext: DenialContext = { correlationId };
    denialContext.actor = userId;
    denialContext.tenantId =
      (claimsData.claims as { tenant_id?: string }).tenant_id ?? null;
    console.log("[approve-expense] User authenticated:", userId);

    const supabaseAdmin = denialClient(
      createClient,
      supabaseUrl,
      supabaseServiceKey,
      {
        context: () => denialContext,
      },
    );

    // Rate Limit Check
    console.log("[approve-expense] Checking rate limit...");
    const { data: rateLimitAllowed } = await supabaseAdmin.rpc(
      "check_rate_limit",
      {
        _user_id: userId,
        _endpoint: "approve-expense",
      },
    );

    if (rateLimitAllowed === false) {
      console.log("[approve-expense] Rate limit exceeded for user:", userId);
      return new Response(
        JSON.stringify({
          success: false,
          error: "تم تجاوز حد الطلبات المسموح، حاول لاحقاً",
          code: "RATE_LIMITED",
        }),
        {
          status: 429,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    let body: any;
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
    const approvalData: ApprovalData = body;

    if (!approvalData.expense_id || !approvalData.action) {
      return new Response(
        JSON.stringify({
          success: false,
          error: "Missing expense_id or action",
          code: "MISSING_DATA",
        }),
        {
          status: 400,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    if (approvalData.action === "reject" && !approvalData.rejection_reason) {
      return new Response(
        JSON.stringify({
          success: false,
          error: "Rejection reason is required",
          code: "MISSING_REASON",
        }),
        {
          status: 400,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    // 1. Role, self-decision and status are decided in the database, in one place:
    //    public.decide_expense() below. This function no longer keeps its own copy of the
    //    rule — the copy that lived here was the one that disagreed with
    //    public.approve_expense_posted() about the admin exception, and the role check here
    //    ran on the service-role key, where has_role() has no session to read a company from.

    // Resolve user's tenant (REQUIRED for tenant-scoped service-role queries)
    const { data: tenantRow } = await supabaseAdmin
      .from("user_tenants")
      .select("tenant_id")
      .eq("user_id", userId)
      .maybeSingle();
    const tenantId = tenantRow?.tenant_id;
    if (!tenantId) {
      return new Response(
        JSON.stringify({
          success: false,
          error: "No tenant context",
          code: "NO_TENANT",
        }),
        {
          status: 403,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    // Idempotency guard
    const idemKey = getIdempotencyKey(req);
    if (idemKey) {
      const guard = await checkIdempotency(supabaseAdmin, {
        tenantId,
        userId,
        operation: `approve-expense:${approvalData.action}`,
        key: idemKey,
      });
      if (guard.duplicate) {
        console.log(
          `[approve-expense] [${correlationId}] Idempotent replay rejected`,
        );
        return new Response(
          JSON.stringify({
            success: false,
            error: "Duplicate request",
            code: "IDEMPOTENT_REPLAY",
          }),
          {
            status: 409,
            headers: { ...corsHeaders, "Content-Type": "application/json" },
          },
        );
      }
    }

    // 2. Get expense details — TENANT-SCOPED
    console.log("[approve-expense] Fetching expense...");
    const { data: expense, error: expenseError } = await supabaseAdmin
      .from("expenses")
      .select("*, expense_categories(name)")
      .eq("id", approvalData.expense_id)
      .eq("tenant_id", tenantId)
      .single();

    if (expenseError || !expense) {
      return new Response(
        JSON.stringify({
          success: false,
          error: "Expense not found",
          code: "NOT_FOUND",
        }),
        {
          status: 404,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    // 2.9 Repair path. The document was saved on an earlier attempt and only the posting
    // failed; nothing else may run again — the status, the cash movement and the register
    // are already written — so the journal is the only work left, and post_document_atomic
    // returns the existing journal for this document instead of writing a second one.
    //
    // The check is not a call before the effect: repair_expense_posting() verifies the role,
    // the company and the self-decision rule and calls post_document_atomic() in the same
    // transaction, so a caller that fails the check cannot reach the journal at all. The
    // actor it records covers only the rows written inside that transaction — nothing is
    // inherited from an earlier request.
    if (approvalData.action === "approve" && expense.status === "approved") {
      const repairTenant = (expense as { tenant_id?: string }).tenant_id;
      if (!repairTenant) {
        return new Response(
          JSON.stringify({
            success: false,
            error: "Expense has no company",
            code: "TENANT_MISSING",
          }),
          {
            status: 400,
            headers: { ...corsHeaders, "Content-Type": "application/json" },
          },
        );
      }

      try {
        const { data: journalId, error: repairError } = await supabaseAdmin.rpc(
          "repair_expense_posting",
          {
            p_expense_id: expense.id,
            p_actor: userId,
            p_tenant_id: repairTenant,
          },
        );

        if (repairError || !journalId) {
          const failure = decisionFailure(repairError);
          console.error(
            `[approve-expense] [${correlationId}] repair refused: ${repairError?.message ?? "no journal"}`,
          );
          return new Response(
            JSON.stringify({
              success: false,
              error: failure.error,
              code: failure.code,
              details: { db_code: repairError?.code ?? null },
            }),
            {
              status: failure.status,
              headers: {
                ...corsHeaders,
                "Content-Type": "application/json",
                "x-correlation-id": correlationId,
              },
            },
          );
        }

        console.log(
          `[approve-expense] Repaired posting for expense ${expense.id}: journal ${journalId}`,
        );
        return new Response(
          JSON.stringify({
            success: true,
            message: "تم استكمال ترحيل المصروف",
            details: {
              expense_number: expense.expense_number,
              journal_id: journalId,
              repaired: true,
            },
          }),
          {
            headers: {
              ...corsHeaders,
              "Content-Type": "application/json",
              "x-correlation-id": getCorrelationId(req),
            },
          },
        );
      } catch (repairErr) {
        console.error("[approve-expense] repair posting failed:", repairErr);
        return new Response(
          JSON.stringify({
            success: false,
            code: "POSTING_STILL_FAILING",
            error:
              "المستند محفوظ ومعتمد، والترحيل لسه فاشل. مفيش تكرار للمستند — أعد المحاولة بعد مراجعة سبب الرفض.",
            details: { expense_id: expense.id, posting_status: "failed" },
          }),
          {
            status: 502,
            headers: {
              ...corsHeaders,
              "Content-Type": "application/json",
              "x-correlation-id": getCorrelationId(req),
            },
          },
        );
      }
    }

    // 3. Decide — one database transaction.
    //    public.decide_expense() checks the role, the self-decision ban (creator cannot
    //    approve and cannot reject, admin of that company excepted), the status and the
    //    rejection reason; then it writes the status change and the activity-log row
    //    together. The actor it records is userId, taken from the verified token above —
    //    never from the request body — so the audit row names the user who decided.
    //    If the audit row cannot be written the whole call fails: the decision does not
    //    stand without the record of who made it (AUDIT_WRITE_FAILED below).
    console.log("[approve-expense] Recording decision...");
    const { data: decision, error: decisionError } = await supabaseAdmin.rpc(
      "decide_expense",
      {
        p_expense_id: approvalData.expense_id,
        p_action: approvalData.action,
        p_actor: userId,
        p_tenant_id: tenantId,
        p_reason: approvalData.rejection_reason ?? null,
      },
    );

    if (decisionError) {
      const failure = decisionFailure(decisionError);
      console.error(
        `[approve-expense] [${correlationId}] decision refused: ${decisionError.code ?? "?"} ${decisionError.message ?? ""}`,
      );
      return new Response(
        JSON.stringify({
          success: false,
          error: failure.error,
          code: failure.code,
          details: { db_code: decisionError.code ?? null },
        }),
        {
          status: failure.status,
          headers: {
            ...corsHeaders,
            "Content-Type": "application/json",
            "x-correlation-id": correlationId,
          },
        },
      );
    }

    // The cash movement is not written here: public.sync_expense_cash_movement() (trigger
    // on expenses, AFTER UPDATE OF status) writes it inside the same transaction, with
    // created_by = the actor decide_expense() recorded. The hand-written register update
    // and 'withdrawal' insert that used to sit here contradicted that trigger, failed
    // silently, and produced an audit row with no actor.

    // 6.5 Auto-post to GL on approval (idempotent at DB level).
    if (approvalData.action === "approve") {
      try {
        const { postDocument } = await import("../_shared/posting.ts");
        const expTenant = (expense as { tenant_id?: string }).tenant_id;
        if (expTenant) {
          const journalId = await postDocument(supabaseAdmin, {
            event: "expense.approved",
            sourceType: "expense",
            sourceId: expense.id,
            tenantId: expTenant,
            ctx: { amount: Number(expense.amount) || 0 },
            description: `مصروف رقم ${expense.expense_number}`,
          });
          console.log(
            `[approve-expense] Auto-posted journal ${journalId} for expense ${expense.id}`,
          );
        }
      } catch (postErr) {
        // Three states, three messages. This is the second one: the document is saved and
        // the posting is known to have failed. Nothing is rolled back, so the caller must
        // not be told the approval failed — and a retry of the same call re-enters through
        // the repair path above, which posts the journal without writing the document again.
        console.error("[approve-expense] saved but not posted:", postErr);
        return new Response(
          JSON.stringify({
            success: false,
            code: "POSTED_FAILED_AFTER_SAVE",
            error:
              "المستند اتحفظ واعتمد، لكنه ما اترحّلش. إعادة المحاولة آمنة: بتستكمل الترحيل ومش بتكرر المستند.",
            details: {
              expense_id: expense.id,
              expense_number: expense.expense_number,
              posting_status: "failed",
              retry_safe: true,
            },
          }),
          {
            status: 502,
            headers: { ...corsHeaders, "Content-Type": "application/json" },
          },
        );
      }
    }

    console.log("[approve-expense] Expense processed successfully");
    const decided = decision as { status?: string; actor?: string } | null;
    const result: ApprovalResult = {
      success: true,
      message:
        approvalData.action === "approve"
          ? "تمت الموافقة على المصروف بنجاح"
          : "تم رفض المصروف",
      details: {
        expense_number: expense.expense_number,
        amount: expense.amount,
        new_status:
          decided?.status ??
          (approvalData.action === "approve" ? "approved" : "rejected"),
        // The actor the audit row carries. Same value decide_expense() was given.
        decided_by: decided?.actor ?? userId,
      },
    };

    return new Response(JSON.stringify(result), {
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  } catch (error) {
    console.error("[approve-expense] Unexpected error:", error);
    return new Response(
      JSON.stringify({
        success: false,
        error: "Internal server error",
        code: "INTERNAL_ERROR",
      }),
      {
        status: 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      },
    );
  }
});
