-- 2026-12-07  pin the search_path of a function whose own migration is already applied.
--
-- Version 20261208090000, and the number is part of the change:
--   * it must sort AFTER every migration that does CREATE OR REPLACE on this function, because
--     CREATE OR REPLACE returns proconfig to its default and would silently drop the pin:
--         20261204075100_missing_objects_functions_triggers.sql   (on main, creates the function)
--         20261205000100_permissions_v21_save_changes.sql         (this branch, replaces it)
--     and after every other migration in this branch (highest before this file: 20261206090000);
--   * it must not share a number with the v6 acl package, whose 20261207120000_acl_modified_narrow_v28.sql
--     held the same version: supabase_migrations.schema_migrations is keyed on the version, so only
--     one of the two would run and nothing would say which. A full day of headroom over 20261207120000
--     keeps that from happening again with any other file in that package dated 2026-12-07.
--
-- Why this file exists: public.save_user_permission_changes is created by 20261205000100, and that
-- file is already applied on the published database. Editing an applied migration breaks the
-- checksum in the migration history and needs a repair, for no gain: every attribute this file
-- touches is the PostgreSQL default anyway. So the one attribute that matters is set here instead.
--
-- Why only search_path: volatility, security, strictness, leakproof, parallel safety and cost are
-- all the PostgreSQL default for this function (volatile, invoker, called on null input, not
-- leakproof, parallel unsafe, cost 100), and nothing in the repo sets them, so there is nothing to
-- restore. search_path is the attribute another package sets by ALTER, and CREATE OR REPLACE
-- FUNCTION would return it to its default without saying so.
--
-- Who writes this function last: only this file, among the two packages in play. The v6 acl package
-- (9307305d) writes eight functions, four invoice and four ceilings, and this one is not among them,
-- so it and this file never write the same function and their order does not decide anything here.
-- The branch-before-v6 order is still the required one for the four ceilings functions, which that
-- package ALTERs and this branch defines.
--
-- Rollback: none, on purpose. No automatic rollback file exists for this statement, because the value
-- alone does not say who wrote it and the acl package pins the same value, so any value-based guard
-- would remove this branch's own pin. The manual way back, under review and never automatically:
--   alter function public.save_user_permission_changes(uuid, jsonb, jsonb) reset search_path;
--
-- Guard: public.save_user_permission_changes is defined outside this package, so a package applied on
-- a database that does not have it would run to the end and then fail here, with no rollback to undo
-- the rest. The guard aborts first, and says so, so nothing in the package is left half applied.

do $pin$
begin
  if to_regprocedure('public.save_user_permission_changes(uuid, jsonb, jsonb)') is null then
    raise exception 'PIN ABORTED: public.save_user_permission_changes(uuid, jsonb, jsonb) does not exist'
      using hint = 'This migration pins a function defined outside this package. Nothing was changed.';
  end if;
end
$pin$;

alter function public.save_user_permission_changes(uuid, jsonb, jsonb)
  set search_path to 'public', 'pg_temp';
