import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { checkIdempotency, getCorrelationId, getIdempotencyKey } from "../_shared/idempotency.ts";

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-supabase-client-platform, x-supabase-client-platform-version, x-supabase-client-runtime, x-supabase-client-runtime-version, idempotency-key, x-correlation-id',
  'Access-Control-Expose-Headers': 'x-correlation-id',
};

// The five values of public.payment_method, in one place. The type is not a check: the run-time
// check below is what turns a bad value into PAYMENT_METHOD_INVALID instead of a Postgres 22P02.
import {
  INVOICE_PAYMENT_METHODS as PAYMENT_METHODS,
  PAYMENT_METHOD_INVALID,
  isInvoicePaymentMethod as isPaymentMethod,
  type InvoicePaymentMethod as PaymentMethod,
} from '../_shared/payment-methods.ts';

interface PaymentData {
  customer_id: string;
  /** إلزامي: كل دفعة لازم تكون على فاتورة — القاعدة بترفض غير كده بـINVOICE_REQUIRED */
  invoice_id: string;
  amount: number;
  /** قيم enum القاعدة بالظبط: cash · bank_transfer · credit · advance_payment · installment */
  payment_method: PaymentMethod;
  payment_number: string;
  reference_number?: string;
  notes?: string;
  /** تاريخ الدفعة اللي اختاره المستخدم (YYYY-MM-DD). لو غايب، القاعدة بتستخدم تاريخ النهارده. */
  payment_date?: string;
  /** صندوق النقدية — لو موجود، التريجر بيسجل حركة income في cash_transactions */
  cash_register_id?: string;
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

    const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey);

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

    // 0. invoice_id إلزامي — الدالة في القاعدة بترفض غير كده كمان (INVOICE_REQUIRED)
    if (!paymentData.invoice_id) {
      return new Response(
        JSON.stringify({ success: false, error: 'كل دفعة لازم تكون على فاتورة', code: 'INVOICE_REQUIRED' }),
        { status: 400, headers: respHeaders }
      );
    }

    // 0.4 طريقة الدفع: النوع TypeScript مش تحقق وقت التشغيل — القيمة لازم تتحقق هنا قبل الـRPC
    if (!isPaymentMethod(paymentData.payment_method)) {
      return new Response(
        JSON.stringify({
          success: false,
          error: 'طريقة الدفع غير مدعومة',
          code: PAYMENT_METHOD_INVALID,
          details: { allowed: PAYMENT_METHODS },
        }),
        { status: 400, headers: respHeaders }
      );
    }

    // 0.5 النقدي لازم يكون له صندوق — نفس شرط القاعدة (REGISTER_REQUIRED)
    if (paymentData.payment_method === 'cash' && !paymentData.cash_register_id) {
      return new Response(
        JSON.stringify({ success: false, error: 'الدفعة النقدية لازم يكون لها صندوق', code: 'REGISTER_REQUIRED' }),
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

    // 4. Create the payment row AND post its journal in ONE database transaction.
    //    فشل الترحيل = صفر صفوف في payments، والمستدعي بياخد خطأ صريح.
    console.log('[process-payment] Creating payment and posting its journal...');
    // supabaseAuth (عميل بجلسة المستخدم) مش supabaseAdmin: الدالة بترفض النداء بلا هوية
    // مستخدم (SERVICE_ROLE_ONLY)، فنداء service_role هيفشل دايماً.
    const { data: posted, error: postError } = await supabaseAuth.rpc('create_payment_posted', {
      p_payload: {
        invoice_id: paymentData.invoice_id,
        customer_id: paymentData.customer_id,
        amount: paymentData.amount,
        payment_method: paymentData.payment_method,
        reference_number: paymentData.reference_number || null,
        notes: paymentData.notes || null,
        // تاريخ المستخدم بيتنقل زي ما هو — مبنستبدلوش بتاريخ النهارده
        payment_date: paymentData.payment_date || new Date().toISOString().split('T')[0],
        cash_register_id: paymentData.cash_register_id || null,
      },
    });

    if (postError) {
      const code = (postError.message || '').split(':')[0].trim() || 'PAYMENT_FAILED';
      const status = (code === 'PERMISSION_DENIED' || code === 'SERVICE_ROLE_ONLY') ? 403
        : (code === 'INVOICE_NOT_FOUND' || code === 'NOT_FOUND') ? 404
        : (code === 'INVOICE_PAID' || code === 'PERIOD_NOT_OPEN') ? 409
        : 400;
      console.error('[process-payment] Payment+posting failed:', postError);
      return new Response(
        JSON.stringify({ success: false, error: postError.message, code }),
        { status, headers: respHeaders }
      );
    }

    const paymentId = (posted as { payment_id?: string })?.payment_id as string;
    const paymentNumber = (posted as { payment_number?: string })?.payment_number as string;
    const journalId = (posted as { journal_id?: string })?.journal_id as string;
    console.log(`[process-payment] Payment ${paymentNumber} (${paymentId}) posted with journal ${journalId}`);

    // 5. The customer balance is recomputed by database triggers on payments (same transaction as the insert).
    // Read the balance the triggers computed
    const { data: updatedCustomer } = await supabaseAdmin
      .from('customers')
      .select('current_balance')
      .eq('id', paymentData.customer_id)
      .single();
    const newBalance = updatedCustomer?.current_balance ?? 0;

    console.log('[process-payment] Payment processed successfully:', paymentId);
    const result: PaymentResult = {
      success: true,
      payment_id: paymentId,
      message: 'Payment processed successfully',
      details: {
        payment_number: paymentNumber,
        amount: paymentData.amount,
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
});
