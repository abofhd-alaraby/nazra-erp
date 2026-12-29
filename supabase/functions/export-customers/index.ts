// H05 / 4.30: رؤوس CORS من وحدة مشتركة بأصل واحد مسموح
import { corsHeaders } from "../_shared/cors.ts";
import { getCorrelationId } from "../_shared/idempotency.ts";
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders })
  }

  // Outside the try on purpose: the catch needs these too, and a const declared inside
  // the try is not in scope there - the error path threw an error of its own.
  const correlationId = getCorrelationId(req)
  const respHeaders = { ...corsHeaders, 'Content-Type': 'application/json', 'x-correlation-id': correlationId }

  try {
    const authHeader = req.headers.get('Authorization')
    if (!authHeader) {
      console.error('No Authorization header')
      return new Response(JSON.stringify({ error: 'Unauthorized' }), {
        status: 401, headers: respHeaders
      })
    }

    const supabaseUrl = Deno.env.get('SUPABASE_URL')!
    const supabaseServiceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
    const supabaseAnonKey = Deno.env.get('SUPABASE_ANON_KEY')!

    // Verify user JWT
    const userClient = createClient(supabaseUrl, supabaseAnonKey, {
      global: { headers: { Authorization: authHeader } }
    })
    const { data: { user }, error: authError } = await userClient.auth.getUser()
    if (authError || !user) {
      console.error('Auth error:', authError?.message)
      return new Response(JSON.stringify({ error: 'Unauthorized' }), {
        status: 401, headers: respHeaders
      })
    }

    console.log('User authenticated:', user.id)

    // Get tenant via service role (most reliable - bypasses RLS)
    const adminClient = createClient(supabaseUrl, supabaseServiceKey)

    // The scope of the decision and the scope of the effect must be the same one the
    // server verified. This used to take the default tenant and, failing that, "any"
    // tenant - a silent choice of company. Now: the active tenant from the verified
    // token, a single membership as the only fallback, and more than one is refused.
    const token = authHeader.replace('Bearer ', '')
    const { data: claimsData } = await userClient.auth.getClaims(token)
    const claimTenant = (claimsData?.claims as { tenant_id?: string } | undefined)?.tenant_id ?? null

    const { data: membershipRows, error: membershipError } = await adminClient
      .from('user_tenants')
      .select('tenant_id')
      .eq('user_id', user.id)

    if (membershipError) {
      console.error('[export-customers] membership lookup failed:', membershipError.message)
      return new Response(JSON.stringify({ error: 'تعذر التحقق من نطاق الشركة', code: 'TENANT_CHECK_UNAVAILABLE' }), {
        status: 503, headers: respHeaders
      })
    }

    const tenantIds = [...new Set((membershipRows ?? [])
      .map((r) => (r as { tenant_id?: string }).tenant_id)
      .filter((v): v is string => !!v))]

    let tenantId: string | null = null
    if (claimTenant && tenantIds.includes(claimTenant)) tenantId = claimTenant
    else if (claimTenant) tenantId = null
    else if (tenantIds.length === 1) tenantId = tenantIds[0]

    if (!tenantId && !claimTenant && tenantIds.length > 1) {
      return new Response(JSON.stringify({ error: 'حسابك مرتبط بأكثر من شركة ولم يُحدَّد النطاق', code: 'AMBIGUOUS_TENANT' }), {
        status: 409, headers: respHeaders
      })
    }

    if (!tenantId) {
      console.error('No tenant found for user:', user.id)
      return new Response(JSON.stringify({ error: 'No tenant found', code: 'NO_TENANT' }), {
        status: 403, headers: respHeaders
      })
    }

    console.log('Using tenant:', tenantId)

    // Authorization: verify user has 'customers.view' permission (admin always allowed)
    // has_role and check_section_permission are granted to authenticated, not to
    // service_role. Called with the admin client they return an error and null data,
    // which reads as "forbidden" for everyone. Both take _user_id explicitly, so the
    // user's own client can call them without widening any grant.
    const { data: isAdmin, error: adminRoleError } = await userClient.rpc('has_role', { _user_id: user.id, _role: 'admin' })
    let allowed = isAdmin === true
    let permError: { message?: string } | null = adminRoleError
    if (adminRoleError && /ACCOUNT_INACTIVE/i.test(adminRoleError.message ?? '')) {
      return new Response(JSON.stringify({ error: 'حسابك موقوف. راجع مدير النظام لإعادة التفعيل.', code: 'ACCOUNT_INACTIVE' }), {
        status: 403, headers: respHeaders
      })
    }
    if (!allowed && !adminRoleError) {
      const { data: hasPerm, error: sectionError } = await userClient.rpc('check_section_permission', {
        _user_id: user.id,
        _section: 'customers',
        _action: 'view',
      })
      permError = sectionError
      allowed = hasPerm === true
    }

    // A check that failed is not a check that said no. Denial stays 403; a check that
    // could not run is 503 and says nothing about what exists behind it.
    if (!allowed && permError) {
      console.error('[export-customers] permission check unavailable:', permError.message)
      if (/ACCOUNT_INACTIVE/i.test(permError.message ?? '')) {
        return new Response(JSON.stringify({ error: 'حسابك موقوف. راجع مدير النظام لإعادة التفعيل.', code: 'ACCOUNT_INACTIVE' }), {
          status: 403, headers: respHeaders
        })
      }
      return new Response(JSON.stringify({ error: 'تعذر التحقق من الصلاحيات الآن، ولم يُنفَّذ الطلب', code: 'PERMISSION_CHECK_UNAVAILABLE' }), {
        status: 503, headers: respHeaders
      })
    }

    if (!allowed) {
      return new Response(JSON.stringify({ error: 'Forbidden' }), {
        status: 403, headers: respHeaders
      })
    }

    // Fetch all customers for this tenant
    const { data: customers, error: fetchError } = await adminClient
      .from('customers')
      .select('name, phone, email, customer_type, vip_level, governorate, city, current_balance, credit_limit, payment_terms_days, is_active, created_at, total_purchases_cached, invoice_count_cached')
      .eq('tenant_id', tenantId)
      .order('name')

    if (fetchError) {
      console.error('Fetch error:', fetchError.message)
      return new Response(JSON.stringify({ error: fetchError.message }), {
        status: 500, headers: respHeaders
      })
    }

    console.log('Customers fetched:', customers?.length)

    // Build CSV with BOM for Arabic support
    const BOM = '\uFEFF'
    const csvHeaders = ['الاسم', 'الهاتف', 'البريد', 'النوع', 'VIP', 'المحافظة', 'المدينة', 'الرصيد', 'حد الائتمان', 'شروط الدفع', 'الحالة', 'تاريخ الإنشاء', 'إجمالي المشتريات', 'عدد الفواتير']

    const typeMap: Record<string, string> = { individual: 'فرد', company: 'شركة', farm: 'مزرعة' }
    const vipMap: Record<string, string> = { regular: 'عادي', silver: 'فضي', gold: 'ذهبي', platinum: 'بلاتيني' }

    const rows = (customers || []).map(c => [
      c.name,
      c.phone || '',
      c.email || '',
      typeMap[c.customer_type] || c.customer_type,
      vipMap[c.vip_level] || c.vip_level,
      c.governorate || '',
      c.city || '',
      c.current_balance ?? 0,
      c.credit_limit ?? '',
      c.payment_terms_days ?? '',
      c.is_active ? 'نشط' : 'غير نشط',
      c.created_at ? new Date(c.created_at).toLocaleDateString('ar-EG') : '',
      c.total_purchases_cached ?? 0,
      c.invoice_count_cached ?? 0,
    ])

    const csvContent = BOM + [
      csvHeaders.join(','),
      ...rows.map(row => row.map(cell => `"${String(cell).replace(/^([=+\-@\t\r])/, "'$1").replace(/"/g, '""')}"`).join(','))
    ].join('\n')

    const fileName = `customers_export_${new Date().toISOString().slice(0, 10)}.csv`
    const filePath = `exports/${tenantId}/${fileName}`

    // Upload using Uint8Array for Deno compatibility
    const encoded = new TextEncoder().encode(csvContent)
    const { error: uploadError } = await adminClient.storage
      .from('documents')
      .upload(filePath, encoded, {
        contentType: 'text/csv;charset=utf-8',
        upsert: true,
      })

    if (uploadError) {
      console.error('Upload error:', uploadError.message)
      return new Response(JSON.stringify({ error: `Upload failed: ${uploadError.message}` }), {
        status: 500, headers: respHeaders
      })
    }

    // Get signed URL (valid 1 hour)
    const { data: signedUrl } = await adminClient.storage
      .from('documents')
      .createSignedUrl(filePath, 3600)

    console.log('Export complete, rows:', rows.length)

    return new Response(JSON.stringify({
      success: true,
      url: signedUrl?.signedUrl,
      fileName,
      rowCount: rows.length,
    }), {
      status: 200,
      headers: respHeaders
    })
  } catch (err) {
    console.error('Unexpected error:', String(err))
    return new Response(JSON.stringify({ error: 'Internal server error', code: 'INTERNAL_ERROR' }), {
      status: 500, headers: respHeaders
    })
  }
})
