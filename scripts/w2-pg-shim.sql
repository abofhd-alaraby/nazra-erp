-- ============================================================================
-- W2 · شيم Supabase لـPostgres محمول (بدون Docker)
-- ----------------------------------------------------------------------------
-- الهدف: نشغّل سلسلة الترحيلات الحقيقية على Postgres عاري، فنقدر ننفّذ دورة
-- تطبيق/رجوع/إعادة تطبيق بمخرجات محفوظة. الشيم بيغطي **بس** الكائنات اللي
-- منصة Supabase بتوفّرها (الأدوار، مخطط auth، الدوال، الامتدادات)، ومش بيلمس
-- أي منطق تطبيق.
-- الحدود: مش بديل عن بيئة Supabase. الترحيلات اللي بتعتمد على pg_cron/pg_trgm
-- بتفشل هنا وبتتسجّل فشلها (مفيش تخطّي صامت).
-- ============================================================================

-- الأدوار على مستوى العنقود: الإنشاء محمي عشان الشيم يتنفّذ أكتر من مرة
do $$
declare r record;
begin
  for r in select * from (values
      ('anon', false, false, false),
      ('authenticated', false, false, false),
      ('service_role', false, true, false),
      ('supabase_admin', true, false, false),
      ('authenticator', false, false, true),
      ('supabase_auth_admin', false, false, true),
      ('nazra_retention', false, false, false),
      ('w2_client_probe', false, false, false)
    ) v(nm, superuser, bypassrls, canlogin)
  loop
    if not exists (select 1 from pg_roles where rolname = r.nm) then
      execute format('create role %I %s %s %s noinherit',
        r.nm,
        case when r.superuser then 'superuser' else 'nosuperuser' end,
        case when r.bypassrls then 'bypassrls' else 'nobypassrls' end,
        case when r.canlogin then 'login' else 'nologin' end);
    end if;
  end loop;
end $$;

create schema if not exists auth;
create schema if not exists extensions;
create schema if not exists storage;
create schema if not exists cron;

grant usage on schema auth, extensions, storage, cron to anon, authenticated, service_role;

-- auth.uid / auth.role / auth.jwt — نفس دلالات Supabase (مطالبات الجلسة)
create or replace function auth.uid() returns uuid
language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;

create or replace function auth.role() returns text
language sql stable as $$
  select coalesce(nullif(current_setting('request.jwt.claim.role', true), ''),
                  nullif(current_setting('request.jwt.claims', true)::jsonb->>'role', ''),
                  'anon')
$$;

create or replace function auth.jwt() returns jsonb
language sql stable as $$
  select coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb, '{}'::jsonb)
$$;

create or replace function auth.email() returns text
language sql stable as $$
  select nullif(current_setting('request.jwt.claim.email', true), '')
$$;

-- auth.users: الأعمدة اللي الترحيلات والمشغّلات بتقراها
create table if not exists auth.users (
  id uuid primary key default gen_random_uuid(),
  instance_id uuid,
  aud text default 'authenticated',
  role text default 'authenticated',
  email text,
  encrypted_password text,
  email_confirmed_at timestamptz,
  invited_at timestamptz,
  confirmation_token text,
  raw_user_meta_data jsonb default '{}'::jsonb,
  raw_app_meta_data jsonb default '{}'::jsonb,
  is_super_admin boolean,
  last_sign_in_at timestamptz,
  created_at timestamptz default now(),
  updated_at timestamptz default now(),
  phone text,
  banned_until timestamptz,
  deleted_at timestamptz
);

create table if not exists auth.identities (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references auth.users(id),
  provider text,
  provider_id text,
  identity_data jsonb,
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);

create table if not exists auth.refresh_tokens (
  id bigserial primary key,
  token text,
  user_id uuid,
  revoked boolean default false,
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);

-- cron: توقيعات كافية لتمرير الترحيلات (مش مجدول فعليًا)
create or replace function cron.schedule(job_name text, schedule text, command text)
returns bigint language sql as $$ select 1::bigint $$;
create or replace function cron.schedule(schedule text, command text)
returns bigint language sql as $$ select 1::bigint $$;
create or replace function cron.unschedule(job_name text)
returns boolean language sql as $$ select true $$;
create or replace function cron.unschedule(job_id bigint)
returns boolean language sql as $$ select true $$;
create table if not exists cron.job (
  jobid bigserial primary key, schedule text, command text, nodename text,
  nodeport int, database text, username text, active boolean default true, jobname text
);

grant select on auth.users to service_role;

-- storage: كائنات كافية للسياسات والمسارات (بدون خدمة تخزين)
create table if not exists storage.buckets (
  id text primary key, name text not null, owner uuid, public boolean default false,
  avif_autodetection boolean default false, file_size_limit bigint,
  allowed_mime_types text[], created_at timestamptz default now(), updated_at timestamptz default now()
);
create table if not exists storage.objects (
  id uuid primary key default gen_random_uuid(), bucket_id text references storage.buckets(id),
  name text, owner uuid, owner_id text, version text, metadata jsonb, path_tokens text[],
  created_at timestamptz default now(), updated_at timestamptz default now(), last_accessed_at timestamptz
);
create or replace function storage.foldername(name text) returns text[]
language sql immutable as $$ select (string_to_array(name, '/'))[1:array_length(string_to_array(name,'/'),1)-1] $$;
create or replace function storage.filename(name text) returns text
language sql immutable as $$ select (string_to_array(name,'/'))[array_length(string_to_array(name,'/'),1)] $$;
create or replace function storage.extension(name text) returns text
language sql immutable as $$ select reverse(split_part(reverse(name),'.',1)) $$;

-- pgcrypto في مخطط extensions (زي منصة Supabase) — مش في public،
-- والـsearch_path بيغطي extensions عشان النداءات غير المؤهَّلة تفضل شغالة
alter role postgres set search_path to public, extensions;
alter role authenticated set search_path to public, extensions;
alter role service_role set search_path to public, extensions;
create extension if not exists pgcrypto with schema extensions;

-- realtime: منشور Supabase (الترحيلات بتضيف جداول له)
do $$ begin
  if not exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    execute 'create publication supabase_realtime';
  end if;
end $$;

-- صلاحيات افتراضية زي منصة Supabase: الدوال **مش** عامة، والتسلسلات مقفولة على العميل
alter default privileges in schema public revoke execute on functions from public;
-- (زي Supabase) التسلسلات: مفيش منح عام ولا anon، والعميل والخدمة ليهم USAGE
alter default privileges in schema public revoke all on sequences from public, anon;
alter default privileges in schema public grant all on sequences to authenticated, service_role;
