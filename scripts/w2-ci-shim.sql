-- شيم CI: نفس ما بيوفّره Supabase (auth/storage/cron) قبل الترحيلات.
-- كائنات بس — مفيش بيانات. نفس شيم بناء المخطط المستخدم في القياس المحلي.
do $$ begin
  begin create extension if not exists pgcrypto; exception when others then raise notice 'pgcrypto مش متاح — بدائل في public'; end;
  begin create extension if not exists "uuid-ossp"; exception when others then raise notice 'uuid-ossp مش متاح'; end;
end $$;
do $$ begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin noinherit; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin noinherit; end if;
  if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role nologin noinherit bypassrls; end if;
  if not exists (select 1 from pg_roles where rolname='authenticator') then create role authenticator login noinherit; end if;
  if not exists (select 1 from pg_roles where rolname='supabase_admin') then create role supabase_admin nologin; end if;
  if not exists (select 1 from pg_roles where rolname='supabase_auth_admin') then create role supabase_auth_admin nologin; end if;
  if not exists (select 1 from pg_roles where rolname='supabase_storage_admin') then create role supabase_storage_admin nologin; end if;
  if not exists (select 1 from pg_roles where rolname='dashboard_user') then create role dashboard_user nologin; end if;
end $$;
grant anon, authenticated, service_role to authenticator;
create schema if not exists auth;
create schema if not exists storage;
create schema if not exists extensions;
create schema if not exists cron;
create schema if not exists vault;
-- contrib not shipped with the embedded server: stub the few functions the migrations use
do $do$ begin if not exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='digest' and pg_get_function_identity_arguments(p.oid)='text, text') then create or replace function public.digest(t text, a text) returns bytea language sql immutable as $$ select decode(md5(t),'hex') $$; end if; end $do$;
do $do$ begin if not exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='hmac' and pg_get_function_identity_arguments(p.oid)='text, text, text') then create or replace function public.hmac(t text, k text, a text) returns bytea language sql immutable as $$ select decode(md5(t||k),'hex') $$; end if; end $do$;
do $do$ begin if not exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='gen_random_bytes' and pg_get_function_identity_arguments(p.oid)='int') then create or replace function public.gen_random_bytes(n int) returns bytea language sql volatile as $$ select decode(substr(md5(random()::text||clock_timestamp()::text),1,2*n),'hex') $$; end if; end $do$;
do $do$ begin if not exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='pgp_sym_encrypt' and pg_get_function_identity_arguments(p.oid)='text, text') then create or replace function public.pgp_sym_encrypt(t text, k text) returns bytea language sql immutable as $$ select convert_to(coalesce(t,''),'UTF8') $$; end if; end $do$;
do $do$ begin if not exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='pgp_sym_encrypt' and pg_get_function_identity_arguments(p.oid)='text, text, text') then create or replace function public.pgp_sym_encrypt(t text, k text, o text) returns bytea language sql immutable as $$ select convert_to(coalesce(t,''),'UTF8') $$; end if; end $do$;
do $do$ begin if not exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='pgp_sym_decrypt' and pg_get_function_identity_arguments(p.oid)='bytea, text') then create or replace function public.pgp_sym_decrypt(b bytea, k text) returns text language sql immutable as $$ select convert_from(b,'UTF8') $$; end if; end $do$;
do $do$ begin if not exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='crypt' and pg_get_function_identity_arguments(p.oid)='text, text') then create or replace function public.crypt(t text, s text) returns text language sql immutable as $$ select md5(s||t) $$; end if; end $do$;
do $do$ begin if not exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='gen_salt' and pg_get_function_identity_arguments(p.oid)='text') then create or replace function public.gen_salt(k text) returns text language sql volatile as $$ select md5(random()::text) $$; end if; end $do$;
do $do$ begin if not exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='gen_salt' and pg_get_function_identity_arguments(p.oid)='text, int') then create or replace function public.gen_salt(k text, n int) returns text language sql volatile as $$ select md5(random()::text) $$; end if; end $do$;
do $do$ begin if not exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='similarity' and pg_get_function_identity_arguments(p.oid)='text, text') then create or replace function public.similarity(a text, b text) returns real language sql immutable as $$ select 0.0::real $$; end if; end $do$;
create or replace function extensions.similarity(a text, b text) returns real language sql immutable as $$ select 0.0::real $$;
create table if not exists auth.users (
  instance_id uuid,
  id uuid primary key default gen_random_uuid(),
  aud text, role text, email text unique, encrypted_password text,
  email_confirmed_at timestamptz, invited_at timestamptz, confirmation_token text,
  confirmation_sent_at timestamptz, recovery_token text, raw_app_meta_data jsonb,
  raw_user_meta_data jsonb, created_at timestamptz default now(), updated_at timestamptz default now(),
  last_sign_in_at timestamptz, is_super_admin boolean, banned_until timestamptz,
  is_sso_user boolean default false, deleted_at timestamptz
);
create table if not exists auth.identities (
  id uuid primary key default gen_random_uuid(), user_id uuid references auth.users(id) on delete cascade,
  identity_data jsonb, provider text, provider_id text, last_sign_in_at timestamptz,
  created_at timestamptz default now(), updated_at timestamptz default now(), email text,
  unique (provider, provider_id)
);
create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
create or replace function auth.role() returns text language sql stable as $$
  select nullif(current_setting('request.jwt.claim.role', true), '')::text $$;
