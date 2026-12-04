import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { permissionFailureResponse } from '../_shared/permission-errors.ts';
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-supabase-client-platform, x-supabase-client-platform-version, x-supabase-client-runtime, x-supabase-client-runtime-version',
};

interface InvoiceData {
  customer_id: string;
  total_amount: number;
  payment_method?: string;
  items?: Array<{
    product_id: string;
    quantity: number;
    unit_price: number;
  }>;
}

interface ValidationResult {
  valid: boolean;
  message?: string;
  error?: string;
  code?: string;
  details?: Record<string, unknown>;
}

serve(async (req) => {
  // Handle CORS preflight
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  console.log('[validate-invoice] Request received');

  try {
    const supabaseUrl = Deno.env.get('SUPABASE_URL');
    const supabaseServiceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
    const supabaseAnonKey = Deno.env.get('SUPABASE_ANON_KEY');

    if (!supabaseUrl || !supabaseServiceKey) {
      console.error('[validate-invoice] Missing environment variables');
      return new Response(
        JSON.stringify({ valid: false, error: 'Server configuration error' }),
        { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Get auth header
    const authHeader = req.headers.get('Authorization');
    if (!authHeader?.startsWith('Bearer ')) {
      console.log('[validate-invoice] Missing or invalid Authorization header');
      return new Response(
        JSON.stringify({ valid: false, error: 'Unauthorized', code: 'UNAUTHORIZED' }),
        { status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Create Supabase client with user token for auth
    const supabaseAuth = createClient(supabaseUrl, supabaseAnonKey!, {
      global: { headers: { Authorization: authHeader } }
    });

    // Validate JWT and get claims
    const token = authHeader.replace('Bearer ', '');
    const { data: claimsData, error: claimsError } = await supabaseAuth.auth.getClaims(token);
    
    if (claimsError || !claimsData?.claims) {
      console.error('[validate-invoice] JWT validation failed:', claimsError);
      return new Response(
        JSON.stringify({ valid: false, error: 'Invalid token', code: 'INVALID_TOKEN' }),
        { status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    const userId = claimsData.claims.sub;
    console.log('[validate-invoice] User authenticated:', userId);

    // Create admin client for DB operations
    const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey);

    // Rate Limit Check
    console.log('[validate-invoice] Checking rate limit...');
    const { data: rateLimitAllowed, error: rateLimitError } = await supabaseAdmin.rpc('check_rate_limit', {
      _user_id: userId,
      _endpoint: 'validate-invoice'
    });

    // Fail closed: an error from the limiter must not let the request through.
    if (rateLimitError) {
      console.error('[validate-invoice] Rate limit check failed:', rateLimitError.message);
      return new Response(
        JSON.stringify({ success: false, valid: false, error: 'خدمة التحقق من الحد غير متاحة، حاول لاحقاً', code: 'RATE_LIMIT_UNAVAILABLE' }),
        { status: 503, headers: { ...corsHeaders, 'Content-Type': 'application/json', 'Retry-After': '30' } }
      );
    }

    if (rateLimitAllowed !== true) {
      console.log('[validate-invoice] Rate limit exceeded for user:', userId);
      return new Response(
        JSON.stringify({ valid: false, error: 'تم تجاوز حد الطلبات المسموح، حاول لاحقاً', code: 'RATE_LIMITED' }),
        { status: 429, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Parse request body
    const body = await req.json();
    const invoiceData: InvoiceData = body.invoice_data;

    if (!invoiceData) {
      return new Response(
        JSON.stringify({ valid: false, error: 'Missing invoice_data', code: 'MISSING_DATA' }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // 1. Check permission using DB function
    console.log('[validate-invoice] Checking section permission...');
    const { data: hasPermission, error: permError } = // Run as the caller: these checks resolve the company via auth.uid(),
    // which is NULL under the service role (admins were wrongly denied).
    await supabaseAuth.rpc('check_section_permission', {
      _user_id: userId,
      _section: 'invoices',
      _action: 'create'
    });

    if (permError) {
      console.error('[validate-invoice] Permission check error:', permError);
      return permissionFailureResponse(permError, { ...corsHeaders, 'Content-Type': 'application/json' }, { valid: false });
    }

    if (!hasPermission) {
      console.log('[validate-invoice] Permission denied for user:', userId);
      return new Response(
        JSON.stringify({ valid: false, error: 'Permission denied', code: 'NO_PERMISSION' }),
        { status: 403, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // total_amount must be a finite number greater than zero (owner decision 14: a zero total is not allowed) before it reaches the limit or credit checks (a string, NaN or a negative value would skip them).
    const totalAmount = invoiceData.total_amount as unknown;
    if (typeof totalAmount !== 'number' || !Number.isFinite(totalAmount) || totalAmount <= 0) {
      return new Response(
        JSON.stringify({ valid: false, error: 'Invalid total_amount', code: 'INVALID_TOTAL' }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // 2. Check financial limit
    console.log('[validate-invoice] Checking financial limit...');
    const { data: withinLimit, error: limitError } = await supabaseAuth.rpc('check_financial_limit', {
      _user_id: userId,
      _limit_type: 'invoice',
      _value: invoiceData.total_amount
    });

    if (limitError) {
      console.error('[validate-invoice] Limit check error:', limitError);
      return permissionFailureResponse(limitError, { ...corsHeaders, 'Content-Type': 'application/json' }, { valid: false });
    }

    if (!withinLimit) {
      console.log('[validate-invoice] Invoice amount exceeds limit:', invoiceData.total_amount);
      return new Response(
        JSON.stringify({ 
          valid: false,
          error: 'Invoice amount exceeds your role limit', 
          code: 'LIMIT_EXCEEDED',
          details: { requested_amount: invoiceData.total_amount }
        }),
        { status: 403, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Resolve user's tenant for tenant-scoped queries
    // The tenant the permission checks evaluated: get_current_tenant() through the caller's own session (the same auth.uid() resolution the checks use).
    // A read error is a server problem (503), never "no tenant".
    const { data: currentTenant, error: vTenantError } = await supabaseAuth.rpc('get_current_tenant');
    if (vTenantError) {
      console.error('[validate-invoice] get_current_tenant failed:', vTenantError.message);
      return permissionFailureResponse(vTenantError, { ...corsHeaders, 'Content-Type': 'application/json' }, { valid: false });
    }
    const tenantId = typeof currentTenant === 'string' && currentTenant.length > 0 ? currentTenant : undefined;
    if (!tenantId) {
      return new Response(
        JSON.stringify({ valid: false, error: 'No tenant context', code: 'NO_TENANT' }),
        { status: 403, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // 3. Validate customer credit limit — TENANT-SCOPED
    if (invoiceData.customer_id) {
      // A malformed id is a client error (400), not a lookup failure.
      if (typeof invoiceData.customer_id !== 'string' || !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(invoiceData.customer_id)) {
        return new Response(
          JSON.stringify({ valid: false, error: 'Invalid customer_id', code: 'INVALID_CUSTOMER_ID' }),
          { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        );
      }
      console.log('[validate-invoice] Checking customer credit limit...');
      const { data: customer, error: customerError } = await supabaseAdmin
        .from('customers')
        .select('credit_limit, current_balance, name')
        .eq('id', invoiceData.customer_id)
        .eq('tenant_id', tenantId)
        .maybeSingle();

      if (customerError) {
        // A real lookup failure is a server problem; "not found" is only the no-row case below.
        console.error('[validate-invoice] Customer lookup error:', customerError.message);
        return new Response(
          JSON.stringify({ valid: false, error: 'Customer lookup unavailable', code: 'CUSTOMER_LOOKUP_UNAVAILABLE' }),
          { status: 503, headers: { ...corsHeaders, 'Content-Type': 'application/json', 'Retry-After': '30' } }
        );
      }
      if (!customer) {
        return new Response(
          JSON.stringify({ valid: false, error: 'Customer not found', code: 'CUSTOMER_NOT_FOUND' }),
          { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        );
      }

      if (customer) {
        const currentBalance = customer.current_balance || 0;
        const creditLimit = customer.credit_limit || 0;
        // Only the on-credit part counts toward the limit; cash is settled immediately.
        const creditPortion = invoiceData.payment_method === 'cash' ? 0 : invoiceData.total_amount;
        const newBalance = currentBalance + creditPortion;

        // A limit of 0/null means "no limit".
        if (creditPortion > 0 && creditLimit > 0 && newBalance > creditLimit) {
          console.log('[validate-invoice] Customer credit limit exceeded');

          return new Response(
            JSON.stringify({ 
              valid: false,
              error: 'Customer credit limit exceeded',
              code: 'CREDIT_LIMIT_EXCEEDED'
            }),
            { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
          );
        }
      }
    }

    // 4. Validate products exist and have stock (optional)
    if (invoiceData.items && invoiceData.items.length > 0) {
      console.log('[validate-invoice] Validating products...');
      const productIds = invoiceData.items.map(item => item.product_id);
      
      const { data: products, error: productsError } = await supabaseAdmin
        .from('products')
        .select('id, name, is_active')
        .in('id', productIds)
        .eq('tenant_id', tenantId);

      if (productsError) {
        console.error('[validate-invoice] Products lookup error:', productsError);
        return new Response(
          JSON.stringify({ valid: false, error: 'Products validation failed', code: 'PRODUCTS_ERROR' }),
          { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        );
      }

      // Check for inactive products
      const inactiveProducts = products?.filter(p => !p.is_active) || [];
      if (inactiveProducts.length > 0) {
        return new Response(
          JSON.stringify({ 
            valid: false,
            error: 'Some products are inactive',
            code: 'INACTIVE_PRODUCTS',
            details: { inactive_products: inactiveProducts.map(p => p.name) }
          }),
          { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        );
      }

      // Check if all products exist
      const foundProductIds = products?.map(p => p.id) || [];
      const missingProducts = productIds.filter(id => !foundProductIds.includes(id));
      if (missingProducts.length > 0) {
        return new Response(
          JSON.stringify({ 
            valid: false,
            error: 'Some products not found',
            code: 'PRODUCTS_NOT_FOUND',
            details: { missing_product_ids: missingProducts }
          }),
          { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        );
      }
    }

    console.log('[validate-invoice] Validation passed');
    const result: ValidationResult = { 
      valid: true, 
      message: 'Invoice validation passed' 
    };

    return new Response(
      JSON.stringify(result),
      { headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );

  } catch (error) {
    console.error('[validate-invoice] Unexpected error:', error);
    return new Response(
      JSON.stringify({ valid: false, error: 'Internal server error', code: 'INTERNAL_ERROR' }),
      { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );
  }
});
