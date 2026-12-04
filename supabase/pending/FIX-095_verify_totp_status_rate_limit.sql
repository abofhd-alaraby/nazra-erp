-- FIX-095 (PENDING, NOT APPLIED): separate generous limit for verify-totp action=status.
-- Before-state (live): rate_limit_config has rows approve-expense (30/60 s) and verify-totp (10/60 s); no verify-totp-status row.
INSERT INTO public.rate_limit_config (endpoint, tier, max_requests, window_seconds, is_active)
VALUES ('verify-totp-status', 'default', 120, 60, true);
-- Rollback: DELETE FROM public.rate_limit_config WHERE endpoint = 'verify-totp-status';
