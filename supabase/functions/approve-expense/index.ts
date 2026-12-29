import { corsHeaders } from "../_shared/cors.ts";
import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { denialClient, type DenialContext } from '../_shared/denialHook.ts';
import { checkIdempotency, getIdempotencyKey, getCorrelationId } from "../_shared/idempotency.ts";

// H05 / 4.30: رؤوس CORS من وحدة مشتركة بأصل واحد مسموح


interface ApprovalData {
  expense_id: string;
  action: 'approve' | 'reject';
  rejection_reason?: string;
}

interface ApprovalResult {
  success: boolean;
  message?: string;
  error?: string;
  code?: string;
  details?: Record<string, unknown>;
}

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  console.log('[approve-expense] Request received');

  try {
    // Declared before the first use: these were declared 120 lines below their first
    // use, so every request that reached the rate-limit branch threw before it got there.
    const correlationId = getCorrelationId(req);
    const denialContext: DenialContext = { correlationId };
    // Every refusal carries the id that ties it to the server log, including the ones that
    // say "we could not check" - those need it most.
    const respHeaders = { ...corsHeaders, 'Content-Type': 'application/json', 'x-correlation-id': correlationId };

    const supabaseUrl = Deno.env.get('SUPABASE_URL');
    const supabaseServiceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
    const supabaseAnonKey = Deno.env.get('SUPABASE_ANON_KEY');

    if (!supabaseUrl || !supabaseServiceKey) {
      return new Response(
        JSON.stringify({ success: false, error: 'Server configuration error' }),
        { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    const authHeader = req.headers.get('Authorization');
    if (!authHeader?.startsWith('Bearer ')) {
      return new Response(
        JSON.stringify({ success: false, error: 'Unauthorized', code: 'UNAUTHORIZED' }),
        { status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    const supabaseAuth = createClient(supabaseUrl, supabaseAnonKey!, {
      global: { headers: { Authorization: authHeader } }
    });

    const token = authHeader.replace('Bearer ', '');
    const { data: claimsData, error: claimsError } = await supabaseAuth.auth.getClaims(token);
    
    if (claimsError || !claimsData?.claims) {
      return new Response(
        JSON.stringify({ success: false, error: 'Invalid token', code: 'INVALID_TOKEN' }),
        { status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    const userId = claimsData.claims.sub;
    denialContext.actor = userId;
    denialContext.tenantId = (claimsData.claims as { tenant_id?: string }).tenant_id ?? null;
    console.log('[approve-expense] User authenticated:', userId);

    const supabaseAdmin = denialClient(createClient, supabaseUrl, supabaseServiceKey, {
      context: () => denialContext,
    });

    // Rate Limit Check
    console.log('[approve-expense] Checking rate limit...');
    const { data: rateLimitAllowed, error: rateLimitError } = await supabaseAdmin.rpc('check_rate_limit', {
      _user_id: userId,
      _endpoint: 'approve-expense'
    });
    if (rateLimitError || rateLimitAllowed === null || rateLimitAllowed === undefined) {
      // A check that could not run is not a check that passed.
      console.error('[approve-expense] check_rate_limit unavailable:', rateLimitError?.message ?? 'no answer');
      return new Response(
        JSON.stringify({ success: false, error: 'تعذر التحقق من حد الطلبات', code: 'RATE_LIMIT_UNAVAILABLE' }),
        { status: 503, headers: respHeaders }
      );
    }

    if (rateLimitAllowed === false) {
      console.log('[approve-expense] Rate limit exceeded for user:', userId);
      return new Response(
        JSON.stringify({ success: false, error: 'تم تجاوز حد الطلبات المسموح، حاول لاحقاً', code: 'RATE_LIMITED' }),
        { status: 429, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    const body = await req.json();
    const approvalData: ApprovalData = body;

    if (!approvalData.expense_id || !approvalData.action) {
      return new Response(
        JSON.stringify({ success: false, error: 'Missing expense_id or action', code: 'MISSING_DATA' }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    if (approvalData.action === 'reject' && !approvalData.rejection_reason) {
      return new Response(
        JSON.stringify({ success: false, error: 'Rejection reason is required', code: 'MISSING_REASON' }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // 1. Check if user has admin or accountant role
    console.log('[approve-expense] Checking user role...');
    // has_role is granted to authenticated, not to service_role: called with the admin
    // client it answers "permission denied" and data null, which reads exactly like
    // "not an admin" and refused everyone. It takes _user_id explicitly, so the user's
    // own client can call it without widening any grant.
    const { data: isAdmin, error: adminRoleError } = await supabaseAuth.rpc('has_role', {
      _user_id: userId,
      _role: 'admin'
    });

    const { data: isAccountant, error: accountantRoleError } = await supabaseAuth.rpc('has_role', {
      _user_id: userId,
      _role: 'accountant'
    });
    // A check that failed is not a check that said no: denial stays 403 with the message
    // the user already knows, a check that could not run is 503 and says nothing else.
    if (adminRoleError || accountantRoleError) {
      console.error('[approve-expense] role check unavailable:',
        adminRoleError?.message ?? accountantRoleError?.message);
      return new Response(
        JSON.stringify({ success: false, error: 'تعذر التحقق من الصلاحيات الآن، ولم يُنفَّذ الطلب', code: 'PERMISSION_CHECK_UNAVAILABLE' }),
        { status: 503, headers: respHeaders }
      );
    }

    if (!isAdmin && !isAccountant) {
      return new Response(
        JSON.stringify({ success: false, error: 'Only admins and accountants can approve expenses', code: 'NO_PERMISSION' }),
        { status: 403, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // The scope of the decision and the scope of the effect must be the same one the
    // server verified: the active tenant comes from the verified token, the only fallback
    // is a single membership, and more than one is refused rather than defaulted.
    const { data: membershipRows, error: membershipError } = await supabaseAdmin
      .from('user_tenants')
      .select('tenant_id')
      .eq('user_id', userId);

    if (membershipError) {
      console.error('[approve-expense] membership lookup failed:', membershipError.message);
      return new Response(
        JSON.stringify({ success: false, error: 'تعذر التحقق من نطاق الشركة', code: 'TENANT_CHECK_UNAVAILABLE' }),
        { status: 503, headers: respHeaders }
      );
    }

    const tenantIds = [...new Set((membershipRows ?? [])
      .map((r) => (r as { tenant_id?: string }).tenant_id)
      .filter((v): v is string => !!v))];

    const claimTenant = (claimsData.claims as { tenant_id?: string }).tenant_id ?? null;
    let tenantId: string | null = null;
    if (claimTenant && tenantIds.includes(claimTenant)) tenantId = claimTenant;
    else if (claimTenant) tenantId = null;
    else if (tenantIds.length === 1) tenantId = tenantIds[0];

    if (!tenantId && !claimTenant && tenantIds.length > 1) {
      return new Response(
        JSON.stringify({ success: false, error: 'حسابك مرتبط بأكثر من شركة ولم يُحدَّد النطاق', code: 'AMBIGUOUS_TENANT' }),
        { status: 409, headers: respHeaders }
      );
    }

    if (!tenantId) {
      return new Response(
        JSON.stringify({ success: false, error: 'No tenant context', code: 'NO_TENANT' }),
        { status: 403, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Idempotency guard
    const idemKey = getIdempotencyKey(req);
    if (idemKey) {
      const guard = await checkIdempotency(supabaseAdmin, {
        tenantId, userId,
        operation: `approve-expense:${approvalData.action}`,
        key: idemKey,
      });
      if (guard.duplicate) {
        console.log(`[approve-expense] [${correlationId}] Idempotent replay rejected`);
        return new Response(
          JSON.stringify({ success: false, error: 'Duplicate request', code: 'IDEMPOTENT_REPLAY' }),
          { status: 409, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        );
      }
    }

    // 2. Get expense details — TENANT-SCOPED
    console.log('[approve-expense] Fetching expense...');
    const { data: expense, error: expenseError } = await supabaseAdmin
      .from('expenses')
      .select('*, expense_categories(name)')
      .eq('id', approvalData.expense_id)
      .eq('tenant_id', tenantId)
      .single();

    if (expenseError || !expense) {
      return new Response(
        JSON.stringify({ success: false, error: 'Expense not found', code: 'NOT_FOUND' }),
        { status: 404, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // 2.9 Repair path. The document was saved on an earlier attempt and only the posting
    // failed; nothing else may run again — the status, the cash movement and the register
    // are already written — so the journal is the only work left, and post_document_atomic
    // returns the existing journal for this document instead of writing a second one.
    if (approvalData.action === 'approve' && expense.status === 'approved') {
      const repairTenant = (expense as { tenant_id?: string }).tenant_id;
      if (!repairTenant) {
        return new Response(
          JSON.stringify({ success: false, error: 'Expense has no company', code: 'TENANT_MISSING' }),
          { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        );
      }
      try {
        const { postDocument } = await import('../_shared/posting.ts');
        const journalId = await postDocument(supabaseAdmin, {
          event: 'expense.approved',
          sourceType: 'expense',
          sourceId: expense.id,
          tenantId: repairTenant,
          ctx: { amount: Number(expense.amount) || 0 },
          description: `مصروف رقم ${expense.expense_number}`,
        });
        console.log(`[approve-expense] Repaired posting for expense ${expense.id}: journal ${journalId}`);
        return new Response(
          JSON.stringify({
            success: true,
            message: 'تم استكمال ترحيل المصروف',
            details: { expense_number: expense.expense_number, journal_id: journalId, repaired: true },
          }),
          { headers: { ...corsHeaders, 'Content-Type': 'application/json', 'x-correlation-id': getCorrelationId(req) } }
        );
      } catch (repairErr) {
        console.error('[approve-expense] repair posting failed:', repairErr);
        return new Response(
          JSON.stringify({
            success: false,
            code: 'POSTING_STILL_FAILING',
            error: 'المستند محفوظ ومعتمد، والترحيل لسه فاشل. مفيش تكرار للمستند — أعد المحاولة بعد مراجعة سبب الرفض.',
            details: { expense_id: expense.id, posting_status: 'failed' },
          }),
          { status: 502, headers: { ...corsHeaders, 'Content-Type': 'application/json', 'x-correlation-id': getCorrelationId(req) } }
        );
      }
    }

    // 3. Check current status
    if (expense.status !== 'pending') {
      return new Response(
        JSON.stringify({ 
          success: false, 
          error: `Cannot ${approvalData.action} expense with status: ${expense.status}`,
          code: 'INVALID_STATUS',
          details: { current_status: expense.status }
        }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // 4. Check user is not approving their own expense (unless admin)
    if (!isAdmin && expense.created_by === userId) {
      return new Response(
        JSON.stringify({ success: false, error: 'Cannot approve your own expense', code: 'SELF_APPROVAL' }),
        { status: 403, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // 5. Update expense status
    console.log('[approve-expense] Updating expense status...');
    const updateData: Record<string, unknown> = {
      status: approvalData.action === 'approve' ? 'approved' : 'rejected',
      approved_by: userId
    };

    if (approvalData.action === 'reject') {
      updateData.rejection_reason = approvalData.rejection_reason;
    }

    const { error: updateError } = await supabaseAdmin
      .from('expenses')
      .update(updateData)
      .eq('id', approvalData.expense_id);

    if (updateError) {
      console.error('[approve-expense] Update error:', updateError);
      return new Response(
        JSON.stringify({ success: false, error: 'Failed to update expense', code: 'UPDATE_FAILED' }),
        { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // 6. If approved, update cash register balance (if register_id exists)
    if (approvalData.action === 'approve' && expense.register_id) {
      console.log('[approve-expense] Updating cash register balance...');
      const { data: register } = await supabaseAdmin
        .from('cash_registers')
        .select('current_balance')
        .eq('id', expense.register_id)
        .eq('tenant_id', tenantId)
        .single();

      if (register) {
        const newBalance = (register.current_balance || 0) - expense.amount;
        await supabaseAdmin
          .from('cash_registers')
          .update({ current_balance: newBalance })
          .eq('id', expense.register_id)
          .eq('tenant_id', tenantId);

        // Create cash transaction record
        await supabaseAdmin
          .from('cash_transactions')
          .insert({
            tenant_id: tenantId,
            register_id: expense.register_id,
            transaction_type: 'withdrawal',
            amount: -expense.amount,
            balance_after: newBalance,
            reference_type: 'expense',
            reference_id: expense.id,
            description: `مصروف: ${expense.description || expense.expense_number}`,
            created_by: userId,
            transaction_number: `TXN-${Date.now()}`
          });
      }
    }

    // 6.5 Auto-post to GL on approval (idempotent at DB level).
    if (approvalData.action === 'approve') {
      try {
        const { postDocument } = await import('../_shared/posting.ts');
        const expTenant = (expense as { tenant_id?: string }).tenant_id;
        if (expTenant) {
          const journalId = await postDocument(supabaseAdmin, {
            event: 'expense.approved',
            sourceType: 'expense',
            sourceId: expense.id,
            tenantId: expTenant,
            ctx: { amount: Number(expense.amount) || 0 },
            description: `مصروف رقم ${expense.expense_number}`,
          });
          console.log(`[approve-expense] Auto-posted journal ${journalId} for expense ${expense.id}`);
        }
      } catch (postErr) {
        // Three states, three messages. This is the second one: the document is saved and
        // the posting is known to have failed. Nothing is rolled back, so the caller must
        // not be told the approval failed — and a retry of the same call re-enters through
        // the repair path above, which posts the journal without writing the document again.
        console.error('[approve-expense] saved but not posted:', postErr);
        return new Response(
          JSON.stringify({
            success: false,
            code: 'POSTED_FAILED_AFTER_SAVE',
            error: 'المستند اتحفظ واعتمد، لكنه ما اترحّلش. إعادة المحاولة آمنة: بتستكمل الترحيل ومش بتكرر المستند.',
            details: {
              expense_id: expense.id,
              expense_number: expense.expense_number,
              posting_status: 'failed',
              retry_safe: true,
            },
          }),
          { status: 502, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        );
      }
    }

    console.log('[approve-expense] Expense processed successfully');
    const result: ApprovalResult = {
      success: true,
      message: approvalData.action === 'approve' ? 
        'تمت الموافقة على المصروف بنجاح' : 
        'تم رفض المصروف',
      details: {
        expense_number: expense.expense_number,
        amount: expense.amount,
        new_status: approvalData.action === 'approve' ? 'approved' : 'rejected'
      }
    };

    return new Response(
      JSON.stringify(result),
      { headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );

  } catch (error) {
    console.error('[approve-expense] Unexpected error:', error);
    console.error('[approve-expense] Unexpected error:', error);
    return new Response(
      JSON.stringify({ success: false, error: 'Internal server error', code: 'INTERNAL_ERROR' }),
      { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );
  }
});
