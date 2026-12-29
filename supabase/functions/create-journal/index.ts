import { corsHeaders } from "../_shared/cors.ts";
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { denialClient, type DenialContext } from '../_shared/denialHook.ts';
import { checkIdempotency, getCorrelationId, getIdempotencyKey } from '../_shared/idempotency.ts';
import { validateJournalDimensions } from '../_shared/journalDimensions.ts';

// H05 / 4.30: رؤوس CORS من وحدة مشتركة بأصل واحد مسموح


interface JournalEntry {
  account_id: string;
  debit_amount: number;
  credit_amount: number;
  memo?: string;
  cost_center_id?: string | null;
  project_id?: string | null;
  department_id?: string | null;
}


interface CreateJournalRequest {
  journal_date: string;
  description: string;
  entries: JournalEntry[];
  source_type?: string;
  source_id?: string;
}

Deno.serve(async (req) => {
  // Handle CORS preflight
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  const correlationId = getCorrelationId(req);
  // filled in once the token is verified; the wrapper reads it at refusal time
  const denialContext: DenialContext = { correlationId };
  const idempotencyKey = getIdempotencyKey(req);
  const respHeaders = { ...corsHeaders, 'Content-Type': 'application/json', 'x-correlation-id': correlationId };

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

    // Create admin client for operations
    const supabaseAdmin = denialClient(createClient,
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
      { context: () => denialContext },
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
    const claimTenant = (claimsData.claims as { tenant_id?: string }).tenant_id ?? null;

    // Rate Limit Check
    console.log('[create-journal] Checking rate limit...');
    const { data: rateLimitAllowed, error: rateLimitError } = await supabaseAdmin.rpc('check_rate_limit', {
      _user_id: userId,
      _endpoint: 'create-journal'
    });
    if (rateLimitError || rateLimitAllowed === null || rateLimitAllowed === undefined) {
      // A check that could not run is not a check that passed. Refuse and say so,
      // rather than letting a broken grant read as "allowed".
      console.error('[create-journal] check_rate_limit unavailable:', rateLimitError?.message ?? 'no answer');
      return new Response(
        JSON.stringify({ success: false, error: 'تعذر التحقق من حد الطلبات', code: 'RATE_LIMIT_UNAVAILABLE' }),
        { status: 503, headers: respHeaders }
      );
    }

    if (rateLimitAllowed === false) {
      console.log('[create-journal] Rate limit exceeded for user:', userId);
      return new Response(
        JSON.stringify({ success: false, error: 'تم تجاوز حد الطلبات المسموح، حاول لاحقاً', code: 'RATE_LIMITED' }),
        { status: 429, headers: respHeaders }
      );
    }

    // The scope of the decision and the scope of the effect must be the same one the
    // server verified. The active tenant comes from the verified token; the only fallback
    // is a single membership. Two memberships and no claim is ambiguous, and ambiguous is
    // refused, never defaulted - picking one silently is how a write lands on the wrong
    // company.
    const { data: membershipRows, error: membershipError } = await supabaseAdmin
      .from('user_tenants')
      .select('tenant_id')
      .eq('user_id', userId);

    if (membershipError) {
      console.error('[create-journal] membership lookup failed:', membershipError.message);
      return new Response(
        JSON.stringify({ success: false, error: 'تعذر التحقق من نطاق الشركة', code: 'TENANT_CHECK_UNAVAILABLE' }),
        { status: 503, headers: respHeaders }
      );
    }

    const tenantIds = [...new Set((membershipRows ?? [])
      .map((r) => (r as { tenant_id?: string }).tenant_id)
      .filter((t): t is string => !!t))];

    let tenantId: string | null = null;
    if (claimTenant && tenantIds.includes(claimTenant)) {
      tenantId = claimTenant;
      // The refusal record names the scope as soon as it is known, not only when the
      // token carried it.
    } else if (claimTenant) {
      // A claim naming a company the user is not a member of: refuse, say nothing more.
      return new Response(
        JSON.stringify({ success: false, error: 'لا يوجد مستأجر مرتبط بالمستخدم', code: 'NO_TENANT' }),
        { status: 403, headers: respHeaders }
      );
    } else if (tenantIds.length === 1) {
      tenantId = tenantIds[0];
    } else if (tenantIds.length === 0) {
      return new Response(
        JSON.stringify({ success: false, error: 'لا يوجد مستأجر مرتبط بالمستخدم', code: 'NO_TENANT' }),
        { status: 403, headers: respHeaders }
      );
    } else {
      return new Response(
        JSON.stringify({ success: false, error: 'حسابك مرتبط بأكثر من شركة ولم يُحدَّد النطاق', code: 'AMBIGUOUS_TENANT' }),
        { status: 409, headers: respHeaders }
      );
    }

    // Authorization completes before any business-state write. The rate-limit counter
    // above has already written: that is accounting for the request, not a change to the
    // document, so it runs first on purpose. The idempotency guard below is business
    // state, and it waits for this check.
    // Check permission - only admin or accountant
    // has_role is granted to authenticated, not to service_role: on the admin client it
    // answers permission denied with null data, which reads as "no role" and refused
    // everyone. It takes _user_id explicitly, so the user's client can call it.
    // Two independent checks, one round trip: they do not depend on each other.
    const [{ data: isAdmin, error: adminRoleError }, { data: isAccountant, error: accountantRoleError }] =
      await Promise.all([
        supabase.rpc('has_role', { _user_id: userId, _role: 'admin' }),
        supabase.rpc('has_role', { _user_id: userId, _role: 'accountant' }),
      ]);

    // A check that failed is not a check that said no. Denial is 403 with the message the
    // user already knows; a check that could not run is 503 and says nothing about what
    // exists behind it.
    const roleError = adminRoleError ?? accountantRoleError;
    if (roleError) {
      console.error('[create-journal] role check unavailable:', roleError.message);
      // A suspended account is not a transient failure: retrying will fail the same way.
      if (/ACCOUNT_INACTIVE/i.test(roleError.message ?? '')) {
        return new Response(
          JSON.stringify({ success: false, error: 'حسابك موقوف. راجع مدير النظام لإعادة التفعيل.', code: 'ACCOUNT_INACTIVE' }),
          { status: 403, headers: respHeaders }
        );
      }
      return new Response(
        JSON.stringify({ success: false, error: 'تعذر التحقق من الصلاحيات الآن، ولم يُنفَّذ الطلب', code: 'PERMISSION_CHECK_UNAVAILABLE' }),
        { status: 503, headers: respHeaders }
      );
    }

    if (!isAdmin && !isAccountant) {
      return new Response(
        JSON.stringify({ success: false, error: 'ليس لديك صلاحية لإنشاء قيود محاسبية', code: 'NO_PERMISSION' }),
        { status: 403, headers: respHeaders }
      );
    }

    denialContext.tenantId = tenantId;

    // Idempotency guard — prevent duplicate journal posting on retry
    if (idempotencyKey) {
      const guard = await checkIdempotency(supabaseAdmin, {
        tenantId,
        userId,
        operation: 'create-journal',
        key: idempotencyKey,
      });
      if (guard.duplicate) {
        return new Response(
          JSON.stringify({ success: false, error: 'Duplicate request (idempotency replay)', code: 'IDEMPOTENT_REPLAY' }),
          { status: 409, headers: respHeaders }
        );
      }
    }

    // Parse request body
    const body: CreateJournalRequest = await req.json();
    const { journal_date, description, entries, source_type, source_id } = body;

    console.log(`[create-journal] User ${userId} creating journal with ${entries?.length || 0} entries`);

    // Validate required fields
    if (!journal_date || !description || !entries || entries.length < 2) {
      return new Response(
        JSON.stringify({ 
          success: false, 
          error: 'يجب إدخال التاريخ والوصف وسطرين على الأقل', 
          code: 'MISSING_DATA' 
        }),
        { status: 400, headers: respHeaders }
      );
    }

    // Validate entries balance
    const totalDebit = entries.reduce((sum, e) => sum + (Number(e.debit_amount) || 0), 0);
    const totalCredit = entries.reduce((sum, e) => sum + (Number(e.credit_amount) || 0), 0);

    if (Math.abs(totalDebit - totalCredit) > 0.01) {
      return new Response(
        JSON.stringify({ 
          success: false, 
          error: `القيد غير متوازن: المدين (${totalDebit}) ≠ الدائن (${totalCredit})`, 
          code: 'UNBALANCED' 
        }),
        { status: 400, headers: respHeaders }
      );
    }

    if (totalDebit === 0 && totalCredit === 0) {
      return new Response(
        JSON.stringify({ success: false, error: 'لا يمكن إنشاء قيد فارغ', code: 'EMPTY_JOURNAL' }),
        { status: 400, headers: respHeaders }
      );
    }

    // Find open fiscal period
    const { data: period, error: periodError } = await supabaseAdmin
      .from('fiscal_periods')
      .select('id, name')
      .eq('tenant_id', tenantId)
      .eq('is_closed', false)
      .gte('end_date', journal_date)
      .lte('start_date', journal_date)
      .single();

    if (periodError || !period) {
      return new Response(
        JSON.stringify({ 
          success: false, 
          error: 'لا توجد فترة مالية مفتوحة لهذا التاريخ', 
          code: 'NO_PERIOD' 
        }),
        { status: 400, headers: respHeaders }
      );
    }

    // Validate all accounts exist and are active
    const accountIds = [...new Set(entries.map(e => e.account_id))];
    const { data: accounts, error: accountsError } = await supabaseAdmin
      .from('chart_of_accounts')
      .select('id, code, name, is_active')
      .eq('tenant_id', tenantId)
      .in('id', accountIds);

    if (accountsError) {
      console.error('[create-journal] Accounts fetch error:', accountsError);
      throw accountsError;
    }

    if (!accounts || accounts.length !== accountIds.length) {
      return new Response(
        JSON.stringify({ success: false, error: 'بعض الحسابات غير موجودة', code: 'INVALID_ACCOUNTS' }),
        { status: 400, headers: respHeaders }
      );
    }

    const inactiveAccounts = accounts.filter(a => !a.is_active);
    if (inactiveAccounts.length > 0) {
      return new Response(
        JSON.stringify({ 
          success: false, 
          error: `الحسابات التالية غير نشطة: ${inactiveAccounts.map(a => a.name).join(', ')}`, 
          code: 'INACTIVE_ACCOUNTS' 
        }),
        { status: 400, headers: respHeaders }
      );
    }

    const validDimensions = await validateJournalDimensions(entries, async (table, ids) => {
      const { data, error } = await supabaseAdmin.from(table)
        .select('id').eq('tenant_id', tenantId).in('id', ids);
      if (error) throw error;
      return (data ?? []).map(row => row.id as string);
    });
    if (!validDimensions) {
      return new Response(
        JSON.stringify({ success: false, error: 'أحد مراكز التكلفة أو المشاريع أو الأقسام غير متاح في الشركة الحالية', code: 'INVALID_DIMENSIONS' }),
        { status: 400, headers: respHeaders }
      );
    }

    // Create journal
    const { data: journal, error: journalError } = await supabaseAdmin
      .from('journals')
      .insert({
        tenant_id: tenantId,
        fiscal_period_id: period.id,
        journal_date,
        description,
        source_type: source_type || 'manual',
        source_id: source_id || null,
        created_by: userId,
        is_posted: false
      })
      .select()
      .single();

    if (journalError) {
      console.error('[create-journal] Journal insert error:', journalError);
      throw journalError;
    }

    // Create journal entries
    const entriesData = entries.map((entry, index) => ({
      tenant_id: tenantId,
      journal_id: journal.id,
      account_id: entry.account_id,
      line_number: index + 1,
      debit_amount: Number(entry.debit_amount) || 0,
      credit_amount: Number(entry.credit_amount) || 0,
      memo: entry.memo || null,
      cost_center_id: entry.cost_center_id || null,
      project_id: entry.project_id || null,
      department_id: entry.department_id || null,
    }));


    const { error: entriesError } = await supabaseAdmin
      .from('journal_entries')
      .insert(entriesData);

    if (entriesError) {
      console.error('[create-journal] Entries insert error:', entriesError);
      // Try to clean up the journal
      await supabaseAdmin.from('journals').delete().eq('id', journal.id);
      throw entriesError;
    }

    console.log(`[create-journal] Created journal ${journal.journal_number} with ${entries.length} entries`);

    return new Response(
      JSON.stringify({ 
        success: true, 
        journal_id: journal.id,
        journal_number: journal.journal_number,
        message: 'تم إنشاء القيد بنجاح'
      }),
      { status: 200, headers: respHeaders }
    );

  } catch (error) {
    // Log full error server-side; never expose raw DB messages to clients.
    console.error('[create-journal] Error:', error);
    return new Response(
      JSON.stringify({
        success: false,
        error: 'Internal server error',
        code: 'INTERNAL_ERROR',
      }),
      { status: 500, headers: respHeaders }
    );
  }
});
