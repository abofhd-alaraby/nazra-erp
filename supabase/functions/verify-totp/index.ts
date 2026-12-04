import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-supabase-client-platform, x-supabase-client-platform-version, x-supabase-client-runtime, x-supabase-client-runtime-version',
};

// Base32 alphabet for TOTP
const BASE32_ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

// Decode Base32 to bytes
function base32Decode(encoded: string): Uint8Array {
  const cleaned = encoded.toUpperCase().replace(/[^A-Z2-7]/g, '');
  const bits: number[] = [];
  
  for (const char of cleaned) {
    const val = BASE32_ALPHABET.indexOf(char);
    if (val === -1) continue;
    bits.push(...[...Array(5)].map((_, i) => (val >> (4 - i)) & 1));
  }
  
  const bytes = new Uint8Array(Math.floor(bits.length / 8));
  for (let i = 0; i < bytes.length; i++) {
    bytes[i] = bits.slice(i * 8, (i + 1) * 8).reduce((acc, bit, idx) => acc | (bit << (7 - idx)), 0);
  }
  
  return bytes;
}

// Generate random Base32 secret
function generateSecret(length = 20): string {
  const bytes = new Uint8Array(length);
  crypto.getRandomValues(bytes);
  
  let result = '';
  for (let i = 0; i < bytes.length; i += 5) {
    const chunk = bytes.slice(i, i + 5);
    const bits = Array.from(chunk).reduce((acc, byte, idx) => acc + byte.toString(2).padStart(8, '0'), '');
    for (let j = 0; j < Math.floor(bits.length / 5); j++) {
      const charBits = bits.slice(j * 5, (j + 1) * 5);
      result += BASE32_ALPHABET[parseInt(charBits, 2)];
    }
  }
  
  return result.slice(0, 32);
}

// HMAC-SHA1 implementation using Web Crypto API
async function hmacSha1(key: Uint8Array, message: Uint8Array): Promise<Uint8Array> {
  const cryptoKey = await crypto.subtle.importKey(
    'raw',
    key.buffer as ArrayBuffer,
    { name: 'HMAC', hash: 'SHA-1' },
    false,
    ['sign']
  );
  const signature = await crypto.subtle.sign('HMAC', cryptoKey, message.buffer as ArrayBuffer);
  return new Uint8Array(signature);
}

// Generate TOTP code
async function generateTOTP(secret: string, counter: number): Promise<string> {
  const secretBytes = base32Decode(secret);
  
  // Convert counter to 8-byte big-endian
  const counterBytes = new Uint8Array(8);
  for (let i = 7; i >= 0; i--) {
    counterBytes[i] = counter & 0xff;
    counter = Math.floor(counter / 256);
  }
  
  const hmac = await hmacSha1(secretBytes, counterBytes);
  
  // Dynamic truncation
  const offset = hmac[hmac.length - 1] & 0x0f;
  const code = (
    ((hmac[offset] & 0x7f) << 24) |
    ((hmac[offset + 1] & 0xff) << 16) |
    ((hmac[offset + 2] & 0xff) << 8) |
    (hmac[offset + 3] & 0xff)
  ) % 1000000;
  
  return code.toString().padStart(6, '0');
}

// Verify TOTP with time window tolerance. Returns the matched time-step counter (or null), so the caller can refuse a replay.
// Every candidate step is compared in constant time and all steps are always computed (no early return).
async function verifyTOTP(secret: string, token: string, windowSize = 1): Promise<number | null> {
  const counter = Math.floor(Date.now() / 30000);
  let matched: number | null = null;

  for (let i = -windowSize; i <= windowSize; i++) {
    const expected = await generateTOTP(secret, counter + i);
    if (timingSafeEqualStr(expected, String(token ?? ''))) {
      matched = counter + i;
    }
  }

  return matched;
}

// Constant-time string comparison (length is compared too, but only after both are padded to the same size).
function timingSafeEqualStr(a: string, b: string): boolean {
  const enc = new TextEncoder();
  const ab = enc.encode(a);
  const bb = enc.encode(b);
  const len = Math.max(ab.length, bb.length, 1);
  let diff = ab.length ^ bb.length;
  for (let i = 0; i < len; i++) {
    diff |= (ab[i] ?? 0) ^ (bb[i] ?? 0);
  }
  return diff === 0;
}

// Generate backup codes
function generateBackupCodes(count = 8): string[] {
  const codes: string[] = [];
  for (let i = 0; i < count; i++) {
    const bytes = new Uint8Array(4);
    crypto.getRandomValues(bytes);
    const code = Array.from(bytes).map(b => b.toString(16).padStart(2, '0')).join('').toUpperCase();
    codes.push(code.slice(0, 8));
  }
  return codes;
}

