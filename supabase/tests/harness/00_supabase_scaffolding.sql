-- 00_supabase_scaffolding.sql
--
-- Only the objects Supabase provides before a migration runs: the auth schema, the storage
-- schema, the extensions schema and the cron schema. No application code, no stand-in for a
-- function this repository defines. The database itself is built from supabase/migrations by
-- scripts/db/build-local-db.mjs, so there is one source of truth: the migrations.
--
-- Why this file exists at all: the migrations reference auth.users, storage.objects and
-- storage.foldername, which a plain PostgreSQL server does not have. Everything else - every
-- table, every function, every policy, every grant - comes from the migrations.
--
-- This file replaces the four hand-written stand-ins (00_schema_and_guards.sql,
-- 10_legacy_functions.sql, 15_audit_functions.sql, 20_triggers.sql). Those were a second copy
-- of the schema, and on 2027-01-01 that copy was wrong three times in one day: a permissive
-- expenses policy that hid a broken assertion, audit functions carrying the pre-fix bodies, and
-- a local database built SQL_ASCII so length() counted bytes while CI counted characters.
-- A harness that holds a second copy of the schema can be wrong in ways no comparison catches.

CREATE SCHEMA IF NOT EXISTS auth;
CREATE SCHEMA IF NOT EXISTS storage;
CREATE SCHEMA IF NOT EXISTS extensions;
CREATE SCHEMA IF NOT EXISTS cron;

-- Extensions live in the extensions schema, the way Supabase installs them. Without SCHEMA,
-- pgcrypto lands in public and the same server then has public.digest() where CI has
-- extensions.digest(): 46 functions differing between the two builds for no schema reason, and a
-- migration that calls digest() unqualified resolving differently in each.
CREATE EXTENSION IF NOT EXISTS pgcrypto SCHEMA extensions;
CREATE EXTENSION IF NOT EXISTS "uuid-ossp" SCHEMA extensions;

-- auth.users: the columns the migrations read (id, email) and the ones a fixture fills.
CREATE TABLE IF NOT EXISTS auth.users (
  instance_id              uuid,
  id                       uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  aud                      varchar(255),
  role                     varchar(255),
  email                    varchar(255),
  encrypted_password       varchar(255),
  email_confirmed_at       timestamptz,
  invited_at               timestamptz,
  confirmation_token       varchar(255),
  confirmation_sent_at     timestamptz,
  recovery_token           varchar(255),
  recovery_sent_at         timestamptz,
  email_change_token_new   varchar(255),
  email_change             varchar(255),
  email_change_sent_at     timestamptz,
  last_sign_in_at          timestamptz,
  raw_app_meta_data        jsonb,
  raw_user_meta_data       jsonb,
  is_super_admin           boolean,
  created_at               timestamptz DEFAULT now(),
  updated_at               timestamptz DEFAULT now(),
  phone                    text UNIQUE DEFAULT NULL,
  phone_confirmed_at       timestamptz,
  confirmation_token_new   varchar(255),
  email_change_token_current varchar(255),
  banned_until             timestamptz,
  deleted_at               timestamptz
);

-- The three auth helpers the migrations and the policies call. Same signatures as Supabase.
-- Supabase's auth.uid() reads the singular claim first and falls back to the
-- claims JSON. The local copy read only the singular, so a test that set
-- `request.jwt.claims` (what PostgREST actually sets, and what every test in
-- supabase/tests writes) got NULL here and a real uuid in CI: the same file
-- measured two different things in the two places, which is the class of gap
-- this harness exists to remove.
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid
LANGUAGE sql STABLE AS $$
  SELECT COALESCE(
    NULLIF(current_setting('request.jwt.claim.sub', true), ''),
    NULLIF(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub'
  )::uuid
$$;

CREATE OR REPLACE FUNCTION auth.role() RETURNS text
LANGUAGE sql STABLE AS $$
  SELECT NULLIF(current_setting('request.jwt.claim.role', true), '')
$$;

CREATE OR REPLACE FUNCTION auth.jwt() RETURNS jsonb
LANGUAGE sql STABLE AS $$
  SELECT COALESCE(NULLIF(current_setting('request.jwt.claims', true), ''), '{}')::jsonb
$$;

CREATE TABLE IF NOT EXISTS storage.buckets (
  id                 text PRIMARY KEY,
  name               text NOT NULL,
  owner              uuid,
  created_at         timestamptz DEFAULT now(),
  updated_at         timestamptz DEFAULT now(),
  public             boolean DEFAULT false,
  avif_autodetection boolean DEFAULT false,
  file_size_limit    bigint,
  allowed_mime_types text[]
);

CREATE TABLE IF NOT EXISTS storage.objects (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  bucket_id        text REFERENCES storage.buckets(id),
  name             text,
  owner            uuid,
  created_at       timestamptz DEFAULT now(),
  updated_at       timestamptz DEFAULT now(),
  last_accessed_at timestamptz DEFAULT now(),
  metadata         jsonb,
  path_tokens      text[],
  version          text,
  owner_id         text,
  user_metadata    jsonb
);

CREATE OR REPLACE FUNCTION storage.foldername(name text) RETURNS text[]
LANGUAGE sql IMMUTABLE AS $$
  SELECT string_to_array(name, '/')
$$;

CREATE OR REPLACE FUNCTION storage.filename(name text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT (string_to_array(name, '/'))[array_length(string_to_array(name, '/'), 1)]
$$;

-- pg_cron is a Supabase extension this server does not have. The two migrations that install it
-- are declared exceptions in build-local-db.mjs; this stub exists so a migration that merely
-- calls cron.schedule() to register a job still applies.
CREATE OR REPLACE FUNCTION cron.schedule(job_name text, schedule text, command text)
RETURNS bigint LANGUAGE sql AS $$ SELECT 1::bigint $$;
