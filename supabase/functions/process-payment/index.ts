import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { denialClient } from '../_shared/denialHook.ts';
import { checkIdempotency, getCorrelationId, getIdempotencyKey } from "../_shared/idempotency.ts";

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

serve(async (req) => {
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

    const supabaseAdmin = denialClient(createClient, supabaseUrl, supabaseServiceKey);

    // Rate Limit Check
    console.log('[process-payment] Checking rate limit...');
    const { data: rateLimitAllowed } = await supabaseAdmin.rpc('check_rate_limit', {
      _user_id: userId,
      _endpoint: 'process-payment'
    });

    if (rateLimitAllowed === false) {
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
    const { data: hasPermission } = await supabaseAuth.rpc('check_section_permission', {
      _user_id: userId,
      _section: 'payments',
      _action: 'create'
    });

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

    // 4. Create AND post in one transaction.
    // The previous shape inserted the payment, moved the cash and then tried to post the
    // journal, swallowing any posting error as "non-fatal" — which is how payments ended up
    // recorded with no ledger entry. create_payment_posted is atomic: if posting fails,
    // nothing is written and the caller gets the error.
    const { data: postedPaymentId, error: postError } = await supabaseAuth.rpc('create_payment_posted', {
      p_payload: {
        invoice_id: paymentData.invoice_id,
        customer_id: paymentData.customer_id,
        amount: paymentData.amount,
        payment_method: paymentData.payment_method,
        payment_number: paymentData.payment_number,
        reference_number: paymentData.reference_number ?? null,
        notes: paymentData.notes ?? null,
        payment_date: new Date().toISOString().split('T')[0],
      },
    });

    if (postError || !postedPaymentId) {
      console.error('[process-payment] Payment rejected, nothing written:', postError);
      return new Response(
        JSON.stringify({
          success: false,
          error: postError?.message ?? 'Payment could not be posted',
          code: postError?.code ?? 'POSTING_FAILED',
        }),
        { status: 422, headers: respHeaders }
      );
    }

    const { data: storedPayment } = await supabaseAdmin
      .from('payments')
      .select('id, payment_number, amount')
      .eq('id', postedPaymentId)
      .single();

    const { data: updatedCustomer } = await supabaseAdmin
      .from('customers')
      .select('current_balance')
      .eq('id', paymentData.customer_id)
      .single();

    console.log('[process-payment] Payment processed successfully:', postedPaymentId);
    const result: PaymentResult = {
      success: true,
      payment_id: postedPaymentId,
      message: 'Payment processed successfully',
      details: {
        payment_number: storedPayment?.payment_number ?? paymentData.payment_number,
        amount: storedPayment?.amount ?? paymentData.amount,
        customer_new_balance: updatedCustomer?.current_balance ?? 0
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
});