interface VerifyRequest {
  action: 'setup' | 'verify' | 'enable' | 'disable' | 'status';
  totp_code?: string;
  backup_code?: string;
}

Deno.serve(async (req) => {
  // Handle CORS preflight
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  try {
    // Get authorization header
    const authHeader = req.headers.get('Authorization');
    if (!authHeader?.startsWith('Bearer ')) {
      return new Response(
        JSON.stringify({ success: false, error: 'Unauthorized', code: 'UNAUTHORIZED' }),
        { status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // User-scoped client: used ONLY to verify the JWT (getClaims). It never touches user_2fa_settings.
    const supabase = createClient(
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_ANON_KEY')!,
      { global: { headers: { Authorization: authHeader } } }
    );

    // Admin client: rate limit, lockout and all 2FA table access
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
        { status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    const userId = claimsData.claims.sub as string;
    const userEmail = claimsData.claims.email as string;

    // Parse request body
    const body: VerifyRequest = await req.json();
    const { action, totp_code, backup_code } = body;

    console.log(`[verify-totp] User ${userId} action: ${action}`);

    const json = (status: number, payload: Record<string, unknown>, extra: Record<string, string> = {}) =>
      new Response(JSON.stringify(payload), {
        status,
        headers: { ...corsHeaders, 'Content-Type': 'application/json', ...extra },
      });

    // Reads the caller's settings; a read error is a 503, a missing row is { settings: null }.
    const readSettings = async () => {
      const { data, error } = await supabaseAdmin
        .from('user_2fa_settings')
        .select('*')
        .eq('user_id', userId)
        .maybeSingle();
      return { settings: data, error };
    };

    // status is read-only and carries no secret: it is answered before the limiter and the lockout, so a locked or throttled
    // user can still see the state and UI refreshes cannot burn the limiter.
    if (action === 'status') {
      // Separate, generous limit (endpoint verify-totp-status, 120 per 60 s; FIX-095 adds the config row). A missing config or limiter error is a 503.
      const { data: statusAllowed, error: statusLimitError } = await supabaseAdmin.rpc('check_rate_limit', {
        _user_id: userId,
        _endpoint: 'verify-totp-status',
      });
      if (statusLimitError) {
        console.error('[verify-totp] status limiter failed:', statusLimitError.message);
        return json(503, { success: false, error: 'Service unavailable', code: 'RATE_LIMIT_UNAVAILABLE' }, { 'Retry-After': '30' });
      }
      if (statusAllowed !== true) {
        return json(429, { success: false, error: 'Too many requests', code: 'RATE_LIMITED' });
      }
      // Read-only status for the UI (the table is no longer readable by the client). No secrets are returned.
      const { settings, error: readError } = await readSettings();
      if (readError) {
        console.error('[verify-totp] status read error:', readError.message);
        return json(503, { success: false, error: 'Service unavailable', code: 'TOTP_UNAVAILABLE' }, { 'Retry-After': '30' });
      }
      return json(200, {
        success: true,
        is_enabled: settings?.is_enabled === true,
        enabled_at: settings?.enabled_at ?? null,
        last_used_at: settings?.last_used_at ?? null,
        has_pending_setup: !!settings?.pending_secret_key,
      });
    }

    // Rate Limit Check
    console.log('[verify-totp] Checking rate limit...');
    const { data: rateLimitAllowed, error: rateLimitError } = await supabaseAdmin.rpc('check_rate_limit', {
      _user_id: userId,
      _endpoint: 'verify-totp'
    });

    // Fail closed: an error from the limiter must not let the request through.
    if (rateLimitError) {
      console.error('[verify-totp] Rate limit check failed:', rateLimitError.message);
      return new Response(
        JSON.stringify({ success: false, error: 'خدمة التحقق من الحد غير متاحة، حاول لاحقاً', code: 'RATE_LIMIT_UNAVAILABLE' }),
        { status: 503, headers: { ...corsHeaders, 'Content-Type': 'application/json', 'Retry-After': '30' } }
      );
    }

    if (rateLimitAllowed !== true) {
      console.log('[verify-totp] Rate limit exceeded for user:', userId);
      return new Response(
        JSON.stringify({ success: false, error: 'تم تجاوز حد الطلبات المسموح، حاول لاحقاً', code: 'RATE_LIMITED' }),
        { status: 429, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Everything below touches user_2fa_settings / user_2fa_state with the service-role client only.
    // The user id comes from the verified JWT claim above, never from the request body.

    // Independent failure lockout (separate from the request limiter): 5 wrong codes lock the user for 15 minutes.
    const { data: lockedUntil, error: lockError } = await supabaseAdmin.rpc('totp_check_lock', { _user_id: userId });
    if (lockError) {
      console.error('[verify-totp] lock check failed:', lockError.message);
      return json(503, { success: false, error: 'Service unavailable', code: 'TOTP_UNAVAILABLE' }, { 'Retry-After': '30' });
    }
    if (lockedUntil) {
      return json(429, { success: false, error: 'Too many wrong codes, try later', code: 'TOTP_LOCKED', locked_until: lockedUntil });
    }

    // If the failure cannot be recorded the lockout would silently stop working: answer 503 instead of a plain "wrong code".
    const registerFailure = async (): Promise<Response | null> => {
      const { error } = await supabaseAdmin.rpc('totp_register_failure', { _user_id: userId });
      if (error) {
        console.error('[verify-totp] register failure failed:', error.message);
        return json(503, { success: false, error: 'Service unavailable', code: 'TOTP_UNAVAILABLE' }, { 'Retry-After': '30' });
      }
      return null;
    };
    const replayResponse = () => json(400, { success: false, error: 'Code already used', code: 'CODE_ALREADY_USED' });

    // Checks a TOTP code or a backup code. Returns 'totp' | 'backup' | null. A TOTP step is accepted once only (replay refused).
    const checkCode = async (
      settings: { secret_key?: string | null; backup_codes?: string[] | null },
    ): Promise<'totp' | 'backup' | 'replay' | null> => {
      if (totp_code && settings.secret_key) {
        const step = await verifyTOTP(settings.secret_key, String(totp_code));
        if (step !== null) {
          const { data: consumed, error } = await supabaseAdmin.rpc('totp_consume_counter', { _user_id: userId, _counter: step });
          if (error) throw new Error('counter store failed');
          return consumed === true ? 'totp' : 'replay';
        }
      }
      if (backup_code) {
        const codes = settings.backup_codes || [];
        const candidate = String(backup_code).toUpperCase();
        let found = -1;
        for (let i = 0; i < codes.length; i++) {
          if (timingSafeEqualStr(codes[i], candidate) && found === -1) found = i;
        }
        if (found !== -1) {
          const remaining = codes.filter((_, i) => i !== found);
          const { error } = await supabaseAdmin
            .from('user_2fa_settings')
            .update({ backup_codes: remaining, last_used_at: new Date().toISOString() })
            .eq('user_id', userId);
          if (error) throw new Error('backup store failed');
          return 'backup';
        }
      }
      return null;
    };

    if (action === 'setup') {
      const { settings, error: readError } = await readSettings();
      if (readError) {
        console.error('[verify-totp] setup read error:', readError.message);
        return json(503, { success: false, error: 'Service unavailable', code: 'TOTP_UNAVAILABLE' }, { 'Retry-After': '30' });
      }

      // An already-enabled 2FA can only be re-set up with a current code (same bar as disable).
      if (settings?.is_enabled) {
        if (!totp_code && !backup_code) {
          return json(400, { success: false, error: 'Current code required', code: 'CODE_REQUIRED' });
        }
        const ok = await checkCode(settings);
        if (ok === 'replay') return replayResponse();
        if (ok !== 'totp' && ok !== 'backup') {
          const failed = await registerFailure();
          if (failed) return failed;
          return json(400, { success: false, error: 'رمز التحقق غير صحيح', code: 'INVALID_CODE' });
        }
      }

      const secret = generateSecret();
      const backupCodes = generateBackupCodes();

      // The new secret is PENDING: the active secret and the enabled flag are untouched until enable proves a code computed from the new secret.
      const { error } = await supabaseAdmin
        .from('user_2fa_settings')
        .upsert({ user_id: userId, pending_secret_key: secret, pending_backup_codes: backupCodes }, { onConflict: 'user_id' });
      if (error) {
        console.error('[verify-totp] Setup error:', error.message);
        return json(500, { success: false, error: 'Internal server error', code: 'INTERNAL_ERROR' });
      }

      const issuer = encodeURIComponent('ERP Smart Arabic');
      const account = encodeURIComponent(userEmail || userId);
      const otpauthUrl = `otpauth://totp/${issuer}:${account}?secret=${secret}&issuer=${issuer}&algorithm=SHA1&digits=6&period=30`;

      return json(200, {
        success: true,
        secret,
        otpauth_url: otpauthUrl,
        backup_codes: backupCodes,
        message: 'امسح رمز QR باستخدام تطبيق المصادقة',
      });
    }

    if (action === 'enable') {
      if (!totp_code) {
        return json(400, { success: false, error: 'يجب إدخال رمز التحقق', code: 'MISSING_CODE' });
      }
      const { settings, error: readError } = await readSettings();
      if (readError) {
        console.error('[verify-totp] enable read error:', readError.message);
        return json(503, { success: false, error: 'Service unavailable', code: 'TOTP_UNAVAILABLE' }, { 'Retry-After': '30' });
      }
      if (!settings?.pending_secret_key) {
        return json(400, { success: false, error: 'يجب إعداد 2FA أولاً', code: 'NOT_SETUP' });
      }
      // enable accepts a TOTP code computed from the PENDING secret only (backup codes are not valid for enabling)
      const step = await verifyTOTP(settings.pending_secret_key, String(totp_code));
      if (step === null) {
        const failed = await registerFailure();
        if (failed) return failed;
        return json(400, { success: false, error: 'رمز التحقق غير صحيح', code: 'INVALID_CODE' });
      }
      const { data: consumed, error: counterError } = await supabaseAdmin.rpc('totp_consume_counter', { _user_id: userId, _counter: step });
      if (counterError) throw new Error('counter store failed');
      if (consumed !== true) return replayResponse();

      const { error } = await supabaseAdmin
        .from('user_2fa_settings')
        .update({
          secret_key: settings.pending_secret_key,
          backup_codes: settings.pending_backup_codes,
          pending_secret_key: null,
          pending_backup_codes: null,
          is_enabled: true,
          enabled_at: new Date().toISOString(),
        })
        .eq('user_id', userId);
      if (error) {
        console.error('[verify-totp] enable error:', error.message);
        return json(500, { success: false, error: 'Internal server error', code: 'INTERNAL_ERROR' });
      }
      await supabaseAdmin.rpc('totp_clear_failures', { _user_id: userId });
      return json(200, { success: true, message: 'تم تفعيل المصادقة الثنائية بنجاح' });
    }

    if (action === 'verify') {
      const { settings, error: readError } = await readSettings();
      // Fail closed: a read error, a missing row, or is_enabled=false never returns verified:true.
      if (readError) {
        console.error('[verify-totp] verify read error:', readError.message);
        return json(503, { success: false, verified: false, error: 'Service unavailable', code: 'TOTP_UNAVAILABLE' }, { 'Retry-After': '30' });
      }
      if (!settings || settings.is_enabled !== true) {
        // Read succeeded and no enabled 2FA exists: required:false. Never verified:true.
        return json(200, { success: true, required: false, verified: false, code: 'TOTP_NOT_ENABLED' });
      }

      const ok = await checkCode(settings);
      if (ok === 'replay') return json(400, { success: false, verified: false, error: 'Code already used', code: 'CODE_ALREADY_USED' });
      if (ok === 'totp' || ok === 'backup') {
        await supabaseAdmin.from('user_2fa_settings').update({ last_used_at: new Date().toISOString() }).eq('user_id', userId);
        await supabaseAdmin.rpc('totp_clear_failures', { _user_id: userId });
        return json(200, { success: true, verified: true, message: 'تم التحقق بنجاح' });
      }
      const failed = await registerFailure();
      if (failed) return failed;
      return json(400, { success: false, verified: false, error: 'رمز التحقق غير صحيح', code: 'INVALID_CODE' });
    }

    if (action === 'disable') {
      if (!totp_code) {
        return json(400, { success: false, error: 'يجب إدخال رمز التحقق لإلغاء 2FA', code: 'MISSING_CODE' });
      }
      const { settings, error: readError } = await readSettings();
      if (readError) {
        console.error('[verify-totp] disable read error:', readError.message);
        return json(503, { success: false, error: 'Service unavailable', code: 'TOTP_UNAVAILABLE' }, { 'Retry-After': '30' });
      }
      if (!settings?.secret_key) {
        return json(200, { success: true, message: '2FA is not enabled' });
      }
      const ok = await checkCode({ secret_key: settings.secret_key, backup_codes: null });
      if (ok === 'replay') return replayResponse();
      if (ok !== 'totp') {
        const failed = await registerFailure();
        if (failed) return failed;
        return json(400, { success: false, error: 'رمز التحقق غير صحيح', code: 'INVALID_CODE' });
      }
      const { error } = await supabaseAdmin.from('user_2fa_settings').delete().eq('user_id', userId);
      if (error) {
        console.error('[verify-totp] disable error:', error.message);
        return json(500, { success: false, error: 'Internal server error', code: 'INTERNAL_ERROR' });
      }
      await supabaseAdmin.rpc('totp_clear_failures', { _user_id: userId });
      return json(200, { success: true, message: 'تم إلغاء المصادقة الثنائية' });
    }

    return json(400, { success: false, error: 'Invalid action', code: 'INVALID_ACTION' });

  } catch (error) {
    // The detail goes to the server log only; the client gets a generic message.
    console.error('[verify-totp] Error:', error instanceof Error ? error.message : 'unknown');
    return new Response(
      JSON.stringify({ success: false, error: 'Internal server error', code: 'INTERNAL_ERROR' }),
      { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );
  }
});
