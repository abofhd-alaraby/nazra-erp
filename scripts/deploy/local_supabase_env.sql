-- local_supabase_env.sql — بيئة Supabase مصغّرة لبناء الريبو محليًا (PG16.2).
--
-- ليه: الميجريشنز بتفترض أدوار وسكيما وauth.uid() وstorage وcron. من غيرهم
-- البناء بيفشل لأسباب مش من الريبو. الملف ده بيعمل الحد الأدنى بس، وبيتعمل مرة
-- واحدة قبل أول ميجريشن.
--
-- ⚠️ ده ملف بناء محلي. ممنوع يتنفّذ على المنشورة: بيزرع أدوار وسكيما جدول
-- auth.users وهمي، والمنشورة عندها الحقيقي من Supabase.
--
-- الحدود المقاسة: PG16.2 هنا مقابل 17.12 على المنشورة. الامتدادات pgcrypto
-- وpg_trgm وpg_cron بدائل (shims) مش الأصلية: pgp_sym_encrypt/decrypt بيرجّعوا
-- نص مغلّف مش تشفير حقيقي، وsimilarity بترجّع 1 أو 0. أي فرق في الكتالوج
-- سببه الامتدادات دي لازم يتقال، مش يتفسّر كعيب في الريبو.

-- local supabase-ish environment for building the repo's migrations (PG16.2)
do $r$
declare r text;
begin
  foreach r in array array['anon','authenticated','service_role','authenticator','supabase_admin',
                           'supabase_auth_admin','supabase_storage_admin','dashboard_user',
                           'supabase_realtime_admin','pgbouncer','postgres_tenant'] loop
    if not exists (select 1 from pg_roles where rolname = r) then
      execute format('create role %I nologin noinherit', r);
    end if;
  end loop;
end $r$;
grant anon, authenticated, service_role to postgres;
create schema if not exists auth;
create schema if not exists storage;
create schema if not exists extensions;
create schema if not exists realtime;
create schema if not exists vault;
create schema if not exists graphql;
create schema if not exists graphql_public;
create schema if not exists net;
create schema if not exists supabase_migrations;
create schema if not exists supabase_functions;
grant usage on schema public, auth, storage, extensions to anon, authenticated, service_role;
-- Supabase's default privileges (what makes the repo's revoke migrations meaningful)
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
do $$ begin
  if not exists (select 1 from pg_publication where pubname='supabase_realtime') then
    create publication supabase_realtime;
  end if;
end $$;

create extension if not exists pgcrypto with schema public;
create extension if not exists pg_trgm with schema extensions;
create extension if not exists pg_cron with schema pg_catalog;

create table if not exists supabase_migrations.schema_migrations (
  version text primary key, statements text[], name text
);

-- auth
create table if not exists auth.users (
  instance_id uuid,
  id uuid primary key default gen_random_uuid(),
  aud varchar(255), role varchar(255),
  email varchar(255), encrypted_password varchar(255),
  email_confirmed_at timestamptz, invited_at timestamptz,
  confirmation_token varchar(255), confirmation_sent_at timestamptz,
  recovery_token varchar(255), recovery_sent_at timestamptz,
  email_change_token_new varchar(255), email_change varchar(255), email_change_sent_at timestamptz,
  last_sign_in_at timestamptz,
  raw_app_meta_data jsonb, raw_user_meta_data jsonb,
  is_super_admin boolean, created_at timestamptz default now(), updated_at timestamptz default now(),
  phone text unique default null, phone_confirmed_at timestamptz,
  email_change_confirm_status smallint default 0,
  banned_until timestamptz, deleted_at timestamptz,
  is_sso_user boolean not null default false, is_anonymous boolean not null default false
);
create table if not exists auth.identities (
  id uuid primary key default gen_random_uuid(), user_id uuid references auth.users(id) on delete cascade,
  provider_id text not null, identity_data jsonb not null, provider text not null,
  last_sign_in_at timestamptz, created_at timestamptz default now(), updated_at timestamptz default now()
);
create table if not exists auth.sessions (
  id uuid primary key default gen_random_uuid(), user_id uuid not null, created_at timestamptz default now(), updated_at timestamptz default now()
);
create table if not exists auth.refresh_tokens (
  id bigserial primary key, token varchar(255) unique, user_id varchar(255), revoked boolean, created_at timestamptz default now()
);

create or replace function auth.jwt() returns jsonb language sql stable as $$
  select coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb, '{}'::jsonb)
$$;
create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(auth.jwt() ->> 'sub', '')::uuid
$$;
create or replace function auth.role() returns text language sql stable as $$
  select coalesce(nullif(auth.jwt() ->> 'role', ''), current_setting('role', true))
$$;
create or replace function auth.email() returns text language sql stable as $$
  select nullif(auth.jwt() ->> 'email', '')
$$;

-- storage
create table if not exists storage.buckets (
  id text primary key, name text not null, owner uuid, owner_id text,
  created_at timestamptz default now(), updated_at timestamptz default now(),
  public boolean default false, avif_autodetection boolean default false,
  file_size_limit bigint, allowed_mime_types text[]
);
create table if not exists storage.objects (
  id uuid primary key default gen_random_uuid(),
  bucket_id text references storage.buckets(id),
  name text, owner uuid, owner_id text,
  created_at timestamptz default now(), updated_at timestamptz default now(), last_accessed_at timestamptz default now(),
  metadata jsonb, user_metadata jsonb, version text,
  path_tokens text[] generated always as (string_to_array(name, '/')) stored
);
create or replace function storage.foldername(name text) returns text[] language plpgsql immutable as $$
declare _parts text[];
begin
  _parts := string_to_array(name, '/');
  return _parts[1:array_length(_parts,1)-1];
end $$;
create or replace function storage.filename(name text) returns text language sql immutable as $$
  select (string_to_array(name,'/'))[array_length(string_to_array(name,'/'),1)]
$$;
alter table storage.objects enable row level security;
alter table storage.buckets enable row level security;
-- local shim artifacts: real pgcrypto lives in the extensions schema on Supabase,
-- so its functions must not be anon-executable in public (the repo's FIX-051 guard counts them)
do $shim_revokes$
declare f text;
begin
  -- Only on this local shim: the revokes below exist because pgcrypto is created
  -- in public here, while on Supabase it lives in extensions. Guarded by
  -- to_regprocedure so the same file runs on an image where pgcrypto is already
  -- in extensions: there public.crypt does not exist and a bare revoke aborts
  -- the build (measured: 'function public.crypt(text, text) does not exist').
  foreach f in array array[
    'crypt(text,text)', 'digest(text,text)', 'digest(bytea,text)', 'gen_salt(text)',
    'gen_random_bytes(integer)', 'hmac(text,text,text)',
    'pgp_sym_encrypt(text,text)', 'pgp_sym_decrypt(bytea,text)'
  ] loop
    if to_regprocedure('public.' || f) is not null then
      execute format('revoke execute on function public.%s from public, anon, authenticated', f);
    end if;
  end loop;
end $shim_revokes$;
