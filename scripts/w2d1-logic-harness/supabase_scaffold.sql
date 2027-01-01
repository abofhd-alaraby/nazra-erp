-- Supabase بتحط الامتدادات في شيمة extensions مش public.
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
create extension if not exists pg_trgm with schema extensions;
create extension if not exists "uuid-ossp" with schema extensions;
create extension if not exists btree_gin with schema extensions;
do $$ begin execute format('alter database %I set search_path to public, extensions', current_database()); end $$;
create schema if not exists auth;
create schema if not exists storage;
create schema if not exists extensions;
create schema if not exists realtime;
create schema if not exists supabase_migrations;
create schema if not exists graphql;
create schema if not exists vault;
create schema if not exists cron;
do $$ declare r text;
begin
  foreach r in array array['anon','authenticated','service_role','supabase_auth_admin','supabase_admin','authenticator','dashboard_user','pgbouncer','supabase_storage_admin'] loop
    if not exists (select 1 from pg_roles where rolname = r) then execute format('create role %I nologin', r); end if;
  end loop;
end $$;
create table if not exists auth.users (
  instance_id uuid, id uuid primary key default gen_random_uuid(), aud text, role text,
  email text, encrypted_password text, email_confirmed_at timestamptz,
  invited_at timestamptz, confirmation_token text, raw_app_meta_data jsonb, raw_user_meta_data jsonb,
  is_super_admin boolean, created_at timestamptz default now(), updated_at timestamptz default now(),
  phone text, phone_confirmed_at timestamptz, last_sign_in_at timestamptz, banned_until timestamptz,
  is_sso_user boolean default false, deleted_at timestamptz, is_anonymous boolean default false);
create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
create or replace function auth.role() returns text language sql stable as $$
  select nullif(current_setting('request.jwt.claim.role', true), '') $$;
create or replace function auth.jwt() returns jsonb language sql stable as $$
  select coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb, '{}'::jsonb) $$;
create or replace function auth.email() returns text language sql stable as $$
  select nullif(current_setting('request.jwt.claim.email', true), '') $$;
grant usage on schema auth to anon, authenticated, service_role;
grant usage on schema public to anon, authenticated, service_role;
create table if not exists storage.buckets (
  id text primary key, name text not null, owner uuid, created_at timestamptz default now(),
  updated_at timestamptz default now(), public boolean default false, avif_autodetection boolean default false,
  file_size_limit bigint, allowed_mime_types text[], owner_id text);
create table if not exists storage.objects (
  id uuid primary key default gen_random_uuid(), bucket_id text references storage.buckets(id),
  name text, owner uuid, created_at timestamptz default now(), updated_at timestamptz default now(),
  last_accessed_at timestamptz, metadata jsonb, path_tokens text[] generated always as (string_to_array(name,'/')) stored,
  version text, owner_id text, user_metadata jsonb);
create or replace function storage.foldername(name text) returns text[] language plpgsql immutable as $$
declare _parts text[]; begin _parts := string_to_array(name,'/'); return _parts[1:array_length(_parts,1)-1]; end $$;
create or replace function storage.filename(name text) returns text language plpgsql immutable as $$
declare _parts text[]; begin _parts := string_to_array(name,'/'); return _parts[array_length(_parts,1)]; end $$;
create or replace function storage.extension(name text) returns text language plpgsql immutable as $$
declare _parts text[]; begin _parts := string_to_array(name,'.'); return _parts[array_length(_parts,1)]; end $$;
grant usage on schema storage to anon, authenticated, service_role;
create or replace function cron.schedule(job_name text, schedule text, command text) returns bigint language sql as $$ select 1::bigint $$;
create or replace function cron.schedule(schedule text, command text) returns bigint language sql as $$ select 1::bigint $$;
create or replace function cron.unschedule(job_name text) returns boolean language sql as $$ select true $$;
create or replace function cron.unschedule(job_id bigint) returns boolean language sql as $$ select true $$;
do $$ begin
  if not exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    create publication supabase_realtime;
  end if;
end $$;
create table if not exists vault.secrets (id uuid primary key default gen_random_uuid(), name text, description text, secret text, key_id uuid, nonce bytea, created_at timestamptz default now(), updated_at timestamptz default now());
create or replace function vault.create_secret(new_secret text, new_name text, new_description text default '') returns uuid language sql as $$ select gen_random_uuid() $$;
create or replace function vault.decrypted_secrets_view() returns setof record language sql as $$ select null::uuid, null::text $$;
-- Supabase: الدوال الجديدة في public مش بتتاخد EXECUTE لـPUBLIC افتراضيًا.
alter default privileges in schema public revoke execute on functions from public;
grant usage on schema public to anon, authenticated, service_role;
-- Supabase: التسلسلات الجديدة في public بتمنح authenticated/service_role USAGE.
alter default privileges in schema public grant all on sequences to authenticated, service_role;
