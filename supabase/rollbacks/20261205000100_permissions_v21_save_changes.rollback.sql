-- Rollback for 20261205000100_permissions_v21_save_changes.sql: removes the one function it added.
-- It touches no table and no data. Rows already written by the function stay (they are ordinary rows).
drop function if exists public.save_user_permission_changes(uuid, jsonb, jsonb);
