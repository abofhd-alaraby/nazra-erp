-- FIX-051 root cause. Functions created by postgres were born with EXECUTE for PUBLIC (the
-- built-in default) and, through Supabase's default privileges, for anon and authenticated, so
-- every new function was callable with the anon key and the per-migration revoke was a manual step.
-- Measured: `alter default privileges ... IN SCHEMA public revoke ... from public, anon` alone does
-- NOT help, because PUBLIC's EXECUTE comes from the global default, not the schema one. The
-- global form below removes it; the schema grants then give authenticated and service_role back.
-- Effect: FUTURE functions created by postgres get EXECUTE for authenticated and service_role only
-- (and postgres). Nothing that exists is touched. Functions created by supabase_admin are not
-- covered (postgres cannot change that role's defaults); migrations run as postgres.
alter default privileges for role postgres revoke execute on functions from public;
alter default privileges for role postgres in schema public revoke execute on functions from public, anon;
alter default privileges for role postgres in schema public grant execute on functions to authenticated, service_role;
