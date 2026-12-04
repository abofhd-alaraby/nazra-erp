import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { permissionFailureResponse } from '../_shared/permission-errors.ts';
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { checkIdempotency, getCorrelationId, getIdempotencyKey, isRollbackSafeSqlState, keepIdempotency, releaseIdempotency, rememberIdempotency, withIdempotencyRelease } from "../_shared/idempotency.ts";

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-supabase-client-platform, x-supabase-client-platform-version, x-supabase-client-runtime, x-supabase-client-runtime-version, idempotency-key, x-correlation-id',
  'Access-Control-Expose-Headers': 'x-correlation-id',
};

interface PaymentData {
  customer_id: string;
  invoice_id?: string;
  amount: number;
  payment_method: 'cash' | 'credit_card' | 'bank_transfer' | 'check';
  payment_number: string;
  reference_number?: string;
  notes?: string;
}

interface PaymentResult {
  success: boolean;
  payment_id?: string;
  message?: string;
  error?: string;
  code?: string;
  details?: Record<string, unknown>;
}

serve(withIdempotencyRelease(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  const correlationId = getCorrelationId(req);
  const idempotencyKey = getIdempotencyKey(req);
  const respHeaders = { ...corsHeaders, 'Content-Type': 'application/json', 'x-correlation-id': correlationId };
  console.log('[process-payment] Request received', { correlationId, idempotencyKey });

  try {
    const supabaseUrl = Deno.env.get('SUPABASE_URL');
    const supabaseServiceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
    const supabaseAnonKey = Deno.env.get('SUPABASE_ANON_KEY');

    if (!supabaseUrl || !supabaseServiceKey) {
      console.error('[process-payment] Missing environment variables');
      return new Response(
        JSON.stringify({ success: false, error: 'Server configuration error' }),
        { status: 500, headers: respHeaders }
      );
    }

    // Get auth header
    const authHeader = req.headers.get('Authorization');
    if (!authHeader?.startsWith('Bearer ')) {
      return new Response(
        JSON.stringify({ success: false, error: 'Unauthorized', code: 'UNAUTHORIZED' }),
        { status: 401, headers: respHeaders }
      );
    }

    // Validate JWT
    const supabaseAuth = createClient(supabaseUrl, supabaseAnonKey!, {
      global: { headers: { Authorization: authHeader } }
    });

    const token = authHeader.replace('Bearer ', '');
    const { data: claimsData, error: claimsError } = await supabaseAuth.auth.getClaims(token);
    
    if (claimsError || !claimsData?.claims) {
      return new Response(
        JSON.stringify({ success: false, error: 'Invalid token', code: 'INVALID_TOKEN' }),
        { status: 401, headers: respHeaders }
      );
    }

    const userId = claimsData.claims.sub;
    console.log('[process-payment] User authenticated:', userId);

    const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey);

    // Rate Limit Check
    console.log('[process-payment] Checking rate limit...');
    const { data: rateLimitAllowed, error: rateLimitError } = await supabaseAdmin.rpc('check_rate_limit', {
      _user_id: userId,
      _endpoint: 'process-payment'
    });

    // Fail closed: an error from the limiter must not let the request through.
    if (rateLimitError) {
      console.error('[process-payment] Rate limit check failed:', rateLimitError.message);
      return new Response(
        JSON.stringify({ success: false, error: 'خدمة التحقق من الحد غير متاحة، حاول لاحقاً', code: 'RATE_LIMIT_UNAVAILABLE' }),
        { status: 503, headers: { ...corsHeaders, 'Content-Type': 'application/json', 'Retry-After': '30' } }
      );
    }

    if (rateLimitAllowed !== true) {
      console.log('[process-payment] Rate limit exceeded for user:', userId);
      return new Response(
        JSON.stringify({ success: false, error: 'تم تجاوز حد الطلبات المسموح، حاول لاحقاً', code: 'RATE_LIMITED' }),
        { status: 429, headers: respHeaders }
      );
    }

    const body = await req.json();
    const paymentData: PaymentData = body.payment_data;

    if (!paymentData) {
      return new Response(
        JSON.stringify({ success: false, error: 'Missing payment_data', code: 'MISSING_DATA' }),
        { status: 400, headers: respHeaders }
      );
    }

    // 1. Check permission
    console.log('[process-payment] Checking section permission...');
    const { data: hasPermission, error: permissionError } = await supabaseAuth.rpc('check_section_permission', {
      _user_id: userId,
      _section: 'payments',
      _action: 'create'
    });

    if (permissionError) {
      console.error('[process-payment] Permission check failed:', permissionError.message);
      return permissionFailureResponse(permissionError, respHeaders);
    }

    if (!hasPermission) {
      return new Response(
        JSON.stringify({ success: false, error: 'Permission denied', code: 'NO_PERMISSION' }),
        { status: 403, headers: respHeaders }
      );
    }

    // Resolve tenant once (REQUIRED for tenant-scoped service-role queries).
    const { data: tenantRow } = await supabaseAdmin
      .from('user_tenants')
      .select('tenant_id')
      .eq('user_id', userId)
      .limit(1)
      .maybeSingle();
    const tenantId = (tenantRow as { tenant_id?: string } | null)?.tenant_id ?? '';
    if (!tenantId) {
      return new Response(
        JSON.stringify({ success: false, error: 'No tenant context', code: 'NO_TENANT' }),
        { status: 403, headers: respHeaders }
      );
    }

    // 1.5 Idempotency guard — prevent duplicate payment posting on retry/replay
    if (idempotencyKey) {
      const guard = await checkIdempotency(supabaseAdmin, {
        tenantId,
        userId,
        operation: 'process-payment',
        key: idempotencyKey,
      });
      rememberIdempotency(req, supabaseAdmin, guard.id);
      if (guard.duplicate) {
        console.log('[process-payment] Replay detected, rejecting', { correlationId, idempotencyKey });
        return new Response(
          JSON.stringify({ success: false, error: 'Duplicate request (idempotency replay)', code: 'IDEMPOTENT_REPLAY' }),
          { status: 409, headers: respHeaders }
        );
      }
    }

    // 2. Validate customer exists — TENANT-SCOPED
    console.log('[process-payment] Validating customer...');
    const { data: customer, error: customerError } = await supabaseAdmin
      .from('customers')
      .select('id, name, current_balance')
      .eq('id', paymentData.customer_id)
      .eq('tenant_id', tenantId)
      .single();

    if (customerError || !customer) {
      return new Response(
        JSON.stringify({ success: false, error: 'Customer not found', code: 'CUSTOMER_NOT_FOUND' }),
        { status: 400, headers: respHeaders }
      );
    }

    // 3. If invoice_id provided, validate invoice — TENANT-SCOPED
    let invoice = null;
    if (paymentData.invoice_id) {
      console.log('[process-payment] Validating invoice...');
      const { data: invoiceData, error: invoiceError } = await supabaseAdmin
        .from('invoices')
        .select('id, invoice_number, total_amount, paid_amount, payment_status')
        .eq('id', paymentData.invoice_id)
        .eq('tenant_id', tenantId)
        .single();

      if (invoiceError || !invoiceData) {
        return new Response(
          JSON.stringify({ success: false, error: 'Invoice not found', code: 'INVOICE_NOT_FOUND' }),
          { status: 400, headers: respHeaders }
        );
      }

      invoice = invoiceData;

      // Check if payment amount is valid
      const remainingAmount = (invoice.total_amount || 0) - (invoice.paid_amount || 0);
      if (paymentData.amount > remainingAmount) {
        return new Response(
          JSON.stringify({ 
            success: false,
            error: 'Payment amount exceeds invoice balance',
            code: 'AMOUNT_EXCEEDS_BALANCE',
            details: {
              invoice_total: invoice.total_amount,
              already_paid: invoice.paid_amount,
              remaining: remainingAmount,
              requested: paymentData.amount
            }
          }),
          { status: 400, headers: respHeaders }
        );
      }
    }

    // 4. Create payment record
    console.log('[process-payment] Creating payment record...');
    // Point of no return: marked BEFORE the insert, because the insert can commit and still return an error.
    keepIdempotency(req);
    const { data: payment, error: paymentError } = await supabaseAdmin
      .from('payments')
      .insert({
        tenant_id: tenantId,
        customer_id: paymentData.customer_id,
        invoice_id: paymentData.invoice_id || null,
        amount: paymentData.amount,
        payment_method: paymentData.payment_method,
        payment_number: paymentData.payment_number,
        reference_number: paymentData.reference_number || null,
        notes: paymentData.notes || null,
        created_by: userId,
        payment_date: new Date().toISOString().split('T')[0]
      })
      .select()
      .single();

    if (paymentError) {
      // A rollback-safe SQLSTATE (see isRollbackSafeSqlState) means the insert was rolled back: nothing written, the key is released.
      if (typeof (paymentError as { code?: unknown }).code === 'string' && isRollbackSafeSqlState((paymentError as { code: string }).code)) releaseIdempotency(req);
      console.error('[process-payment] Error creating payment:', paymentError);
      // Server-side duplicate guard that does not depend on the idempotency header: payments.payment_number is UNIQUE
      // (payments_payment_number_key). The same number means a retry of a payment that already exists (or a rare number collision).
      // Only the payment_number constraint counts: any other unique violation on payments is a plain failure (500).
      const dupMsg = String((paymentError as { message?: string }).message ?? '') + String((paymentError as { details?: string }).details ?? '');
      if ((paymentError as { code?: string }).code === '23505' && dupMsg.includes('payments_payment_number_key')) {
        return new Response(
          JSON.stringify({ success: false, error: 'Payment number already used', code: 'DUPLICATE_PAYMENT' }),
          { status: 409, headers: respHeaders }
        );
      }
      return new Response(
        JSON.stringify({ success: false, error: 'Failed to create payment', code: 'CREATE_FAILED' }),
        { status: 500, headers: respHeaders }
      );
    }

    // 5. Update customer balance atomically (SQL increment to prevent race conditions)
    console.log('[process-payment] Updating customer balance...');
    const { error: balanceError } = await supabaseAdmin.rpc('atomic_customer_balance_update', {
      _customer_id: paymentData.customer_id,
      _amount: paymentData.amount,
      _tenant_id: tenantId,
    });

    if (balanceError) {
      console.error('[process-payment] Error updating balance:', balanceError);
      // The payment row exists but the customer balance did not move: tell the people who can fix it (visible alert) and
      // answer 500 so the cashier sees the failure. The payment is NOT deleted (deleting it would add the amount back to the balance
      // through reverse_payment_on_delete). A retry with the same idempotency key is refused as a duplicate, so it cannot double-pay.
      try {
        const { data: staff } = await supabaseAdmin
          .from('user_roles')
          .select('user_id')
          .eq('tenant_id', tenantId)
          .in('role', ['admin', 'accountant']);
        const rows = (staff ?? []).map((r: { user_id: string }) => ({
          user_id: r.user_id,
          tenant_id: tenantId,
          type: 'error',
          title: 'فشل تحديث رصيد العميل بعد دفعة',
          message: `الدفعة ${payment.payment_number ?? payment.id} (${paymentData.amount}) سُجّلت لكن رصيد العميل لم يتحدّث. راجع الرصيد يدويًا.`,
        }));
        if (rows.length > 0) {
          const { error: alertError } = await supabaseAdmin.from('notifications').insert(rows);
          if (alertError) console.error('[process-payment] Alert insert failed:', alertError.message);
        } else {
          console.error('[process-payment] No admin/accountant to alert for tenant', tenantId);
        }
      } catch (alertErr) {
        console.error('[process-payment] Alert failed:', alertErr);
      }
      return new Response(
        JSON.stringify({ success: false, error: 'تم تسجيل الدفعة لكن تعذّر تحديث رصيد العميل', code: 'PAYMENT_BALANCE_FAILED', payment_id: payment.id }),
        { status: 500, headers: respHeaders }
      );
    }

    // Query the real balance after atomic update
    const { data: updatedCustomer } = await supabaseAdmin
      .from('customers')
      .select('current_balance')
      .eq('id', paymentData.customer_id)
      .single();
    const newBalance = updatedCustomer?.current_balance ?? 0;

    // 6. Update invoice if provided
    if (invoice) {
      console.log('[process-payment] Updating invoice...');
      const newPaidAmount = (invoice.paid_amount || 0) + paymentData.amount;
      const newPaymentStatus = newPaidAmount >= invoice.total_amount ? 'paid' : 
                               newPaidAmount > 0 ? 'partial' : 'pending';

      const { error: invoiceUpdateError } = await supabaseAdmin
        .from('invoices')
        .update({ 
          paid_amount: newPaidAmount,
          payment_status: newPaymentStatus
        })
        .eq('id', invoice.id)
        .eq('tenant_id', tenantId);

      if (invoiceUpdateError) {
        console.error('[process-payment] Error updating invoice:', invoiceUpdateError);
        // Don't fail - payment was created
      }
    }

    // 7. Auto-post to GL (idempotent at DB level).
    try {
      const { postDocument } = await import('../_shared/posting.ts');
      const event = paymentData.payment_method === 'cash' ? 'payment.received.cash' : 'payment.received';
      const journalId = await postDocument(supabaseAdmin, {
        event,
        sourceType: 'payment',
        sourceId: payment.id,
        tenantId,
        ctx: { amount: Number(paymentData.amount) || 0 },
        description: `سداد رقم ${payment.payment_number}`,
      });
      console.log(`[process-payment] Auto-posted journal ${journalId} for payment ${payment.id}`);
    } catch (postErr) {
      console.error('[process-payment] Auto-posting failed (non-fatal):', postErr);
    }

    console.log('[process-payment] Payment processed successfully:', payment.id);
    const result: PaymentResult = {
      success: true,
      payment_id: payment.id,
      message: 'Payment processed successfully',
      details: {
        payment_number: payment.payment_number,
        amount: payment.amount,
        customer_new_balance: newBalance
      }
    };

    return new Response(
      JSON.stringify(result),
      { headers: respHeaders }
    );

  } catch (error) {
    console.error('[process-payment] Unexpected error:', error);
    console.error('[process-payment] Unexpected error:', error);
    return new Response(
      JSON.stringify({ success: false, error: 'Internal server error', code: 'INTERNAL_ERROR' }),
      { status: 500, headers: respHeaders }
    );
  }
}, corsHeaders));
