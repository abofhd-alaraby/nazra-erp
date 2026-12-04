import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { permissionFailureResponse } from '../_shared/permission-errors.ts';
import { checkIdempotency, idempotencyUnavailableResponse, getCorrelationId, getIdempotencyKey, keepIdempotency, releaseIdempotency, rememberIdempotency, withIdempotencyRelease } from '../_shared/idempotency.ts';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-supabase-client-platform, x-supabase-client-platform-version, x-supabase-client-runtime, x-supabase-client-runtime-version, idempotency-key, x-correlation-id',
  'Access-Control-Expose-Headers': 'x-correlation-id',
};

interface ApproveInvoiceRequest {
  invoice_id: string;
  action: 'approve' | 'reject' | 'submit';
  rejection_reason?: string;
}

Deno.serve(withIdempotencyRelease(async (req) => {
  // Handle CORS preflight
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  const correlationId = getCorrelationId(req);
  const idempotencyKey = getIdempotencyKey(req);
  const respHeaders = { ...corsHeaders, 'Content-Type': 'application/json', 'x-correlation-id': correlationId };
  // Compare-and-set: every state update above is conditional on the state the caller read, and must touch exactly one row.
  // Zero rows means another request changed the invoice first (or it was cancelled): refuse with 409, write nothing more.
  const stateChangedResponse = () => new Response(
    JSON.stringify({ success: false, error: 'تغيرت حالة الفاتورة، حدّث الصفحة وحاول مرة أخرى', code: 'INVOICE_STATE_CHANGED' }),
    { status: 409, headers: respHeaders }
  );

  try {
    // Get authorization header
    const authHeader = req.headers.get('Authorization');
    if (!authHeader?.startsWith('Bearer ')) {
      return new Response(
        JSON.stringify({ success: false, error: 'Unauthorized', code: 'UNAUTHORIZED' }),
        { status: 401, headers: respHeaders }
      );
    }

    // Create Supabase client
    const supabase = createClient(
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_ANON_KEY')!,
      { global: { headers: { Authorization: authHeader } } }
    );

    // Create admin client for rate limit check
    const supabaseAdmin = createClient(
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
    );

    // Verify user
    const token = authHeader.replace('Bearer ', '');
    const { data: claimsData, error: claimsError } = await supabase.auth.getClaims(token);
    if (claimsError || !claimsData?.claims) {
      return new Response(
        JSON.stringify({ success: false, error: 'Invalid token', code: 'INVALID_TOKEN' }),
        { status: 401, headers: respHeaders }
      );
    }

    const userId = claimsData.claims.sub as string;

    // Rate Limit Check
    console.log('[approve-invoice] Checking rate limit...');
    const { data: rateLimitAllowed, error: rateLimitError } = await supabaseAdmin.rpc('check_rate_limit', {
      _user_id: userId,
      _endpoint: 'approve-invoice'
    });

    // Fail closed: an error from the limiter must not let the request through.
    if (rateLimitError) {
      console.error('[approve-invoice] Rate limit check failed:', rateLimitError.message);
      return new Response(
        JSON.stringify({ success: false, error: 'خدمة التحقق من الحد غير متاحة، حاول لاحقاً', code: 'RATE_LIMIT_UNAVAILABLE' }),
        { status: 503, headers: { ...corsHeaders, 'Content-Type': 'application/json', 'Retry-After': '30' } }
      );
    }

    if (rateLimitAllowed !== true) {
      console.log('[approve-invoice] Rate limit exceeded for user:', userId);
      return new Response(
        JSON.stringify({ success: false, error: 'تم تجاوز حد الطلبات المسموح، حاول لاحقاً', code: 'RATE_LIMITED' }),
        { status: 429, headers: respHeaders }
      );
    }

    // Parse request body
    const body: ApproveInvoiceRequest = await req.json();
    const { invoice_id, action, rejection_reason } = body;

    console.log(`[approve-invoice] User ${userId} attempting ${action} on invoice ${invoice_id}`);

    if (!invoice_id || !action) {
      return new Response(
        JSON.stringify({ success: false, error: 'Missing required fields', code: 'MISSING_DATA' }),
        { status: 400, headers: respHeaders }
      );
    }

    // Validate action
    if (!['approve', 'reject', 'submit'].includes(action)) {
      return new Response(
        JSON.stringify({ success: false, error: 'Invalid action', code: 'INVALID_ACTION' }),
        { status: 400, headers: respHeaders }
      );
    }

    // Rejection requires reason
    if (action === 'reject' && !rejection_reason) {
      return new Response(
        JSON.stringify({ success: false, error: 'يجب إدخال سبب الرفض', code: 'MISSING_REASON' }),
        { status: 400, headers: respHeaders }
      );
    }

    // Fetch invoice
    const { data: invoice, error: invoiceError } = await supabase
      .from('invoices')
      .select('*, customers(name)')
      .eq('id', invoice_id)
      .single();

    if (invoiceError || !invoice) {
      console.error('[approve-invoice] Invoice not found:', invoiceError);
      return new Response(
        JSON.stringify({ success: false, error: 'الفاتورة غير موجودة', code: 'INVOICE_NOT_FOUND' }),
        { status: 404, headers: respHeaders }
      );
    }

    // Idempotency guard — prevent double approval/submit on retry
    if (idempotencyKey) {
      // The user's default tenant (is_default = true), the same rule get_current_tenant() uses. No tenant: fail closed (503), never skip the guard.
      const { data: tenantRow } = await supabaseAdmin
        .from('user_tenants')
        .select('tenant_id')
        .eq('user_id', userId)
        .eq('is_default', true)
        .limit(1)
        .maybeSingle();
      const tenantId = (tenantRow as { tenant_id?: string } | null)?.tenant_id;
      if (!tenantId) {
        console.error('[approve-invoice] ALERT idempotency_tenant_missing user=' + userId);
        return idempotencyUnavailableResponse(respHeaders);
      }
      {
        const guard = await checkIdempotency(supabaseAdmin, {
          tenantId,
          userId,
          operation: `approve-invoice:${action}`,
          key: idempotencyKey,
        });
        rememberIdempotency(req, supabaseAdmin, guard.id);
        if (guard.duplicate) {
          return new Response(
            JSON.stringify({ success: false, error: 'Duplicate request (idempotency replay)', code: 'IDEMPOTENT_REPLAY' }),
            { status: 409, headers: respHeaders }
          );
        }
      }
    }

    // Check permissions based on action
    if (action === 'submit') {
      // Anyone with edit permission can submit for approval
      const { data: canEdit, error: canEditError } = await supabase.rpc('check_section_permission', {
        _user_id: userId,
        _section: 'invoices',
        _action: 'edit'
      });
      if (canEditError) {
        console.error('[approve-invoice] Permission check failed:', canEditError.message);
        return permissionFailureResponse(canEditError, respHeaders);
      }

      if (!canEdit) {
        const { data: isAdmin, error: submitRoleError } = await supabase.rpc('has_role', { _user_id: userId, _role: 'admin' });
        if (submitRoleError) {
          console.error('[approve-invoice] Role check failed:', submitRoleError.message);
          return permissionFailureResponse(submitRoleError, respHeaders);
        }
        if (!isAdmin) {
          return new Response(
            JSON.stringify({ success: false, error: 'ليس لديك صلاحية لتقديم الفاتورة للموافقة', code: 'NO_PERMISSION' }),
            { status: 403, headers: respHeaders }
          );
        }
      }

      // Validate current status
      if (invoice.approval_status !== 'draft') {
        return new Response(
          JSON.stringify({ success: false, error: 'يمكن تقديم المسودات فقط للموافقة', code: 'INVALID_STATUS' }),
          { status: 400, headers: respHeaders }
        );
      }

      // Submit for approval
      keepIdempotency(req); // point of no return: first write
      const { data: submitted, error: updateError } = await supabase
        .from('invoices')
        .update({
          approval_status: 'pending',
          submitted_at: new Date().toISOString()
        })
        .eq('id', invoice_id)
        .eq('approval_status', 'draft')
        .neq('status', 'cancelled')
        .select('id');

      if (updateError) {
        console.error('[approve-invoice] Update error:', updateError);
        throw updateError;
      }
      if (!submitted || submitted.length !== 1) return stateChangedResponse();

      console.log(`[approve-invoice] Invoice ${invoice_id} submitted for approval`);

      return new Response(
        JSON.stringify({ 
          success: true, 
          message: 'تم تقديم الفاتورة للموافقة',
          new_status: 'pending'
        }),
        { status: 200, headers: respHeaders }
      );
    }

    // For approve/reject, need admin or accountant role
    const { data: isAdmin, error: adminRoleError } = await supabase.rpc('has_role', { _user_id: userId, _role: 'admin' });
    const { data: isAccountant, error: accountantRoleError } = await supabase.rpc('has_role', { _user_id: userId, _role: 'accountant' });
    if (adminRoleError || accountantRoleError) {
      console.error('[approve-invoice] Role check failed:', (adminRoleError || accountantRoleError)?.message);
      return permissionFailureResponse(adminRoleError || accountantRoleError, respHeaders);
    }

    if (!isAdmin && !isAccountant) {
      return new Response(
        JSON.stringify({ success: false, error: 'ليس لديك صلاحية للموافقة على الفواتير', code: 'NO_PERMISSION' }),
        { status: 403, headers: respHeaders }
      );
    }

    // Prevent self-approval
    if (invoice.created_by === userId && action === 'approve') {
      return new Response(
        JSON.stringify({ success: false, error: 'لا يمكنك الموافقة على فاتورتك الخاصة', code: 'SELF_APPROVAL' }),
        { status: 403, headers: respHeaders }
      );
    }

    // Validate current status
    if (invoice.approval_status !== 'pending') {
      return new Response(
        JSON.stringify({ success: false, error: 'يمكن الموافقة/الرفض على الفواتير المعلقة فقط', code: 'INVALID_STATUS' }),
        { status: 400, headers: respHeaders }
      );
    }

    if (action === 'approve') {
      // Approve the invoice
      keepIdempotency(req); // point of no return: first write
      const { data: approvedRows, error: updateError } = await supabase
        .from('invoices')
        .update({
          approval_status: 'approved',
          approved_at: new Date().toISOString(),
          approved_by: userId,
          rejection_reason: null
        })
        .eq('id', invoice_id)
        .eq('approval_status', 'pending')
        .neq('status', 'cancelled')
        .select('id');

      if (updateError) {
        console.error('[approve-invoice] Approval error:', updateError);
        throw updateError;
      }
      if (!approvedRows || approvedRows.length !== 1) return stateChangedResponse();

      // Auto-post to GL via atomic engine (idempotent at DB level).
      // The approval and the posting are two separate writes. If the posting fails, the approval is rolled back by a
      // conditional update (only a row still approved by THIS user), the failure is logged as an ALERT and the call
      // returns 500, so an approved invoice without a journal is never left behind.
      let postingError: unknown = null;
      try {
        const { postDocument } = await import('../_shared/posting.ts');
        const tenantId = (invoice as { tenant_id?: string }).tenant_id;
        if (!tenantId) {
          throw new Error('invoice has no tenant_id; cannot post');
        }
        const journalId = await postDocument(supabaseAdmin, {
          event: 'invoice.approved',
          sourceType: 'invoice',
          sourceId: invoice_id,
          tenantId,
          ctx: {
            total_amount: Number(invoice.total_amount) || 0,
            subtotal: Number(invoice.subtotal ?? invoice.total_amount) || 0,
            tax_amount: Number(invoice.tax_amount) || 0,
          },
          description: `فاتورة مبيعات رقم ${invoice.invoice_number} - ${invoice.customers?.name || 'عميل'}`,
        });
        console.log(`[approve-invoice] Auto-posted journal ${journalId} for invoice ${invoice_id}`);
      } catch (journalErr) {
        postingError = journalErr;
      }

      if (postingError) {
        const pe = postingError as { code?: string; message?: string };
        const failCode = String(pe?.code ?? 'unknown');
        console.error('[approve-invoice] ALERT auto_post_failed invoice=' + invoice_id + ' user=' + userId + ' sqlstate=' + failCode, postingError);
        const tenantForRollback = (invoice as { tenant_id?: string }).tenant_id ?? null;

        // The posting may have succeeded before the error reached us (lost reply, timeout). If a posted journal exists for the invoice, do NOT undo the approval.
        const { data: alreadyPosted } = await supabaseAdmin
          .from('document_posting_log')
          .select('journal_id')
          .eq('document_type', 'invoice')
          .eq('document_id', invoice_id)
          .eq('status', 'posted')
          .limit(1);
        if (alreadyPosted && alreadyPosted.length > 0) {
          console.error('[approve-invoice] ALERT auto_post_error_but_journal_exists invoice=' + invoice_id);
          return new Response(
            JSON.stringify({ success: true, message: 'تم اعتماد الفاتورة بنجاح', new_status: 'approved' }),
            { status: 200, headers: respHeaders }
          );
        }

        let rolledBackOk = false;
        if (tenantForRollback) {
          const { data: rolledBack, error: rollbackError } = await supabaseAdmin
            .from('invoices')
            .update({ approval_status: 'pending', approved_at: null, approved_by: null })
            .eq('id', invoice_id)
            .eq('tenant_id', tenantForRollback)
            .eq('approval_status', 'approved')
            .eq('approved_by', userId)
            .select('id');
          rolledBackOk = !rollbackError && !!rolledBack && rolledBack.length === 1;
          if (!rolledBackOk) {
            console.error('[approve-invoice] ALERT approval_rollback_failed invoice=' + invoice_id + ' rows=' + (rolledBack ? rolledBack.length : 'null'), rollbackError);
          }
        }

        if (rolledBackOk) {
          // The approval was undone (exactly one row), so nothing is left behind: release the key so the user can retry.
          releaseIdempotency(req);
          return new Response(
            JSON.stringify({ success: false, error: 'فشل ترحيل القيد، لم يتم اعتماد الفاتورة', code: 'POSTING_FAILED', reason: failCode, rolled_back: true }),
            { status: 500, headers: respHeaders }
          );
        }

        // The approval stands but there is no journal: tell the admins/accountants with a visible notification (same path as process-payment).
        try {
          const { data: staff } = await supabaseAdmin
            .from('user_roles')
            .select('user_id')
            .eq('tenant_id', tenantForRollback ?? '')
            .in('role', ['admin', 'accountant']);
          const rows = (staff ?? []).map((r: { user_id: string }) => ({
            user_id: r.user_id,
            tenant_id: tenantForRollback,
            type: 'error',
            title: 'فاتورة معتمدة بدون قيد محاسبي',
            message: `الفاتورة ${invoice.invoice_number ?? invoice_id} اعتُمدت لكن فشل ترحيل القيد وتعذّر التراجع عن الاعتماد. راجع الفاتورة قبل أي إجراء.`,
          }));
          if (rows.length > 0) {
            const { error: alertError } = await supabaseAdmin.from('notifications').insert(rows);
            if (alertError) console.error('[approve-invoice] notification insert failed:', alertError.message);
          } else {
            console.error('[approve-invoice] No admin/accountant to alert for tenant', tenantForRollback);
          }
        } catch (alertErr) {
          console.error('[approve-invoice] notification failed:', alertErr);
        }
        return new Response(
          JSON.stringify({ success: false, error: 'الاعتماد قائم لكن لم يُرحَّل قيد الفاتورة. تم تنبيه المسؤولين.', code: 'APPROVAL_ROLLBACK_FAILED', reason: failCode, rolled_back: false }),
          { status: 500, headers: respHeaders }
        );
      }

      console.log(`[approve-invoice] Invoice ${invoice_id} approved by ${userId}`);

      return new Response(
        JSON.stringify({ 
          success: true, 
          message: 'تم اعتماد الفاتورة بنجاح',
          new_status: 'approved'
        }),
        { status: 200, headers: respHeaders }
      );
    }

    if (action === 'reject') {
      // Reject the invoice
      keepIdempotency(req); // point of no return: first write
      const { data: rejectedRows, error: updateError } = await supabase
        .from('invoices')
        .update({
          approval_status: 'rejected',
          rejection_reason: rejection_reason,
          approved_at: null,
          approved_by: null
        })
        .eq('id', invoice_id)
        .eq('approval_status', 'pending')
        .neq('status', 'cancelled')
        .select('id');

      if (updateError) {
        console.error('[approve-invoice] Rejection error:', updateError);
        throw updateError;
      }
      if (!rejectedRows || rejectedRows.length !== 1) return stateChangedResponse();

      console.log(`[approve-invoice] Invoice ${invoice_id} rejected by ${userId}: ${rejection_reason}`);

      return new Response(
        JSON.stringify({ 
          success: true, 
          message: 'تم رفض الفاتورة',
          new_status: 'rejected'
        }),
        { status: 200, headers: respHeaders }
      );
    }

    return new Response(
      JSON.stringify({ success: false, error: 'Invalid action', code: 'INVALID_ACTION' }),
      { status: 400, headers: respHeaders }
    );

  } catch (error) {
    console.error('[approve-invoice] Error:', error);
    return new Response(
      JSON.stringify({ 
        success: false, 
        error: error instanceof Error ? error.message : 'Internal server error',
        code: 'INTERNAL_ERROR'
      }),
      { status: 500, headers: respHeaders }
    );
  }
}, corsHeaders));
