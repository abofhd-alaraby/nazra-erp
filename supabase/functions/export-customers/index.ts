const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
}
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders })
  }

  try {
    const authHeader = req.headers.get('Authorization')
    if (!authHeader) {
      console.error('No Authorization header')
      return new Response(JSON.stringify({ error: 'Unauthorized' }), {
        status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' }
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
        status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    console.log('User authenticated:', user.id)

    // Authorization FIRST, with the caller's own verified session (userClient), before any admin read.
    // has_role / check_section_permission are executable by `authenticated` only, and they evaluate the caller's tenant.
    // Nothing here comes from the request body: user id and tenant are derived from the verified JWT and membership table.
    const unavailable = (what: string, msg?: string) => {
      console.error(what + ' failed:', msg)
      return new Response(JSON.stringify({ error: 'Permission check unavailable', code: 'PERMISSION_CHECK_UNAVAILABLE' }), {
        status: 503, headers: { ...corsHeaders, 'Content-Type': 'application/json', 'Retry-After': '30' }
      })
    }
    // An error from either check is a server problem (503), never a silent 403.
    const { data: isAdmin, error: roleError } = await userClient.rpc('has_role', { _user_id: user.id, _role: 'admin' })
    if (roleError && ((roleError as { code?: string }).code === '42501' || String(roleError.message || '').includes('ACCOUNT_INACTIVE'))) {
      return new Response(JSON.stringify({ error: 'Account inactive', code: 'ACCOUNT_INACTIVE' }), {
        status: 403, headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }
    if (roleError) return unavailable('has_role', roleError.message)
    let allowed = isAdmin === true
    if (!allowed) {
      const { data: hasPerm, error: permError } = await userClient.rpc('check_section_permission', {
        _user_id: user.id,
        _section: 'customers',
        _action: 'view',
      })
      if (permError) return unavailable('check_section_permission', permError.message)
      allowed = hasPerm === true
    }
    if (!allowed) {
      return new Response(JSON.stringify({ error: 'Forbidden' }), {
        status: 403, headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    // Admin client: read-only use, only after the check passed, always filtered by the tenant below.
    const adminClient = createClient(supabaseUrl, supabaseServiceKey)

    // The ONE tenant variable: the verified user's default membership (the same tenant the permission check above evaluated).
    // No "any tenant" fallback: the permission check is only meaningful for the default tenant.
    const { data: defaultTenant, error: dtError } = await adminClient
      .from('user_tenants')
      .select('tenant_id')
      .eq('user_id', user.id)
      .eq('is_default', true)
      .limit(1)
      .maybeSingle()
    if (dtError) console.error('Default tenant query:', dtError.message)
    const tenantId: string | null = defaultTenant?.tenant_id ?? null

    if (!tenantId) {
      console.error('No default tenant for user:', user.id)
      return new Response(JSON.stringify({ error: 'No tenant found' }), {
        status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' }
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
        status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' }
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
        status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' }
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
      headers: { ...corsHeaders, 'Content-Type': 'application/json' }
    })
  } catch (err) {
    console.error('Unexpected error:', String(err))
    return new Response(JSON.stringify({ error: 'Internal server error', code: 'INTERNAL_ERROR' }), {
      status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' }
    })
  }
})
