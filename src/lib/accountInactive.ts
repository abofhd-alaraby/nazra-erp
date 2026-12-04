import { supabase } from '@/integrations/supabase/client';
import { toast } from 'sonner';

/**
 * FIX-050: a deactivated account now fails on its next request (ACCOUNT_INACTIVE, code
 * 42501). Without this, the person is told to check the network or ask for a permission,
 * which points him at the wrong thing. Here the message names the real cause and the
 * session is ended so the next visit lands on the sign-in page.
 */
export const ACCOUNT_INACTIVE_MESSAGE =
  'حسابك موقوف. تم إنهاء الجلسة. راجع مدير النظام لإعادة التفعيل.';

/** Where the sign-in page looks for the reason it was reached. Session-scoped:
 *  it survives the redirect and the reload, and dies with the tab. */
export const AUTH_REASON_KEY = 'nazra_auth_reason';

export type AuthReason = 'inactive' | 'expired';

export function markAuthReason(reason: AuthReason): void {
  try {
    window.sessionStorage.setItem(AUTH_REASON_KEY, reason);
  } catch {
    // storage blocked (private mode): the sign-in page simply shows no banner
  }
}

/** Only records 'expired' when nothing more specific was recorded first, so an
 *  involuntary sign-out never overwrites the stopped-account reason. */
export function markAuthReasonIfAbsent(reason: AuthReason): void {
  try {
    if (!window.sessionStorage.getItem(AUTH_REASON_KEY)) {
      window.sessionStorage.setItem(AUTH_REASON_KEY, reason);
    }
  } catch {
    // ignore
  }
}

export function markAccountInactiveReason(): void {
  markAuthReason('inactive');
}

/** The line a person sees when the app cannot say why the session ended. It
 *  must not claim the account is suspended: a killed session and a revoked
 *  login look identical from here. */
export const SESSION_ENDED_MESSAGE =
  'انتهت جلستك، سجّل الدخول من جديد، وإن تكرر فراجع المدير.';

export function isAccountInactive(error: unknown): boolean {
  const e = error as { message?: string; details?: string; hint?: string; code?: string } | null;
  if (!e) return false;
  const text = `${e.message ?? ''} ${e.details ?? ''} ${e.hint ?? ''}`;
  if (/ACCOUNT_INACTIVE/i.test(text)) return true;
  return /42501/.test(String(e.code ?? '')) && /موقوف/.test(text);
}

let handling = false;

export async function handleAccountInactive(): Promise<void> {
  if (handling) return;
  handling = true;
  try {
    // The toast dies with the page it was raised on: the sign-in page reads
    // this instead, so the person is told why he is back at the door.
    markAccountInactiveReason();
    toast.error(ACCOUNT_INACTIVE_MESSAGE);
    try {
      await supabase.auth.signOut();
    } catch {
      // the session is already refused by the server; nothing to clean up locally
    }
    if (typeof window !== 'undefined' && !window.location.pathname.startsWith('/auth')) {
      window.location.assign('/auth');
    }
  } finally {
    handling = false;
  }
}
