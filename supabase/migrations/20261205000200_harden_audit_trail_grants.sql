-- Lock direct writes to the audit log: only SECURITY DEFINER functions (owner postgres) may write to it.
-- Measured ACL before: postgres, authenticated and service_role hold arwdDxtm; anon holds nothing,
-- so the anon part is a no-op today (kept as hardening). SELECT is not revoked.
-- postgres and service_role are not touched. TRUNCATE is included because it skips RLS.
-- MAINTAIN exists only on PostgreSQL 17+, so it is revoked only when the server is 17 or newer.
-- Rollback: supabase/rollbacks/20261205000200_harden_audit_trail_grants.rollback.sql
revoke insert, update, delete, truncate, references, trigger on public.audit_trail from authenticated, anon;

do $$
begin
  if current_setting('server_version_num')::int >= 170000 then
    execute 'revoke maintain on public.audit_trail from authenticated, anon';
  end if;
end
$$;
