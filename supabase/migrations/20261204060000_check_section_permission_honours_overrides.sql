-- 2026-12-04  check_section_permission now honours per-user overrides
--
-- Problem: every RLS policy on the app calls public.check_section_permission(),
-- and that function only read role_section_permissions. Per-user overrides
-- (user_permission_overrides) were never consulted, so the Users & Permissions
-- screen could not actually grant or deny anything at the database layer.
--
-- Fix: make check_section_permission the same evaluation as
-- effective_section_permission, which already implements the required order:
--   1. admin role  -> allow
--   2. user_permission_overrides row for (user, section) -> that value
--   3. role_section_permissions for the user's custom role -> that value
--   4. otherwise -> deny
--
-- Additive only: same name, same signature, same attributes. No table, policy,
-- row or grant is touched. Rollback: re-apply the previous function body
-- (supabase/repairs/*_check_section_permission_prev.sql).

CREATE OR REPLACE FUNCTION public.check_section_permission(
  _user_id uuid,
  _section text,
  _action text
)
RETURNS boolean
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  -- Single source of truth so the RLS layer and the UI cannot drift apart.
  RETURN public.effective_section_permission(_user_id, _section, _action);
END;
$function$;

COMMENT ON FUNCTION public.check_section_permission(uuid, text, text) IS
  'RLS permission check. Order: admin -> user_permission_overrides -> role_section_permissions -> deny.';