create or replace function auth.email() returns text language sql stable as $$
  select nullif(current_setting('request.jwt.claim.email', true), '')::text $$;
create or replace function auth.jwt() returns jsonb language sql stable as $$
  select coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb, '{}'::jsonb) $$;
create table if not exists storage.buckets (
  id text primary key, name text not null, owner uuid, public boolean default false,
  avif_autodetection boolean default false, file_size_limit bigint, allowed_mime_types text[],
  created_at timestamptz default now(), updated_at timestamptz default now()
);
create table if not exists storage.objects (
  id uuid primary key default gen_random_uuid(), bucket_id text references storage.buckets(id),
  name text, owner uuid, created_at timestamptz default now(), updated_at timestamptz default now(),
  last_accessed_at timestamptz default now(), metadata jsonb, path_tokens text[] generated always as (string_to_array(name,'/')) stored,
  version text, owner_id text, user_metadata jsonb
);
create or replace function storage.foldername(name text) returns text[] language plpgsql as $$
declare _parts text[]; begin _parts := string_to_array(name,'/'); return _parts[1:array_length(_parts,1)-1]; end $$;
create or replace function storage.filename(name text) returns text language plpgsql as $$
declare _parts text[]; begin _parts := string_to_array(name,'/'); return _parts[array_length(_parts,1)]; end $$;
create or replace function storage.extension(name text) returns text language plpgsql as $$
declare _parts text[]; begin _parts := string_to_array(name,'.'); return _parts[array_length(_parts,1)]; end $$;

grant usage on schema auth, storage to anon, authenticated, service_role;
grant all on all tables in schema storage to authenticated, service_role;

-- stubs for supabase-platform-only pieces
create or replace function cron.schedule(job_name text, schedule text, command text) returns bigint language plpgsql as $$
begin return 1; end $$;
create or replace function cron.unschedule(job_name text) returns boolean language plpgsql as $$
begin return true; end $$;
create table if not exists cron.job(jobid bigserial primary key, schedule text, command text, nodename text, nodeport int, database text, username text, active boolean default true, jobname text);
create table if not exists cron.job_run_details(jobid bigint, runid bigserial primary key, job_pid int, database text, username text, command text, status text, return_message text, start_time timestamptz, end_time timestamptz);
do $$ begin
  if not exists (select 1 from pg_publication where pubname='supabase_realtime') then create publication supabase_realtime; end if;
end $$;

-- البدائل دي في public عندنا (على Supabase الأصلي pgcrypto في extensions)،
-- فبنقفلها عن anon/authenticated عشان فحص FIX-051 ما يرميش بسبب الشيم.
revoke all on function public.digest(text,text) from public, anon, authenticated;
revoke all on function public.hmac(text,text,text) from public, anon, authenticated;
revoke all on function public.gen_random_bytes(int) from public, anon, authenticated;
revoke all on function public.pgp_sym_encrypt(text,text) from public, anon, authenticated;
revoke all on function public.pgp_sym_encrypt(text,text,text) from public, anon, authenticated;
revoke all on function public.pgp_sym_decrypt(bytea,text) from public, anon, authenticated;
revoke all on function public.crypt(text,text) from public, anon, authenticated;
revoke all on function public.gen_salt(text) from public, anon, authenticated;
revoke all on function public.gen_salt(text,int) from public, anon, authenticated;
revoke all on function public.similarity(text,text) from public, anon, authenticated;
