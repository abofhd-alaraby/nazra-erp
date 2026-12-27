-- =============================================
-- The two schema objects the published database has and a build from scratch did not
--
-- Baseline (2026-12-27): 132 tables/views in public+private on both sides; the difference is
--   this table (public.migration_log, published only) and two columns on
--   public.user_limit_overrides that the published database carries and the repo did not:
--   cleared_at and suspended_at — the columns the published get_user_limits/save_user_limits
--   read and write.
--
-- Method: column list, defaults and constraints read from the published catalog
--   (pg_attribute / pg_attrdef / pg_constraint / pg_indexes).
--
-- NOT APPLIED to the published database — it already has both.
-- =============================================

BEGIN;

-- 1. the migration ledger. public.migration_log_append_only() (added in
--    20261227120000_sync_live_functions_missing.sql) is the guard that keeps it append-only,
--    and public.migration_log_stamp() writes a row for a file that does not have one yet.
CREATE SEQUENCE IF NOT EXISTS public.migration_log_id_seq;

CREATE TABLE IF NOT EXISTS public.migration_log (
    id             BIGINT PRIMARY KEY DEFAULT nextval('public.migration_log_id_seq'::regclass),
    filename       TEXT NOT NULL,
    file_sha256    TEXT NOT NULL,
    file_lines     INTEGER NOT NULL,
    environment    TEXT NOT NULL CHECK (environment = ANY (ARRAY['published'::text, 'copy'::text])),
    applied_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    applied_by     TEXT NOT NULL DEFAULT SESSION_USER,
    touched_objects TEXT[] NOT NULL DEFAULT '{}'::text[],
    note           TEXT,
    CONSTRAINT migration_log_filename_sha_key UNIQUE (filename, file_sha256)
);

ALTER SEQUENCE public.migration_log_id_seq OWNED BY public.migration_log.id;

ALTER TABLE public.migration_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.migration_log FROM anon, authenticated;
REVOKE ALL ON SEQUENCE public.migration_log_id_seq FROM anon, authenticated;

-- 2. the two limit columns the published user-limit functions use
ALTER TABLE public.user_limit_overrides
    ADD COLUMN IF NOT EXISTS cleared_at   TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS suspended_at TIMESTAMPTZ;

COMMIT;
