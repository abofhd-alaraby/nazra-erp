-- 2026-12-07  pin the search_path of a function whose own migration is already applied.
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
-- Ordering: the branch migrations run before the v6 acl package (9307305d), which ALTERs the four
-- ceilings functions. That package is the last word on those four; this statement is the last word
-- on this one.
--
-- Rollback: supabase/rollbacks/20261207120000_pin_save_user_permission_changes_search_path.rollback.sql

alter function public.save_user_permission_changes(uuid, jsonb, jsonb)
  set search_path to 'public', 'pg_temp';
