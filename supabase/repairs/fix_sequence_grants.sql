-- Sequence grants for a fresh project.
--
-- Changed 2026-12-10: `anon` removed from the grants below (both the blanket grant on all
-- sequences and the default privileges for new sequences). `authenticated` and `service_role`
-- are unchanged.
--
-- This is a POLICY CHANGE, not a drift fix. Until today `anon` held USAGE and SELECT on every
-- sequence in public because this file granted it here on purpose; it was not a stray grant.
-- The decision to stop granting it, and the reason, are written in the header of
-- supabase/migrations/20261210400000_revoke_anon_on_public_sequences.sql, which also revokes
-- the grant that already exists on a live database. This file covers the rebuild path only:
-- without this edit, replaying the repairs in order would hand the grant back.
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO authenticated;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO authenticated, service_role;
